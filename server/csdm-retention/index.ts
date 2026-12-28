// Edge Function entry. Secrets set with `supabase secrets set`:
//   SMTP_HOST, SMTP_PORT (465), SMTP_USER, SMTP_PASSWORD, MAIL_FROM, SITE_URL (optional).
// The scheduler may present the legacy service_role key or a secret key.
import { makeHandler } from "./handler.ts";
const keys = (name: string): Record<string, string> => { try { return JSON.parse(Deno.env.get(name) ?? "{}"); } catch { return {}; } };
const secret = keys("SUPABASE_SECRET_KEYS"), legacy = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
Deno.serve(makeHandler({
  url: Deno.env.get("SUPABASE_URL")!,
  serviceKey: secret.default ?? legacy!,
  acceptKeys: [legacy ?? "", ...Object.values(secret)].filter(Boolean),
  siteUrl: Deno.env.get("SITE_URL") ?? undefined,
  smtp: {
    host: Deno.env.get("SMTP_HOST")!,
    port: Number(Deno.env.get("SMTP_PORT") ?? 465),
    user: Deno.env.get("SMTP_USER")!,
    password: Deno.env.get("SMTP_PASSWORD")!,
    from: Deno.env.get("MAIL_FROM")!,
  },
}));
