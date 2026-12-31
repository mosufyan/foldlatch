// Runs the real Cloudflare entry point with stand-ins for its storage, clock and limits.
import test from "node:test"; import assert from "node:assert/strict"; import { register } from "node:module";
register("data:text/javascript," + encodeURIComponent(`export async function resolve(s, c, n) { return s === "cloudflare:workers" ? { url: "data:text/javascript,export class DurableObject { constructor(ctx, env) { this.ctx = ctx; this.env = env; } }", shortCircuit: true } : n(s, c); }`));
const { default: worker, ChatObject, MeterObject, ShareObject, UsageObject } = await import("../src/worker.js"); const { CHAT } = await import("../src/chat.js"); const { DAILY } = await import("../src/meter.js");
const b64 = n => Buffer.from(crypto.getRandomValues(new Uint8Array(n))).toString("base64url"), id = () => b64(16), key = () => b64(32);
function world() {
  const files = new Map(), env = { SECRET: "local-only-secret-that-is-long-enough-0123", CREATE_LIMIT: { limit: async () => ({ success: true }) }, VISIT_LIMIT: { limit: async () => ({ success: true }) }, CHAT_LIMIT: { limit: async () => ({ success: true }) }, SEALED: { get: async k => files.has(k) ? { body: files.get(k) } : null, put: async (k, b) => void files.set(k, b), delete: async k => void files.delete(k) } };
  const kind = C => { const all = new Map(); return { all, idFromName: n => n, get: n => { if (!all.has(n)) { const d = new Map(), storage = { d, alarm: null, get: async k => { await null; return structuredClone(d.get(k)); }, put: async (k, v) => { await null; if (typeof k === "object") for (const [a, b] of Object.entries(k)) d.set(a, structuredClone(b)); else d.set(k, structuredClone(v)); }, delete: async k => d.delete(k), deleteAll: async () => { await null; d.clear(); }, setAlarm: async t => { storage.alarm = t; }, deleteAlarm: async () => { storage.alarm = null; } }; const o = new C({ storage, waitUntil() {}, blockConcurrencyWhile: f => f() }, env); o.storage = storage; all.set(n, o); } return all.get(n); } }; };
  env.CHATS = kind(ChatObject); env.USAGE = kind(UsageObject); env.METERS = kind(MeterObject); env.SHARES = kind(ShareObject);
  const api = async (path, method, token, body, ip = "192.0.2.1") => { const b = body === undefined ? undefined : body instanceof Uint8Array ? body : Buffer.from(JSON.stringify(body)); const r = await worker.fetch(new Request("https://x.test/api/chat/" + path, { method, headers: { "cf-connecting-ip": ip, ...(b ? { "content-length": String(b.length) } : {}), ...(token ? { authorization: "Bearer " + token } : {}) }, body: b }), env); return r; };
  return { env, files, api };
}
test("a mailbox works through the real entry point", async () => {
  const w = world(), i = id(), read = key(), write = key(); assert.equal((await w.api("box/" + i, "POST", null, { read, write })).status, 201); assert.equal((await w.api(`box/${i}/messages`, "POST", write, new Uint8Array([1, 2, 3]))).status, 201);
  const b = new Uint8Array(await (await w.api(`box/${i}/messages`, "GET", read)).arrayBuffer()); assert.deepEqual([...b.subarray(8)], [1, 2, 3]); assert.equal((await w.api(`box/${i}/messages`, "GET", write)).status, 403); assert.equal((await w.api("box/" + i, "DELETE", read)).status, 200); assert.equal((await w.api(`box/${i}/messages`, "GET", write)).status, 404); assert.equal(w.env.CHATS.all.get("box/" + i).storage.d.size, 0, "nothing stays");
});
test("a refused creation leaves nothing and removes nothing", async () => {
  const w = world(), i = id(), good = { read: key(), write: key() }; assert.equal((await w.api("box/" + i, "POST", null, { read: "x" })).status, 400); const o = w.env.CHATS.all.get("box/" + i); assert.equal(o.storage.d.size, 0);
  const all = await Promise.all([w.api("box/" + i, "POST", null, { read: "x" }), w.api("box/" + i, "POST", null, good), w.api("box/" + i, "POST", null, { read: "y" }), w.api("box/" + i, "POST", null, good)]); const [bad1, first, bad2, second] = all.map(r => r.status); assert.deepEqual([bad1, bad2], [400, 400]);
  // Both good requests arrive together, so either may win, but only one.
  assert.deepEqual([first, second].sort(), [201, 409]); assert.ok(o.storage.d.has("what")); assert.ok(o.storage.d.has("h"));
  await w.api(`box/${i}/messages`, "POST", good.write, new Uint8Array([7])); await o.alarm(); assert.ok(o.storage.d.has("h"), "waking up early removes nothing");
});
test("a sealed file is deleted by its own clock", async t => {
  const w = world(), i = id(), owner = key(), reader = key(); assert.equal((await w.api("media/" + i, "POST", null, { owner, reader, parts: 1, opens: 1, days: 1 })).status, 201); assert.equal((await w.api(`media/${i}/parts/0`, "PUT", owner, new Uint8Array(50))).status, 200); assert.equal(w.files.size, 1);
  const o = w.env.CHATS.all.get("media/" + i), now = Date.now; assert.ok(o.storage.alarm > now()); o.kept.now = () => now() + 25 * 3600e3; await o.alarm(); assert.equal(w.files.size, 0); assert.equal(o.storage.d.size, 0);
});
test("sizes are checked and counted before anything is stored", async () => {
  const w = world(), i = id(), owner = key(); await w.api("media/" + i, "POST", null, { owner, reader: key(), parts: 1, opens: 1, days: 1 });
  const put = l => worker.fetch(new Request(`https://x.test/api/chat/media/${i}/parts/0`, { method: "PUT", headers: { "cf-connecting-ip": "192.0.2.1", authorization: "Bearer " + owner, ...(l === null ? {} : { "content-length": String(l) }) }, body: new Uint8Array(10) }), w.env);
  assert.equal((await put(CHAT.part + 5000)).status, 413); assert.equal((await put(null)).status, 413); assert.equal((await put(10)).status, 200);
  let r = 0; for (let n = 0; n < DAILY.chatPerNetwork + 5; n++) r = (await w.api("box/" + id(), "POST", null, { read: key(), write: key() }, "198.51.100.7")).status; assert.equal(r, 429); assert.equal((await w.api("box/" + id(), "POST", null, { read: key(), write: key() }, "198.51.100.8")).status, 201);
});

test("file storage stops before it is billed, and the owner hears once", async () => {
  const { Usage, FREE } = await import("../src/usage.js"); let rec, t = Date.parse("2027-01-10"); const u = new Usage({ get: async () => structuredClone(rec), put: async r => { rec = structuredClone(r); } }, () => t);
  assert.equal(await u.use("write"), true); assert.equal(rec.writes, 1);
  let r = await u.review(FREE.stored * 0.5); assert.deepEqual(r.fresh, []);
  r = await u.review(FREE.stored * 0.85); assert.deepEqual(r.fresh, ["stored"]); assert.deepEqual(r.halted, []); assert.deepEqual(r.stopped, []); r = await u.review(FREE.stored * 0.85); assert.deepEqual(r.fresh, ["stored"], "still owed until the email has gone out"); await u.told(r); assert.equal(await u.use("write"), true);
  r = await u.review(FREE.stored * 0.9); assert.deepEqual(r.fresh, [], "told only once");
  r = await u.review(FREE.stored * 0.96); assert.deepEqual(r.stopped, ["stored"]); assert.deepEqual([r.fresh, r.halted], [[], ["stored"]], "told again when uploads stop"); await u.told(r); assert.equal(await u.use("write"), false);
  r = await u.review(FREE.stored * 0.97); assert.deepEqual([r.fresh, r.halted], [[], []], "but only once");
  r = await u.review(FREE.stored * 0.9); assert.deepEqual([r.halted, r.stopped], [[], []]); r = await u.review(FREE.stored * 0.96); assert.deepEqual(r.halted, ["stored"], "and again if uploads start and stop once more"); await u.told(r); assert.equal(await u.use("read"), true, "what is stored can still be opened");
  rec.writes = FREE.writes * 0.96; rec.stored = 0; assert.equal(await u.use("write"), false);
  t = Date.parse("2027-02-01"); assert.equal(await u.use("write"), true, "a new month starts again"); assert.equal(rec.writes, 1); assert.deepEqual(rec.warned, []);
});
test("a full store refuses new files through the real entry point", async () => {
  const w = world(), i = id(), owner = key(); await w.api("media/" + i, "POST", null, { owner, reader: key(), parts: 1, opens: 1, days: 1 });
  const u = w.env.USAGE.get("r2"); await u.review(10e9);
  const r = await worker.fetch(new Request(`https://x.test/api/chat/media/${i}/parts/0`, { method: "PUT", headers: { "cf-connecting-ip": "192.0.2.1", authorization: "Bearer " + owner, "content-length": "10" }, body: new Uint8Array(10) }), w.env);
  assert.equal(r.status, 507); assert.equal(w.files.size, 0);
});

test("the daily check emails when a limit is close, again when uploads stop, and tries again after a failure", async t => {
  const w = world(), sent = [], real = globalThis.fetch; let size = 0, ok = true; w.env.SEALED.list = async () => ({ objects: [{ size }], truncated: false });
  Object.assign(w.env, { ALERT_TO: "owner@example.com", MAIL_KEY: "test", MAIL_FROM: "Foldlatch <codes@example.com>" }); t.after(() => { globalThis.fetch = real; }); t.mock.method(console, "log", () => {}); t.mock.method(console, "error", () => {});
  globalThis.fetch = async (url, o) => { assert.equal(url, "https://api.resend.com/emails"); sent.push(JSON.parse(o.body)); return new Response("{}", { status: ok ? 200 : 500 }); };
  const day = async bytes => { size = bytes; const n = sent.length; let job; await worker.scheduled({}, w.env, { waitUntil: p => { job = p; } }); await job; return sent.slice(n).map(m => m.subject); };
  const near = "Foldlatch: file storage is near the free limit", paused = "Foldlatch: new uploads are paused";
  assert.deepEqual(await day(5e9), []); ok = false; assert.deepEqual(await day(8.1e9), [near]); ok = true; assert.deepEqual(await day(8.1e9), [near], "a failed email is tried again"); assert.deepEqual(await day(8.2e9), []);
  ok = false; assert.deepEqual(await day(9.6e9), [paused]); ok = true; assert.deepEqual(await day(9.6e9), [paused]); assert.deepEqual(await day(9.7e9), []);
  assert.deepEqual(await day(8.5e9), [], "room again: no email"); assert.deepEqual(await day(9.6e9), [paused], "stopped once more");
  delete w.env.ALERT_TO; assert.deepEqual(await day(1e9), []); assert.deepEqual(await day(9.9e9), [], "nobody to tell"); w.env.ALERT_TO = "owner@example.com"; assert.deepEqual(await day(9.9e9), [paused], "told as soon as there is an address");
});
test("jumping straight past both marks sends one email, the one that says uploads stopped", async () => {
  const { Usage, FREE } = await import("../src/usage.js"); let rec; const u = new Usage({ get: async () => structuredClone(rec), put: async r => { rec = structuredClone(r); } });
  const r = await u.review(FREE.stored); assert.deepEqual([r.fresh, r.halted], [["stored"], ["stored"]]); await u.told(r); const n = await u.review(FREE.stored); assert.deepEqual([n.fresh, n.halted], [[], []]);
  delete rec.paused; rec.warned = ["stored"]; assert.deepEqual((await u.review(FREE.stored)).halted, ["stored"], "a record from before this change works too");
});
test("the report says truly when uploads start again", async () => {
  const { report } = await import("../src/usage.js"), u = { stored: 9.6e9, writes: 960000, reads: 5 };
  const full = report(u, ["stored"]), counts = report(u, ["writes"]), both = report(u, ["stored", "writes"]), near = report(u, []);
  assert.ok(full.includes("expired or been deleted") && full.includes("A new month alone doesn’t free any space")); assert.ok(counts.includes("next month, when the counts start over") && !counts.includes("deleted")); assert.ok(both.includes("next month, once stored files have expired")); assert.ok(near.includes("9.60 GB of 10 GB") && !near.includes("start again"));
});

const sealMail = async (contact, to) => { const k = await crypto.subtle.importKey("raw", await crypto.subtle.digest("SHA-256", new TextEncoder().encode("foldlatch/1/trust-mail|" + contact)), "AES-GCM", false, ["encrypt"]), iv = crypto.getRandomValues(new Uint8Array(12)); return Buffer.concat([iv, Buffer.from(await crypto.subtle.encrypt({ name: "AES-GCM", iv }, k, new TextEncoder().encode(to)))]).toString("base64"); };
const trusted = async (w, to) => { const t = { id: id(), owner: key(), contact: key() }; assert.equal((await w.api("trust/" + t.id, "POST", null, { owner: t.owner, contact: t.contact, days: 1, box: Buffer.from("sealed").toString("base64"), mail: await sealMail(t.contact, to) })).status, 201); return t; };
function post(t, answer) { const sent = [], real = globalThis.fetch; globalThis.fetch = async (u, o) => { const s = answer(); if (s === 200) sent.push(JSON.parse(o.body)); return new Response("{}", { status: s }); }; t.after(() => { globalThis.fetch = real; }); return sent; }
test("link codes can't use up the email that warns of emergency access", async t => {
  const w = world(); w.env.MAIL_KEY = "k"; w.env.MAIL_FROM = "a@b.test"; const sent = post(t, () => 200), to = "owner@example.org";
  for (let l = 0; l < 6; l++) {
    const i = id(), access = key(), call = (path, body, token) => { const b = body instanceof Uint8Array ? body : Buffer.from(JSON.stringify(body)); return worker.fetch(new Request(`https://x.test/api/shares/${i}${path}`, { method: body instanceof Uint8Array ? "PUT" : "POST", headers: { "cf-connecting-ip": "192.0.2.9", "content-length": String(b.length), ...(token ? { authorization: "Bearer " + token } : {}) }, body: b }), w.env, { waitUntil() {} }); };
    const { owner } = await (await call("", { access, emails: [to], lifetime: 3600e3, once: false, parts: 1 })).json(); assert.equal((await call("/parts/0", new Uint8Array(40), owner)).status, 200); for (let n = 0; n < 5; n++) assert.equal((await call("/code", { access, email: to })).status, 200);
  }
  await new Promise(r => setTimeout(r, 30)); assert.equal(sent.length, DAILY.mailsPerPerson, "the code emails are used up"); const x = await trusted(w, to);
  assert.equal((await w.api(`trust/${x.id}/ask`, "POST", x.contact)).status, 200); assert.equal(sent.length, DAILY.mailsPerPerson + 1, "the warning still goes");
});
test("the waiting time starts only when the warning is on its way", async t => {
  const w = world(); w.env.MAIL_KEY = "k"; w.env.MAIL_FROM = "a@b.test"; let status = 500; const sent = post(t, () => status), x = await trusted(w, "owner@example.org"), look = async () => (await (await w.api("trust/" + x.id, "GET", x.owner)).json()).asked;
  assert.equal((await w.api(`trust/${x.id}/ask`, "POST", x.contact)).status, 503); assert.equal(await look(), null); assert.equal((await w.api(`trust/${x.id}/open`, "POST", x.contact)).status, 425);
  status = 200; assert.equal((await w.api(`trust/${x.id}/ask`, "POST", x.contact)).status, 200); assert.equal(sent.length, 1); assert.notEqual(await look(), null); await w.api(`trust/${x.id}/ask`, "POST", x.contact); assert.equal(sent.length, 1, "asking again sends nothing more");
  status = 422; const y = await trusted(w, "owner@example.org"); assert.equal((await w.api(`trust/${y.id}/ask`, "POST", y.contact)).status, 200, "an address that can never work doesn't lock the person out"); const z = await trusted(w, "no address"); assert.equal((await w.api(`trust/${z.id}/ask`, "POST", z.contact)).status, 200);
});
test("a busy day can't pass the storage limit, and one network can't fill it", async () => {
  const { Usage, FREE, STOP } = await import("../src/usage.js"); let rec; const u = new Usage({ get: async () => structuredClone(rec), put: async r => { rec = structuredClone(r); } });
  await u.review(FREE.stored * 0.94); let n = 0; while (await u.use("write", 1, 4e6)) n++; assert.ok(rec.stored < FREE.stored * STOP + 4e6 && n > 0); await u.review(FREE.stored * 0.5); assert.equal(await u.use("write", 1, 4e6), true, "the daily check puts in what is really there");
  const w = world(), i = id(), part = l => worker.fetch(new Request(`https://x.test/api/shares/${i}/parts/0`, { method: "PUT", headers: { "cf-connecting-ip": "192.0.2.3", authorization: "Bearer x", ...(l === null ? {} : { "content-length": String(l) }) }, body: new Uint8Array(4) }), w.env, { waitUntil() {} });
  assert.equal((await part(null)).status, 413); assert.equal((await part(50e6)).status, 413); let last; for (let k = 0; k <= DAILY.shareMegabytesPerNetwork / 4; k++) last = (await part(4e6)).status; assert.equal(last, 429);
});
test("dark films may be kept like light ones, shared pages never", async () => {
  const { isSite } = await import("../src/http.js"); for (const p of ["/", "/media/keep.mp4", "/media/dark/keep-dark.mp4", "/style.css"]) assert.ok(isSite(p), p); for (const p of ["/s/x", "/view.js", "/view", "/media/dark/../view.html", "/media/other/x.mp4", "/i"]) assert.ok(!isSite(p), p);
});
