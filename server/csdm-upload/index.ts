// Edge Function entry. The Supabase runtime provides the URL and the keys:
// the new publishable/secret keys where the project has them, else the legacy ones.
import { makeHandler } from "./handler.ts";
const keys = (name: string): Record<string, string> => { try { return JSON.parse(Deno.env.get(name) ?? "{}"); } catch { return {}; } };
Deno.serve(makeHandler({
  url: Deno.env.get("SUPABASE_URL")!,
  anonKey: keys("SUPABASE_PUBLISHABLE_KEYS").default ?? Deno.env.get("SUPABASE_ANON_KEY")!,
  serviceKey: keys("SUPABASE_SECRET_KEYS").default ?? Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  // e.g. "https://ttr-log.example" — the site that hosts the workbench
  allowedOrigins: (Deno.env.get("ALLOWED_ORIGINS") ?? "").split(",").map((s) => s.trim()).filter(Boolean),
}));
