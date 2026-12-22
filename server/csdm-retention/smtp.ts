// A minimal SMTP client: implicit TLS (port 465), AUTH PLAIN, one message.
// No imports. Supabase Edge Functions refuse outgoing ports 25 and 587, so
// submission is on 465 (supported by Gmail, Yandex, Mail.ru and most hosts).
export type Smtp = {
  host: string; port: number; user: string; password: string; from: string;
  /** tests only: a plain connection to a local fake server */
  insecure?: boolean;
};
export type Mail = { to: string[]; subject: string; text: string };

const enc = new TextEncoder(), dec = new TextDecoder();
const b64 = (s: string) => { let bin = ""; for (const b of enc.encode(s)) bin += String.fromCharCode(b); return btoa(bin); };
const clean = (s: string) => { if (/[\r\n]/.test(s)) throw new Error("header injection"); return s; };
const address = (s: string) => { if (!/^[^\s<>@,;]+@[^\s<>@,;]+$/.test(s)) throw new Error("bad address"); return s; };

export async function send(cfg: Smtp, mail: Mail): Promise<void> {
  if (!mail.to.length) throw new Error("no recipients");
  const from = address(cfg.from), to = mail.to.map(address);
  const conn = cfg.insecure
    ? await Deno.connect({ hostname: cfg.host, port: cfg.port })
    : await Deno.connectTls({ hostname: cfg.host, port: cfg.port });
  let buf = "";
  const reply = async (): Promise<[number, string]> => {
    // A reply ends at a line "NNN " (multi-line replies use "NNN-").
    for (;;) {
      const lines = buf.split("\r\n");
      for (let i = 0; i < lines.length - 1; i++) {
        if (/^\d{3} /.test(lines[i]) || /^\d{3}$/.test(lines[i])) {
          const text = lines.slice(0, i + 1).join("\n");
          buf = lines.slice(i + 1).join("\r\n");
          return [Number(lines[i].slice(0, 3)), text];
        }
      }
      const chunk = new Uint8Array(4096);
      const n = await conn.read(chunk);
      if (n === null) throw new Error("SMTP connection closed");
      buf += dec.decode(chunk.subarray(0, n));
    }
  };
  const step = async (line: string | null, ok: number[]) => {
    if (line !== null) await conn.write(enc.encode(line + "\r\n"));
    const [code, text] = await reply();
    if (!ok.includes(code)) throw new Error(`SMTP ${code}: ${line?.startsWith("AUTH") ? "AUTH" : text.slice(0, 200)}`);
  };
  try {
    await step(null, [220]);
    await step(`EHLO ttr-log`, [250]);
    await step(`AUTH PLAIN ${b64(`\0${cfg.user}\0${cfg.password}`)}`, [235]);
    await step(`MAIL FROM:<${from}>`, [250]);
    for (const r of to) await step(`RCPT TO:<${r}>`, [250, 251]);
    await step("DATA", [354]);
    const body = b64(mail.text).replace(/.{1,76}/g, "$&\r\n");
    const msg = [
      `From: ${from}`, `To: ${to.join(", ")}`, `Subject: =?UTF-8?B?${b64(clean(mail.subject))}?=`,
      `Date: ${new Date().toUTCString()}`, `Message-ID: <${crypto.randomUUID()}@ttr-log>`,
      "MIME-Version: 1.0", "Content-Type: text/plain; charset=utf-8", "Content-Transfer-Encoding: base64", "", body,
    ].join("\r\n");
    await step(msg + "\r\n.", [250]);
    await step("QUIT", [221]).catch(() => {});
  } finally {
    try { conn.close(); } catch { /* closed */ }
  }
}
