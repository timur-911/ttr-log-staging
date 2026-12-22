// Test helper: serves the csdm-upload handler under Deno on a local port,
// standing in for the Edge runtime that cannot start in the sandbox.
import { makeHandler } from "../../../server/csdm-upload/handler.ts";
Deno.serve({ port: Number(Deno.env.get("PORT")), hostname: "127.0.0.1", onListen: () => console.log("listening") },
  makeHandler({ url: Deno.env.get("API_URL")!, anonKey: Deno.env.get("ANON_KEY")!, serviceKey: Deno.env.get("SERVICE_ROLE_KEY")!,
    allowedOrigins: [Deno.env.get("SITE_ORIGIN")!] }));
