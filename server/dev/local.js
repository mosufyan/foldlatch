// Local stand-in for Cloudflare, for development and tests. Codes are printed, not emailed. Never expose it to a network.
import http from "node:http"; import { readFile } from "node:fs/promises";
import { Share } from "../src/share.js"; import { handle, HEADERS, ID } from "../src/http.js"; import { Invite, Mailbox, Media, Trust } from "../src/chat.js"; import { handleChat } from "../src/chat-http.js";
export function serve(port = 8787, { now = Date.now, print = true } = {}) {
  const records = new Map(), files = new Map(), queues = new Map(), mails = [];
  const share = id => new Share({ id, now, secret: "local-only-secret-that-is-long-enough-0123",
    store: { get: async () => structuredClone(records.get(id)), put: async r => void records.set(id, structuredClone(r)), clear: async () => void records.delete(id) },
    blobs: { get: async k => files.get(k) ?? null, put: async (k, b) => void files.set(k, b), delete: async k => void files.delete(k) },
    mail: async (to, code) => { if (mails.fail) return false; mails.push({ to, code }); if (print) console.log(`code for ${to}: ${code}`); return true; } });
  const chats = new Map(), chat = (kind, id) => { const k = `${kind}/${id}`; if (!chats.has(k)) { const d = new Map(), o = { id, now, store: { get: async n => structuredClone(d.get(n)), put: async (n, v) => void d.set(n, structuredClone(v)), delete: async n => void d.delete(n), wake: async () => {}, clear: async () => d.clear() }, blobs: { get: async n => files.get(n) ?? null, put: async (n, b) => void files.set(n, b), delete: async n => void files.delete(n) } }; o.mail = async (to, days) => { mails.push({ to, days }); return true; }; chats.set(k, { thing: new { box: Mailbox, invite: Invite, media: Media, trust: Trust }[kind](o), d }); } return chats.get(k); };
  const s = http.createServer(async (q, a) => {
    const u = new URL(q.url, "http://localhost"), p = u.pathname.split("/"); let r;
    if (p[1] === "api" && p[2] === "shares" && ID.test(p[3] ?? "")) {
      const chunks = []; for await (const c of q) chunks.push(c); const body = Buffer.concat(chunks);
      const req = new Request(u, { method: q.method, headers: Object.entries(q.headers).filter(([k]) => !["connection", "transfer-encoding"].includes(k)), body: ["GET", "HEAD"].includes(q.method) ? undefined : body });
      const one = w => { const x = (queues.get(p[3]) ?? Promise.resolve()).then(w, w); queues.set(p[3], x.catch(() => {})); return x; }; r = await handle(req, share(p[3]), p.slice(4).join("/"), () => {}, one);
    } else if (p[1] === "api" && p[2] === "chat" && ["box", "invite", "media", "trust"].includes(p[3]) && ID.test(p[4] ?? "") && !p.slice(5).some(x => !x)) {
      const chunks = []; for await (const c of q) chunks.push(c);
      const req = new Request(u, { method: q.method, headers: Object.entries(q.headers).filter(([k]) => !["connection", "transfer-encoding"].includes(k)), body: ["GET", "HEAD"].includes(q.method) ? undefined : Buffer.concat(chunks) }), k = p[3] + p[4];
      r = await handleChat(req, p[3], chat(p[3], p[4]).thing, p.slice(5).join("/"), w => { const x = (queues.get(k) ?? Promise.resolve()).then(w, w); queues.set(k, x.catch(() => {})); return x; });
    } else {
      const f = p[1] === "s" ? "view.html" : p[1] === "i" ? "invite.html" : p[1]; const t = { html: "text/html; charset=utf-8", js: "text/javascript", css: "text/css" }[f.split(".").pop()];
      try { if (!/^[a-z]+\.(html|js|css)$/.test(f)) throw 0; r = new Response(await readFile(new URL(`../public/${f}`, import.meta.url)), { headers: { ...HEADERS, "Content-Type": t } }); } catch { r = new Response("Not found", { status: 404, headers: HEADERS }); }
    }
    a.writeHead(r.status, Object.fromEntries(r.headers)); a.end(Buffer.from(await r.arrayBuffer()));
  });
  return new Promise(ok => s.listen(port, "127.0.0.1", () => ok({ server: s, port: s.address().port, records, files, mails, share, chats })));
}
if (process.argv[1] === new URL(import.meta.url).pathname) { const x = await serve(); console.log(`http://localhost:${x.port}`); }
