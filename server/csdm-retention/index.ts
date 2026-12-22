// Edge Function entry. Secrets set with `supabase secrets set`:
//   SMTP_HOST, SMTP_PORT (465), SMTP_USER, SMTP_PASSWORD, MAIL_FROM, SITE_URL (optional).
import { makeHandler } from "./handler.ts";
Deno.serve(makeHandler({
  url: Deno.env.get("SUPABASE_URL")!,
  serviceKey: Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  siteUrl: Deno.env.get("SITE_URL") ?? undefined,
  smtp: {
    host: Deno.env.get("SMTP_HOST")!,
    port: Number(Deno.env.get("SMTP_PORT") ?? 465),
    user: Deno.env.get("SMTP_USER")!,
    password: Deno.env.get("SMTP_PASSWORD")!,
    from: Deno.env.get("MAIL_FROM")!,
  },
}));
