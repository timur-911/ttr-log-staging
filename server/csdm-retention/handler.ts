// csdm-retention: the daily retention run (entry-point spec §5; owner decision
// of 22 December 2026). Called once a day by the scheduler with the service
// key, never from a browser. Not deployed.
//
// 1. Ask the database what is due (csdm_api.retention_plan).
// 2. Email every admin about each competition whose files go in a day; record
//    the notice only after the mail server accepted the message.
// 3. Delete the bytes of each competition whose notice is a day old and whose
//    date has come; then record the deletion. A failed email delays the
//    deletion; it never skips the warning.
import { type Mail, type Smtp, send } from "./smtp.ts";

export type Env = {
  url: string; serviceKey: string; smtp: Smtp; siteUrl?: string;
  /** keys a caller may present (Authorization: Bearer, or apikey); default: serviceKey */
  acceptKeys?: string[];
  /** tests only: the run's clock */
  now?: () => Date;
  /** tests only: replaces SMTP */
  mailer?: (m: Mail) => Promise<void>;
};
const BUCKET = "csdm-sources";
const json = (status: number, body: unknown) => new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });

function sameSecret(a: string, b: string) {
  const x = new TextEncoder().encode(a), y = new TextEncoder().encode(b);
  let d = x.length ^ y.length;
  for (let i = 0; i < Math.max(x.length, y.length); i++) d |= (x[i] ?? 0) ^ (y[i] ?? 0);
  return d === 0;
}
const fmt = (iso: string, tz: string) =>
  new Intl.DateTimeFormat("ru-RU", { timeZone: tz, dateStyle: "long", timeStyle: "short" }).format(new Date(iso));

export function notice(c: { name: string; ends_on: string; due_at: string; timezone: string; files: number }, siteUrl?: string): Pick<Mail, "subject" | "text"> {
  const when = fmt(c.due_at, c.timezone);
  return {
    subject: `TTR Log: файлы расписаний «${c.name}» будут удалены ${when}`,
    text: [
      `Соревнование «${c.name}» закончилось ${c.ends_on}.`,
      `${when} (${c.timezone}) с сервера будут удалены исходные файлы расписаний: ${c.files}.`,
      "",
      "Записанное расписание, история изменений и названия файлов с их отпечатками останутся.",
      "Удаляются только сами файлы. Если какой-то из них нужен, скачайте его до этого времени.",
      siteUrl ? `\n${siteUrl}` : "",
      "",
      "Это автоматическое письмо: срок хранения — дата окончания соревнования плюс 3 календарных дня.",
    ].join("\n"),
  };
}

export function makeHandler(env: Env) {
  const service: Record<string, string> = env.serviceKey.startsWith("sb_") ? { apikey: env.serviceKey } : { apikey: env.serviceKey, authorization: `Bearer ${env.serviceKey}` };
  const accept = (env.acceptKeys ?? [env.serviceKey]).filter(Boolean);
  const authorized = (req: Request) => {
    const bearer = req.headers.get("authorization") ?? "", apikey = req.headers.get("apikey") ?? "";
    let ok = false;
    for (const k of accept) ok = sameSecret(bearer, `Bearer ${k}`) || sameSecret(apikey, k) || ok;
    return ok;
  };
  const rpc = async (name: string, args: unknown) => {
    const r = await fetch(`${env.url}/rest/v1/rpc/${name}`, {
      method: "POST", headers: { ...service, "content-type": "application/json", "content-profile": "csdm_api", "accept-profile": "csdm_api" }, body: JSON.stringify(args),
    });
    const body = await r.json().catch(() => null);
    if (!r.ok) throw new Error(`${name}: ${r.status} ${JSON.stringify(body)}`);
    return body;
  };
  const mailer = env.mailer ?? ((m: Mail) => send(env.smtp, m));

  return async (req: Request): Promise<Response> => {
    if (req.method !== "POST" || !authorized(req)) {
      return json(401, { status: "REJECTED", code: "V12_AUTH_DENIED" });
    }
    const now = (env.now?.() ?? new Date()).toISOString();
    const out = { now, notified: [] as string[], deleted: [] as { competition_id: string; objects: number }[], errors: [] as string[] };
    try {
      const plan = await rpc("retention_plan", { p_now: now });
      for (const c of plan.notify) {
        if (!plan.recipients.length) { out.errors.push(`${c.competition_id}: no admin has an email address`); continue; }
        try {
          await mailer({ to: plan.recipients, ...notice(c, env.siteUrl) });
          await rpc("retention_notified", { p_competition: c.competition_id, p_recipients: plan.recipients, p_now: now });
          out.notified.push(c.competition_id);
        } catch (e) { out.errors.push(`${c.competition_id}: notice not sent (${(e as Error).message.slice(0, 120)})`); }
      }
      for (const d of plan.delete) {
        const r = await fetch(`${env.url}/storage/v1/object/${BUCKET}`, {
          method: "DELETE", headers: { ...service, "content-type": "application/json" }, body: JSON.stringify({ prefixes: d.object_keys }),
        });
        if (!r.ok) { out.errors.push(`${d.competition_id}: bytes not deleted (${r.status})`); continue; }
        await rpc("retention_deleted", { p_notice: d.notice_id, p_object_keys: d.object_keys, p_now: now });
        out.deleted.push({ competition_id: d.competition_id, objects: d.object_keys.length });
      }
      return json(out.errors.length ? 207 : 200, out);
    } catch (e) {
      out.errors.push((e as Error).message.slice(0, 200));
      return json(500, out);
    }
  };
}
