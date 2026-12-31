// Cloudflare entry point. Each share is its own Durable Object, so its requests are handled one at a time and guesses can't race.
import { DurableObject } from "cloudflare:workers";
import { LIMITS, Share, mac } from "./share.js"; import { DAILY, Meter, network } from "./meter.js";
import { alertMessage, handle, HEADERS, ID, isSite, message, refuse, SITE_HEADERS, trustMessage } from "./http.js";
import { Refused } from "./share.js"; import { Usage } from "./usage.js"; import { CHAT, Invite, Mailbox, Media, Trust } from "./chat.js"; import { handleChat } from "./chat-http.js";

/** Counts for one day, then forgets. Named by a keyed hash, so it holds no address of any kind. */
export class MeterObject extends DurableObject {
  async take(max, n) { const s = this.ctx.storage; return this.ctx.blockConcurrencyWhile(() => new Meter({ get: () => s.get("r"), put: async (r, wake) => { await s.put("r", r); await s.setAlarm(wake); } }).take(max, n)); }
  async alarm() { await this.ctx.storage.deleteAll(); }
  /** For the health page: this kind of storage answers. */
  async ready() { await this.ctx.storage.get("r"); return true; }
}
/** The one record of how much file storage is used this month. */
export class UsageObject extends DurableObject {
  usage() { const s = this.ctx.storage; return new Usage({ get: () => s.get("u"), put: u => s.put("u", u) }); }
  async use(kind, n, bytes) { return this.ctx.blockConcurrencyWhile(() => this.usage().use(kind, n, bytes)); }
  async review(stored, listed) { return this.ctx.blockConcurrencyWhile(() => this.usage().review(stored, listed)); }
  async told(what) { return this.ctx.blockConcurrencyWhile(() => this.usage().told(what)); }
}
const usage = env => env.USAGE.get(env.USAGE.idFromName("r2"));
/** File storage, counted against the free allowance. */
const sealed = env => ({
  get: async k => { await usage(env).use("read"); return (await env.SEALED.get(k))?.body ?? null; },
  put: async (k, b) => { if (!await usage(env).use("write", 1, b.byteLength)) throw new Refused(507, "full"); return env.SEALED.put(k, b); },
  delete: k => env.SEALED.delete(k),
});
/** Every day: add up what is stored, and email the owner when anything passes 80% of the free allowance, and again when uploads stop at 95%. */
async function watch(env) {
  let stored = 0, listed = 0, cursor; do { const l = await env.SEALED.list({ cursor, limit: 1000 }); listed++; for (const o of l.objects) stored += o.size; cursor = l.truncated ? l.cursor : undefined; } while (cursor);
  const { fresh, halted, stopped, usage: u } = await usage(env).review(stored, listed);
  console.log("storage", JSON.stringify(u));
  if (!fresh.length && !halted.length || !env.ALERT_TO || !env.MAIL_KEY) return;
  const r = await fetch("https://api.resend.com/emails", { method: "POST", headers: { Authorization: `Bearer ${env.MAIL_KEY}`, "Content-Type": "application/json" }, body: JSON.stringify(alertMessage(env.MAIL_FROM, env.ALERT_TO, u, stopped)) });
  if (r.ok) await usage(env).told({ fresh, halted }); else console.error("alert mail failed", r.status);
}
const take = async (env, what, max, n = 1) => env.METERS.get(env.METERS.idFromName(await mac(env.SECRET, `meter|${what}`))).take(max, n);

export class ShareObject extends DurableObject {
  constructor(ctx, env) { super(ctx, env); this.queue = Promise.resolve(); }
  share(id) {
    const s = this.ctx.storage, env = this.env;
    if ((env.SECRET ?? "").length < 32) throw new Error("SECRET is not set");
    return new Share({
      id, secret: env.SECRET,
      store: { get: () => s.get("r"), put: async (r, wake) => { await s.put({ r, id }); await s.setAlarm(wake); }, clear: async () => { await s.deleteAlarm(); await s.deleteAll(); } },
      blobs: sealed(env),
      mail: async (to, code) => {
        if (!await take(env, `mail|${to}`, DAILY.mailsPerPerson) || !await take(env, "mails", DAILY.mails)) { console.error("daily mail limit reached"); return false; }
        const r = await fetch("https://api.resend.com/emails", { method: "POST", headers: { Authorization: `Bearer ${env.MAIL_KEY}`, "Content-Type": "application/json" }, body: JSON.stringify(message(env.MAIL_FROM, to, code)) });
        if (!r.ok) console.error("mail failed", r.status); // never the address or the code
        return r.ok;
      },
    });
  }
  one(work) { const p = this.queue.then(work, work); this.queue = p.catch(() => {}); return p; }
  async fetch(req) {
    const [, , , id, ...rest] = new URL(req.url).pathname.split("/");
    try { return await handle(req, this.share(id), rest.join("/"), p => this.ctx.waitUntil(p), w => this.one(w)); } catch (e) { return refuse(e); }
  }
  /** Sealed files are deleted when the link ends, whether or not anyone comes back. */
  async alarm() { await this.one(async () => { const id = await this.ctx.storage.get("id"); if (id) await this.share(id).live().catch(e => { if (!(e instanceof Refused)) throw e; }); }); }
}

const store = s => ({ get: k => s.get(k), put: (k, v) => s.put(k, v), delete: k => s.delete(k), wake: t => s.setAlarm(t), clear: async () => { await s.deleteAlarm(); await s.deleteAll(); } });
/** One mailbox, invitation or sealed file of a chat. The address says which kind, and it never changes. */
/** Tells the owner someone asked for emergency access. It names no one and holds nothing secret. True once it's on its way, false if it
 *  should be tried again, null if this address can never be written to. Its limits are its own: link codes can't use them up. */
async function trustMail(env, to, days) {
  if (!/^[^@\s]{1,64}@[^@\s]{1,190}$/.test(to)) return null; if (!env.MAIL_KEY) return false;
  if (!await take(env, `trust-mail|${to}`, DAILY.trustMailsPerPerson) || !await take(env, "trust-mails", DAILY.trustMails)) return false;
  const r = await fetch("https://api.resend.com/emails", { method: "POST", headers: { Authorization: `Bearer ${env.MAIL_KEY}`, "Content-Type": "application/json" }, body: JSON.stringify(trustMessage(env.MAIL_FROM, to, days)) });
  if (!r.ok) console.error("trust mail failed", r.status); return r.ok ? true : r.status === 422 ? null : false;
}
export class ChatObject extends DurableObject {
  constructor(ctx, env) { super(ctx, env); this.queue = Promise.resolve(); }
  thing(kind, id) { const o = { id, store: store(this.ctx.storage), blobs: sealed(this.env), mail: (to, days) => trustMail(this.env, to, days) }; return this.kept ??= new { box: Mailbox, invite: Invite, media: Media, trust: Trust }[kind](o); }
  one(work) { const p = this.queue.then(work, work); this.queue = p.catch(() => {}); return p; }
  async fetch(req) { const [, , , kind, id, ...rest] = new URL(req.url).pathname.split("/"); const s = this.ctx.storage, making = req.method === "POST" && !rest.join("/");
    // The note of what this is comes and goes in the same turn as the thing itself, so a refused request leaves nothing and removes nothing.
    const make = async w => { await s.put("what", { kind, id }); try { return await w(); } finally { if (!await s.get("h")) await s.deleteAll(); } };
    return handleChat(req, kind, this.thing(kind, id), rest.join("/"), w => this.one(making ? () => make(w) : w)); }
  async alarm() { const w = await this.ctx.storage.get("what"); if (w) await this.one(() => this.thing(w.kind, w.id).tidy()); else await this.ctx.storage.deleteAll(); }
}
/**
 * What an outside monitor looks at. It says only whether the parts that sharing and chat need are answering: never which one isn't, a count or a version.
 * The answer is kept for a minute, so asking often costs nothing.
 */
let health = { at: 0, ok: false };
async function healthy(env, now = Date.now()) {
  if (now - health.at < 60e3) return health.ok;
  let timer; const late = new Promise((_, no) => { timer = setTimeout(() => no(new Error("slow")), 5e3); });
  const parts = async () => { if ((env.SECRET ?? "").length < 32 || !env.MAIL_KEY) throw new Error("a secret is missing"); await Promise.all([env.METERS.get(env.METERS.idFromName("health")).ready(), env.SEALED.head("health")]); return true; };
  const ok = await Promise.race([parts(), late]).catch(e => { console.error("health", e.message); return false; }).finally(() => clearTimeout(timer));
  health = { at: now, ok }; return ok;
}
export default {
  async scheduled(_, env, ctx) { ctx.waitUntil(watch(env)); },
  async fetch(req, env) {
    const url = new URL(req.url), p = url.pathname.split("/");
    if (url.pathname === "/health" && ["GET", "HEAD"].includes(req.method)) { const ok = await healthy(env); return new Response(req.method === "HEAD" ? null : ok ? "foldlatch ok" : "unavailable", { status: ok ? 200 : 503, headers: { ...HEADERS, "Content-Type": "text/plain; charset=utf-8" } }); }
    if (p[1] === "api" && p[2] === "shares" && ID.test(p[3] ?? "")) {
      const ip = network(req.headers.get("cf-connecting-ip") ?? ""), creating = req.method === "POST" && !p[4];
      const { success } = await (creating ? env.CREATE_LIMIT : env.VISIT_LIMIT).limit({ key: ip });
      if (!success) return refuse(new Refused(429, "wait"));
      if (creating && (!await take(env, `net|${ip}`, DAILY.sharesPerNetwork) || !await take(env, "shares", DAILY.shares))) return refuse(new Refused(429, "wait"));
      if (req.method === "PUT") {
        const l = Number(req.headers.get("content-length")); if (!(l > 0) || l > LIMITS.partBytes) return refuse(new Refused(413, "size"));
        if (!await take(env, `share-bytes|${ip}`, DAILY.shareMegabytesPerNetwork, l / 1e6)) return refuse(new Refused(429, "wait"));
      }
      return env.SHARES.get(env.SHARES.idFromName(p[3])).fetch(req);
    }
    if (p[1] === "api" && p[2] === "chat" && ["box", "invite", "media", "trust"].includes(p[3]) && ID.test(p[4] ?? "")) {
      const ip = network(req.headers.get("cf-connecting-ip") ?? ""), creating = req.method === "POST" && !p[5];
      if (!(await (creating ? env.CREATE_LIMIT : env.CHAT_LIMIT).limit({ key: "chat|" + ip })).success) return refuse(new Refused(429, "wait"));
      if (creating && (!await take(env, `chat-${p[3]}|${ip}`, DAILY.chatPerNetwork) || !await take(env, "chat-" + p[3], DAILY.chat))) return refuse(new Refused(429, "wait"));
      if (p.slice(5).some(x => !x)) return refuse(new Refused(404, "gone"));
      if (req.method === "PUT" || (req.method === "POST" && p[5] === "messages")) {
        const put = req.method === "PUT", l = Number(req.headers.get("content-length")); if (!(l > 0) || l > (put ? CHAT.part + 4096 : CHAT.message)) return refuse(new Refused(413, "size")); const mb = l / 1e6;
        if (!await take(env, `chat-bytes|${ip}`, DAILY.chatMegabytesPerNetwork, mb) || (put && !await take(env, "chat-bytes", DAILY.chatMegabytes, mb))) return refuse(new Refused(429, "wait"));
      }
      return env.CHATS.get(env.CHATS.idFromName(`${p[3]}/${p[4]}`)).fetch(req);
    }
    if (p[1] === "api") return refuse(new Refused(404, "gone"));
    const page = await env.ASSETS.fetch(p[1] === "s" || p[1] === "i" ? new Request(new URL(p[1] === "i" ? "/invite" : "/view", url), { headers: req.headers }) : req);
    const r = new Response(page.body, page); for (const [k, v] of Object.entries(isSite(url.pathname) ? SITE_HEADERS : HEADERS)) r.headers.set(k, v);
    return r;
  },
};
