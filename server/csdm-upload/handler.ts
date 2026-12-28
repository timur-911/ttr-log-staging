// csdm-upload: the server side of a schedule upload (docs/architecture/s3/entry-point-spec-v1.0.md §2).
// Deployed as a Supabase Edge Function at cutover; not deployed now.
// No imports: Web APIs and fetch only, so the same file runs under the Edge
// runtime and under plain Deno in the isolated sandbox.
//
//   POST   ?competition=<id>&name=<file name>[&issuer=<issuer>]   body: the PDF bytes
//          → {status:'STORED', upload_id, sha256, byte_count}
//   GET    ?document=<source_document id>
//          → {url} signed for a few minutes (evidence drill-down)
//
// Every call needs an admin's own token. The sha256 that the engine compares
// with the envelope (V14) is computed here, from the bytes that are stored.

export type Env = { url: string; anonKey: string; serviceKey: string; maxBytes?: number; signSeconds?: number;
  /** origins of the site allowed to call from a browser; none set: any (the call carries a bearer token, not cookies) */
  allowedOrigins?: string[] };

const BUCKET = "csdm-sources";
export const json = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });
const refuse = (status: number, code: string, message: string) => json(status, { status: "REJECTED", code, message });
/** A secret key (sb_secret_…) goes in apikey only: it is not a JWT. A legacy service_role JWT goes in both. */
export const serviceHeaders = (key: string): Record<string, string> =>
  key.startsWith("sb_") ? { apikey: key } : { apikey: key, authorization: `Bearer ${key}` };

export function makeHandler(env: Env) {
  const maxBytes = env.maxBytes ?? 15 * 1024 * 1024;
  const signSeconds = env.signSeconds ?? 300;
  const service = serviceHeaders(env.serviceKey);

  async function rpc(name: string, args: unknown, headers: Record<string, string>, schema = "csdm_api") {
    const r = await fetch(`${env.url}/rest/v1/rpc/${name}`, {
      method: "POST",
      headers: { ...headers, "content-type": "application/json", "content-profile": schema, "accept-profile": schema },
      body: JSON.stringify(args),
    });
    return { ok: r.ok, status: r.status, body: await r.json().catch(() => null) };
  }

  // The caller, from their own token; then admin, asked as them.
  async function caller(req: Request): Promise<string | Response> {
    const auth = req.headers.get("authorization") ?? "";
    if (!/^Bearer [A-Za-z0-9._-]+$/.test(auth)) return refuse(401, "V12_AUTH_DENIED", "sign in first");
    const u = await fetch(`${env.url}/auth/v1/user`, { headers: { apikey: env.anonKey, authorization: auth } });
    if (!u.ok) return refuse(401, "V12_AUTH_DENIED", "sign in first");
    const id = (await u.json())?.id;
    const admin = await rpc("ttr_is_admin", {}, { apikey: env.anonKey, authorization: auth }, "public");
    if (typeof id !== "string" || admin.body !== true) return refuse(403, "V12_AUTH_DENIED", "uploads require an admin");
    return id;
  }

  async function upload(req: Request, url: URL, actor: string) {
    const competition = url.searchParams.get("competition") ?? "";
    const name = (url.searchParams.get("name") ?? "").split(/[\\/]/).pop()!.trim();
    const issuer = url.searchParams.get("issuer");
    if (!/^[A-Za-z0-9_-]{1,100}$/.test(competition)) return refuse(400, "V01_BAD_SCOPE", "competition id is not valid");
    if (!name || name.length > 255) return refuse(400, "CONTRACT_VIOLATION", "a file name of 1 to 255 characters is required");
    // A declared length over the limit is refused before reading; without one
    // (chunked), the read below stops at the limit.
    const declared = Number(req.headers.get("content-length") ?? 0);
    if (declared > maxBytes) return refuse(413, "FILE_TOO_LARGE", `a PDF of at most ${maxBytes} bytes is required`);
    if (!req.body) return refuse(415, "NOT_A_PDF", "the file is not a PDF");
    // Read at most maxBytes, whatever the header said.
    const chunks: Uint8Array[] = []; let n = 0;
    const reader = req.body.getReader();
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      n += value.byteLength;
      if (n > maxBytes) { await reader.cancel(); return refuse(413, "FILE_TOO_LARGE", `a PDF of at most ${maxBytes} bytes is required`); }
      chunks.push(value);
    }
    const bytes = new Uint8Array(n); let o = 0; for (const c of chunks) { bytes.set(c, o); o += c.byteLength; }
    if (n < 5 || new TextDecoder().decode(bytes.subarray(0, 5)) !== "%PDF-") return refuse(415, "NOT_A_PDF", "the file is not a PDF");
    const sha256 = [...new Uint8Array(await crypto.subtle.digest("SHA-256", bytes))].map((b) => b.toString(16).padStart(2, "0")).join("");
    const key = `${competition}/${sha256}.pdf`;

    const put = await fetch(`${env.url}/storage/v1/object/${BUCKET}/${key}`, {
      method: "POST", headers: { ...service, "content-type": "application/pdf", "x-upsert": "false" }, body: bytes,
    });
    const putBody = put.ok ? null : await put.json().catch(() => ({}));
    // The key is the digest: an object already there holds these same bytes.
    const existed = !put.ok && (put.status === 409 || String(putBody?.statusCode) === "409" || /exists|Duplicate/i.test(String(putBody?.error ?? putBody?.message)));
    if (!put.ok && !existed) return json(502, { status: "ERROR", code: "STORAGE", message: "the file could not be stored" });

    const rec = await rpc("record_upload", { p_actor: actor, p_competition: competition, p_sha256: sha256, p_byte_count: n, p_original_name: name, p_issuer: issuer }, service);
    if (!rec.ok || rec.body?.status !== "STORED") {
      if (!existed) await fetch(`${env.url}/storage/v1/object/${BUCKET}`, { method: "DELETE", headers: { ...service, "content-type": "application/json" }, body: JSON.stringify({ prefixes: [key] }) });
      return json(rec.ok ? 400 : 502, rec.body?.status ? rec.body : { status: "ERROR", code: "INTERNAL", message: "the upload could not be recorded" });
    }
    return json(201, rec.body);
  }

  async function sign(url: URL, req: Request) {
    const doc = url.searchParams.get("document") ?? "";
    const r = await rpc("source_object", { document: doc }, { apikey: env.anonKey, authorization: req.headers.get("authorization")! });
    if (!r.ok || typeof r.body?.object_key !== "string") return json(404, r.body ?? { status: "ERROR", code: "NOT_FOUND" });
    const s = await fetch(`${env.url}/storage/v1/object/sign/${BUCKET}/${r.body.object_key}`, {
      method: "POST", headers: { ...service, "content-type": "application/json" }, body: JSON.stringify({ expiresIn: signSeconds }),
    });
    const sb = await s.json().catch(() => ({}));
    if (!s.ok || !sb.signedURL) return json(502, { status: "ERROR", code: "STORAGE", message: "no link could be made" });
    return json(200, { url: `${env.url}/storage/v1${sb.signedURL}`, expires_in: signSeconds });
  }

  // The workbench calls from the site's own origin.
  const cors = (req: Request): Record<string, string> => {
    const origin = req.headers.get("origin");
    const ok = origin && (!env.allowedOrigins?.length || env.allowedOrigins.includes(origin));
    return ok ? { "access-control-allow-origin": origin!, "access-control-allow-headers": "authorization, apikey, content-type, x-client-info",
      "access-control-allow-methods": "POST, GET, OPTIONS", "access-control-max-age": "600", vary: "Origin" } : {};
  };
  const withCors = (req: Request, res: Response) => { for (const [k, v] of Object.entries(cors(req))) res.headers.set(k, v); return res; };

  return async (req: Request): Promise<Response> => {
    if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: cors(req) });
    return withCors(req, await route(req));
  };

  async function route(req: Request): Promise<Response> {
    try {
      const url = new URL(req.url);
      const who = await caller(req);
      if (who instanceof Response) return who;
      if (req.method === "POST") return await upload(req, url, who);
      if (req.method === "GET" && url.searchParams.has("document")) return await sign(url, req);
      return refuse(405, "METHOD", "POST a PDF, or GET ?document=");
    } catch (_e) {
      return json(500, { status: "ERROR", code: "INTERNAL", message: "the request could not be completed" });
    }
  }
}
