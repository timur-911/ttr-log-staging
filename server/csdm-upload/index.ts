// Edge Function entry. The Supabase runtime provides these three variables.
import { makeHandler } from "./handler.ts";
Deno.serve(makeHandler({
  url: Deno.env.get("SUPABASE_URL")!,
  anonKey: Deno.env.get("SUPABASE_ANON_KEY")!,
  serviceKey: Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  // e.g. "https://ttr-log.example" — the site that hosts the workbench
  allowedOrigins: (Deno.env.get("ALLOWED_ORIGINS") ?? "").split(",").map((s) => s.trim()).filter(Boolean),
}));
