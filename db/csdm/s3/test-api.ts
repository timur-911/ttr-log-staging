// S3 entry point through the real HTTP API of the isolated stack: GoTrue
// sign-in, PostgREST (schema csdm_api), Storage, and the csdm-upload handler
// called with real Requests. Run by run-isolated.sh after the SQL tests:
//   deno run --allow-net --allow-env --allow-read --allow-run test-api.ts <envelope dir>
// Env: API_URL, ANON_KEY, SERVICE_ROLE_KEY, CONTAINER.
import { makeHandler } from "../../../server/csdm-upload/handler.ts";

const url = Deno.env.get("API_URL")!, anon = Deno.env.get("ANON_KEY")!, service = Deno.env.get("SERVICE_ROLE_KEY")!;
const container = Deno.env.get("CONTAINER")!;
const envDir = Deno.args[0];
let passes = 0;
const pass = (s: string) => { passes++; console.log("PASS " + s); };
function check(ok: unknown, what: string, got?: unknown): asserts ok {
  if (!ok) throw new Error(`FAIL ${what}${got === undefined ? "" : ": " + JSON.stringify(got)}`);
}
async function sql(q: string): Promise<string> {
  const out = await new Deno.Command("docker", { args: ["exec", "-i", container, "psql", "-X", "-q", "-At", "-U", "postgres", "-d", "postgres", "-v", "ON_ERROR_STOP=1", "-c", q] }).output();
  if (!out.success) throw new Error("FAIL sql: " + new TextDecoder().decode(out.stderr));
  return new TextDecoder().decode(out.stdout).trim();
}
async function token(email: string): Promise<string> {
  const id = await sql(`select id from auth.users where email = '${email}'`);
  const password = crypto.randomUUID() + "Aa1!";
  const set = await fetch(`${url}/auth/v1/admin/users/${id}`, { method: "PUT", headers: { apikey: service, authorization: `Bearer ${service}`, "content-type": "application/json" }, body: JSON.stringify({ password }) });
  check(set.ok, "set test password", set.status);
  const r = await fetch(`${url}/auth/v1/token?grant_type=password`, { method: "POST", headers: { apikey: anon, "content-type": "application/json" }, body: JSON.stringify({ email, password }) });
  const b = await r.json(); check(b.access_token, "sign in " + email, b); return b.access_token;
}
async function api(fn: string, args: unknown, jwt?: string) {
  const r = await fetch(`${url}/rest/v1/rpc/${fn}`, { method: "POST", headers: { apikey: anon, authorization: `Bearer ${jwt ?? anon}`, "content-type": "application/json", "content-profile": "csdm_api", "accept-profile": "csdm_api" }, body: JSON.stringify(args) });
  return { http: r.status, body: await r.json().catch(() => null) };
}
const pdf = (label: string) => new TextEncoder().encode(`%PDF-1.4\n% synthetic ${label} for the csdm-upload test\n%%EOF\n`);
const sha = async (b: Uint8Array) => [...new Uint8Array(await crypto.subtle.digest("SHA-256", b))].map((x) => x.toString(16).padStart(2, "0")).join("");

const handler = makeHandler({ url, anonKey: anon, serviceKey: service, maxBytes: 4096 });
const up = (jwt: string | null, q: string, body: BodyInit, method = "POST") =>
  handler(new Request(`http://fn.local/csdm-upload?${q}`, { method, headers: jwt ? { authorization: `Bearer ${jwt}` } : {}, body: method === "GET" ? undefined : body }));

const admin = await token("admin@example.test");
const official = await token("match-official@example.test");
const before = await sql("select revision_no from csdm.competition_state where competition_id = 'synthetic-cup'");

// C20: who may call what.
{
  const a = await api("history", { competition: "synthetic-cup" });
  check(a.http === 401 || a.http === 403, "anon executes a wrapper", a);
  const o = await api("history", { competition: "synthetic-cup" }, official);
  check(o.body?.code === "V12_AUTH_DENIED", "non-admin wrapper", o);
  const t = await fetch(`${url}/rest/v1/upload`, { headers: { apikey: anon, authorization: `Bearer ${admin}`, "accept-profile": "csdm" } });
  check(t.status === 406 || t.status === 404, "csdm reachable through the API", t.status);
  const r = await api("record_upload", { p_actor: crypto.randomUUID(), p_competition: "synthetic-cup", p_sha256: "0".repeat(64), p_byte_count: 1, p_original_name: "x.pdf", p_issuer: null }, admin);
  check(r.http === 401 || r.http === 403, "an admin's browser writes an upload record", r);
  check((await up(null, "competition=synthetic-cup&name=a.pdf", pdf("anon"))).status === 401, "anon upload");
  check((await up(official, "competition=synthetic-cup&name=a.pdf", pdf("official"))).status === 403, "non-admin upload");
  pass("C20 anon cannot execute the API; a non-admin gets V12; csdm is not exposed; record_upload is not callable from a browser token; uploads need an admin");
}

// The upload function's own refusals.
{
  check((await up(admin, "competition=synthetic-cup&name=a.pdf", new TextEncoder().encode("<html>not a pdf</html>"))).status === 415, "non-PDF accepted");
  check((await up(admin, "competition=synthetic-cup&name=a.pdf", new Uint8Array(5000).fill(37))).status === 413, "oversized accepted");
  check((await up(admin, "competition=../etc&name=a.pdf", pdf("x"))).status === 400, "path in competition");
  const g = await up(admin, "competition=no-such-cup&name=a.pdf", pdf("ghost"));
  check(g.status === 400 && (await g.json()).code === "V01_BAD_SCOPE", "unknown competition");
  check(await sql("select count(*) from storage.objects where bucket_id = 'csdm-sources' and name like 'no-such-cup/%'") === "0", "object left behind for a refused upload");
  pass("U1 not a PDF (415), over the limit (413), a path for a competition (400), an unknown competition (V01, bytes removed): refused");
}

// End to end: upload → receive → resolve → plan → approve → commit, all through HTTP.
const bytes = pdf("tie-above-time");
const digest = await sha(bytes);
const envelope = JSON.parse(await Deno.readTextFile(`${envDir}/tie-above-time.envelope.json`));
envelope.source_documents[0].sha256 = digest;
envelope.batch_id = crypto.randomUUID();
// 16:00: the officials hold Table 2 at 10:00 after the SQL tests, and V08 is not what this tests.
envelope.candidates[0].identity.local_time = "16:00";
let batch = "", plan: any, key = crypto.randomUUID();
{
  const u = await up(admin, "competition=synthetic-cup&name=tie-above-time.pdf&issuer=synthetic-referee", bytes);
  const ub = await u.json();
  check(u.status === 201 && ub.sha256 === digest && ub.byte_count === bytes.length, "upload", ub);
  const again = await (await up(admin, "competition=synthetic-cup&name=tie-above-time.pdf&issuer=synthetic-referee", bytes)).json();
  check(again.status === "STORED" && again.upload_id !== ub.upload_id, "same bytes again", again);
  check(await sql(`select count(*) from storage.objects where bucket_id = 'csdm-sources' and name = 'synthetic-cup/${digest}.pdf'`) === "1", "one object for one digest");

  // someone else's competition, and a wrong digest
  const other = await (await up(admin, "competition=synthetic-other&name=other.pdf", pdf("other"))).json();
  const x = await api("receive", { envelope, upload_ids: [other.upload_id] }, admin);
  check(x.body?.code === "V14_SOURCE_CONFLICT", "upload of another competition", x);
  const wrong = structuredClone(envelope); wrong.source_documents[0].sha256 = "f".repeat(64);
  const w = await api("receive", { envelope: wrong, upload_ids: [ub.upload_id] }, admin);
  check(w.body?.code === "V14_SOURCE_CONFLICT", "envelope digest differs from the stored bytes", w);
  const o = await api("receive", { envelope, upload_ids: [ub.upload_id] }, official);
  check(o.body?.code === "V12_AUTH_DENIED", "non-admin receive", o);
  pass("U2 the server hashes and stores; the same bytes are one object; another competition's upload, a digest that is not the stored bytes, a non-admin: refused");

  const r = await api("receive", { envelope, upload_ids: [ub.upload_id] }, admin);
  check(r.body?.batch_id && r.body?.status !== "REJECTED", "receive", r);
  batch = r.body.batch_id;
  check(await sql(`select sd.object_key = 'synthetic-cup/${digest}.pdf' and sd.byte_count = ${bytes.length} from csdm.source_document sd join csdm.upload u on u.received_document_id = sd.id where u.id = '${ub.upload_id}'`) === "t", "source document from the server's record");
  await api("decide", { batch, candidate_key: "a2", choice: { action: "exclude" }, reason: "one crew per test" }, admin);
  const q = await api("queue", { batch }, admin);
  check(Array.isArray(q.body?.issues), "queue", q);
  const p = await api("plan", { batch, base_revision: Number(before) }, admin);
  check(p.body?.status === "PREVIEW_READY" && p.body?.plan?.batch_id === batch, "plan", p);
  plan = p.body;
  const stale = await api("plan", { batch, base_revision: Number(before) - 1 }, admin);
  check(stale.body?.code === "V11_STALE_PLAN", "stale base", stale);
  const ack = (plan.plan.warnings ?? []).map((w: any) => w.id);
  const a = await api("approve", { plan: plan.plan_id, digest: plan.digest, acknowledged: ack }, admin);
  check(a.body?.status === "APPROVED", "approve", a);
  pass("U3 the browser's envelope is received against the server's upload record; queue, decision, plan with its preview, stale base V11, approval: all through the API");

  // C20: admin rights revoked between approval and commit.
  await sql(`update public.profiles set role = 'match_official' where user_id = (select id from auth.users where email = 'admin@example.test')`);
  let c;
  try { c = await api("commit", { plan: plan.plan_id, digest: plan.digest, idempotency_key: key }, admin); }
  finally { await sql(`update public.profiles set role = 'admin' where user_id = (select id from auth.users where email = 'admin@example.test')`); }
  check(c.body?.code === "V12_AUTH_DENIED" && await sql("select revision_no from csdm.competition_state where competition_id = 'synthetic-cup'") === before, "commit after the role was revoked", c);
  pass("C20 a commit by an admin whose role was revoked after approval is refused and writes nothing");

  // A timeout: ask the receipt first, then commit, then retry with the same key.
  check((await api("receipt", { competition: "synthetic-cup", idempotency_key: key }, admin)).body?.status === "UNKNOWN_KEY", "receipt before commit");
  c = await api("commit", { plan: plan.plan_id, digest: plan.digest, idempotency_key: key }, admin);
  check(c.body?.status === "COMMITTED" && c.body?.revision_no === Number(before) + 1, "commit", c);
  const again2 = await api("commit", { plan: plan.plan_id, digest: plan.digest, idempotency_key: key }, admin);
  check(again2.body?.replayed === true && again2.body?.revision_no === c.body.revision_no, "retry", again2);
  const rc = await api("receipt", { competition: "synthetic-cup", idempotency_key: key }, admin);
  check(rc.body?.revision_no === c.body.revision_no, "receipt after commit", rc);
  const conflict = await api("commit", { plan: crypto.randomUUID(), digest: plan.digest, idempotency_key: key }, admin);
  check(conflict.body?.status === "ERROR", "same key, another request", conflict);
  const internal = await api("plan", { batch: crypto.randomUUID(), base_revision: 1 }, admin);
  check(internal.body?.code === "INTERNAL" && !/batch/.test(internal.body?.message), "an unexpected error leaks its text", internal);
  const h = await api("history", { competition: "synthetic-cup" }, admin);
  check(h.body?.revisions?.[0]?.revision_no === c.body.revision_no && h.body.revisions[0].origin === "document", "history", h);
  pass(`U4 commit through the API: revision ${c.body.revision_no}; a retry with the same key replays it; the receipt answers before and after; an unexpected error says nothing about its cause; history lists it`);
}

// Evidence drill-down: a short-lived link to exactly the stored bytes, admin only.
{
  const doc = await sql(`select id from csdm.source_document where competition_id = 'synthetic-cup' and sha256 = '${digest}'`);
  check((await up(official, `document=${doc}`, "", "GET")).status === 403, "non-admin link");
  const s = await (await up(admin, `document=${doc}`, "", "GET")).json();
  check(s.url && s.expires_in === 300, "signed link", s);
  const got = new Uint8Array(await (await fetch(s.url)).arrayBuffer());
  check(await sha(got) === digest, "link serves other bytes");
  const direct = await fetch(`${url}/storage/v1/object/public/csdm-sources/synthetic-cup/${digest}.pdf`);
  check(!direct.ok, "the bucket is public");
  pass("U5 an admin gets a 5-minute link to exactly the stored bytes; a non-admin gets none; the bucket is not public");
}

// Retention: what no committed revision cites goes, bytes and row; the rest stays.
{
  const sweeper = makeHandler({ url, anonKey: anon, serviceKey: service, sweepMinDays: 0 });
  const r = await (await sweeper(new Request("http://fn.local/csdm-upload?sweep=1", { method: "POST", headers: { authorization: `Bearer ${admin}` } }))).json();
  check(r.status === "SWEPT" && r.deleted.some((k: string) => k.startsWith("synthetic-other/")) && !r.deleted.includes(`synthetic-cup/${digest}.pdf`), "sweep", r);
  check(await sql("select count(*) from storage.objects where bucket_id = 'csdm-sources' and name like 'synthetic-other/%'") === "0", "swept bytes remain");
  check(await sql(`select count(*) from storage.objects where bucket_id = 'csdm-sources' and name = 'synthetic-cup/${digest}.pdf'`) === "1", "cited bytes swept");
  check(await sql("select count(*) from csdm.upload where competition_id = 'synthetic-other'") === "0", "swept rows remain");
  const o = await (await sweeper(new Request("http://fn.local/csdm-upload?sweep=1", { method: "POST", headers: { authorization: `Bearer ${official}` } }))).status;
  check(o === 403, "non-admin sweep");
  pass("U6 retention: an upload no committed revision cites is deleted, bytes and row; the cited document stays; only an admin can run it");
}
console.log(`S3 API TESTS PASS (${passes})`);
