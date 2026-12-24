import test from "node:test"; import assert from "node:assert/strict"; import { gzipSync } from "node:zlib"; import { serveOwner } from "../dev/owner.js"; import { check, NOTICE_DAYS, PERKS, START } from "../src/plan.js"; import { raw } from "../src/passkey.js"; import { reader, totals } from "../src/sales.js";
const enc = new TextEncoder(), b64 = b => Buffer.from(b).toString("base64url"), DAY = 86400e3, iso = t => new Date(t).toISOString().slice(0, 10), sha = async b => new Uint8Array(await crypto.subtle.digest("SHA-256", b));
const der = r => { const one = n => { let v = [...n]; while (v.length > 1 && !v[0]) v.shift(); if (v[0] & 128) v.unshift(0); return [2, v.length, ...v]; }, b = [...one(r.subarray(0, 32)), ...one(r.subarray(32))]; return new Uint8Array([48, b.length, ...b]); };
class Key { // a passkey in software
  static async make() { const k = new Key(); k.pair = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]); k.id = b64(crypto.getRandomValues(new Uint8Array(20))); k.count = 0; return k; }
  async data(host, flags = 5) { const d = new Uint8Array(37); d.set(await sha(enc.encode(host))); d[32] = flags; new DataView(d.buffer).setUint32(33, ++this.count); return d; }
  client(type, challenge, origin) { return enc.encode(JSON.stringify({ type, challenge, origin })); }
  async create(q, o) { return { id: this.id, client: b64(this.client("webauthn.create", q.challenge, o.origin)), auth: b64(await this.data(o.host ?? "localhost", o.flags)), key: b64(await crypto.subtle.exportKey("spki", this.pair.publicKey)) }; }
  async use(q, o) { const c = this.client(o.type ?? "webauthn.get", q.challenge, o.origin), d = await this.data(o.host ?? "localhost", o.flags), m = Buffer.concat([d, await sha(c)]); return { id: this.id, client: b64(c), auth: b64(d), sig: b64(der(new Uint8Array(await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, this.pair.privateKey, m)))) }; }
}
async function room(o = {}) {
  const c = { t: 1.8e12 }, x = await serveOwner(0, { now: () => c.t, setup: "setup-code-that-is-long-enough", ...o }); test.after(() => x.server.close()); const origin = `http://localhost:${x.port}`; let jar = "";
  const api = async (p, body, h = {}) => { const r = await fetch(`http://127.0.0.1:${x.port}${p}`, { method: body === undefined ? "GET" : "POST", headers: { origin, "content-type": "application/json", cookie: jar, ...h }, body: body === undefined ? undefined : JSON.stringify(body) }), s = r.headers.get("set-cookie"); if (s) jar = s.split(";")[0]; return { status: r.status, headers: r.headers, ...await r.json().catch(() => ({})) }; };
  const key = await Key.make(), start = async () => { const q = await api("/api/setup/start", { code: x.setup }); return api("/api/setup/finish", { code: x.setup, name: "Phone", answer: await key.create(q, { origin }) }); };
  const publish = async (plan, k = key, how = {}) => { const q = await api("/api/publish/start", { plan, note: "why" }); return q.status !== 200 ? q : api("/api/publish/finish", { answer: await k.use(q, { origin, ...how }) }); };
  return { c, x, api, key, origin, start, publish, jar: v => { if (v !== undefined) jar = v; return jar; } };
}
const plan = (live, perks = {}, freeItems = 250) => ({ live, freeItems, perks: { ...START.perks, ...perks } }), plus = (from, keep = true) => ({ plan: "plus", from, keep });

test("the owner sets up, publishes, and the app can check the signature", async () => {
  const r = await room(); assert.equal((await r.start()).status, 200); assert.equal((await r.api("/api/state")).keys.length, 1);
  const done = await r.publish(plan(true, { items: plus(iso(r.c.t)) })); assert.equal(done.status, 200); assert.equal(done.current.seq, 1); assert.equal(done.launched, true); assert.equal(done.current.by, "Phone");
  const p = await (await fetch(`http://127.0.0.1:${r.x.port}/plan.json`)).json(), body = Buffer.from(p.plan, "base64"), m = Buffer.concat([Buffer.from("foldlatch/1/plan\n"), body]), ok = b => crypto.subtle.verify({ name: "ECDSA", hash: "SHA-256" }, r.x.publicKey, Buffer.from(p.sig, "base64"), b); assert.ok(await ok(m)); m[30] ^= 1; assert.ok(!await ok(m)); assert.equal(JSON.parse(body).seq, 1); assert.ok(!body.toString().includes("Phone") && !body.toString().includes("why"));
});
test("nobody gets in without the passkey", async () => {
  const r = await room(); assert.equal((await r.api("/api/state")).status, 401); assert.equal((await r.api("/api/setup/start", { code: "wrong" })).status, 403); await r.start(); assert.equal((await r.api("/api/setup/start", { code: r.x.setup })).status, 403, "a setup code works once"); r.jar("");
  for (const p of ["publish/start", "publish/finish", "keys/start", "keys/allow", "keys/finish", "keys/drop", "keys/dropped", "sales"]) assert.equal((await r.api(`/api/${p}`, {})).status, 401, p);
  const enter = async (k, how = {}) => { const q = await r.api("/api/signin/start", {}); return r.api("/api/signin/finish", { answer: await k.use(how.old ?? q, { origin: r.origin, ...how }) }); };
  assert.equal((await enter(await Key.make())).status, 403); for (const how of [{ origin: "https://evil.example" }, { host: "evil.example" }, { flags: 1 }, { flags: 4 }, { type: "webauthn.create" }]) assert.equal((await enter(r.key, how)).status, 403, JSON.stringify(how));
  const q = await r.api("/api/signin/start", {}), a = await r.key.use(q, { origin: r.origin }), bad = { ...a, sig: b64(der(crypto.getRandomValues(new Uint8Array(64)))) }; assert.equal((await r.api("/api/signin/finish", { answer: bad })).status, 403); assert.equal((await r.api("/api/signin/finish", { answer: a })).status, 403, "a challenge works once, even after a wrong try");
  assert.equal((await enter(r.key)).status, 200); assert.equal((await r.api("/api/state")).status, 200); r.key.count = 0; assert.equal((await enter(r.key)).status, 403, "a copied key falls behind"); r.key.count = 50; const late = await r.api("/api/signin/start", {}); r.c.t += 6 * 60e3; assert.equal((await enter(r.key, { old: late })).status, 403);
});
test("a stolen session can look, but can't change anything", async () => {
  const r = await room(); await r.start(); const thief = await Key.make(); assert.equal((await r.publish(plan(true), thief)).status, 403); assert.equal((await r.api("/api/state")).current.seq, 0);
  const s = await r.api("/api/signin/start", {}); assert.equal((await r.api("/api/publish/finish", { answer: await r.key.use(s, { origin: r.origin }) })).status, 403, "a sign-in can't be reused to publish"); assert.equal((await r.api("/api/keys/finish", { name: "x", answer: await thief.create(s, { origin: r.origin }) })).status, 403);
  assert.equal((await r.api("/api/publish/start", { plan: plan(true) }, { origin: "https://evil.example" })).status, 403); assert.equal((await r.api("/api/publish/start", { plan: plan(true) }, { "content-type": "text/plain" })).status, 403);
  r.c.t += 31 * 60e3; assert.equal((await r.api("/api/state")).status, 401, "sessions end");
});
test("devices can be added and removed, but never the last one", async () => {
  const r = await room(); await r.start(); const mac = await Key.make(), o = { origin: r.origin }; assert.equal((await r.api("/api/keys/drop", { id: r.key.id })).status, 409);
  const next = await r.api("/api/keys/allow", { answer: await r.key.use(await r.api("/api/keys/start", {}), o) }); assert.equal((await r.api("/api/keys/finish", { name: "Mac", answer: await mac.create(next, o) })).keys.length, 2);
  const q = await r.api("/api/keys/drop", { id: r.key.id }); assert.equal((await r.api("/api/keys/dropped", { answer: await mac.use(q, o) })).left, 1); assert.equal((await r.api("/api/state")).status, 401);
  const s = await r.api("/api/signin/start", {}); assert.equal((await r.api("/api/signin/finish", { answer: await r.key.use(s, o) })).status, 403); const t = await r.api("/api/signin/start", {}); assert.equal((await r.api("/api/signin/finish", { answer: await mac.use(t, o) })).status, 200);
});
test("promises to people who already have the app are kept", async () => {
  const now = 1.8e12, soon = iso(now + 5 * DAY), later = iso(now + (NOTICE_DAYS + 1) * DAY), today = iso(now), old = plan(true, { items: plus(today) }, 300);
  assert.throws(() => check(plan(true, { items: plus(today), clip: plus(soon) }, 300), old, true, now), /30 days/); assert.doesNotThrow(() => check(plan(true, { items: plus(today), clip: plus(later) }, 300), old, true, now)); assert.throws(() => check(plan(true, { items: plus(today) }, 250), old, true, now), /only go up/); assert.throws(() => check(plan(true, { items: plus(today, false) }, 300), old, true, now), /early users/);
  assert.doesNotThrow(() => check(plan(true, {}, 300), old, true, now), "making something free is always allowed"); assert.doesNotThrow(() => check(plan(true, { clip: plus(today) }), START, false, now), "before launch there is nobody to warn");
  const planned = plan(true, { clip: plus(later) }); assert.throws(() => check(plan(true, { clip: plus(soon) }), planned, true, now), /30 days/); assert.doesNotThrow(() => check(planned, planned, true, now + 25 * DAY), "a date already announced stands");
});
test("security can't be sold, and nonsense is refused", () => {
  for (const p of [null, {}, plan("yes"), plan(true, {}, 10), plan(true, {}, 1.5), plan(true, { decoy: plus("2027-01-01") }), plan(true, { clip: plus("2027-02-30") }), plan(true, { clip: { plan: "plus", from: "2027-01-01" } }), plan(true, { clip: { plan: "gone" } }), { live: true, freeItems: 250, perks: {} }]) assert.throws(() => check(p, START, false, 1.8e12)); assert.deepEqual(Object.keys(check({ ...plan(true), extra: 1 }, START, false, 1.8e12)), ["live", "freeItems", "perks"]);
  for (const k of ["decoy", "attempts", "view", "export", "delete", "recovery", "mark", "browser"]) assert.ok(!Object.hasOwn(PERKS, k)); for (const bad of [[], [48], [48, 2, 2, 1], [48, 6, 2, 1, 1, 2, 9, 1]]) assert.throws(() => raw(new Uint8Array(bad)));
});
test("Apple's report becomes totals without anything personal", async () => {
  const head = ["Provider", "SKU", "Developer", "Title", "Version", "Product Type Identifier", "Units", "Developer Proceeds", "Begin Date", "Currency of Proceeds"], row = o => head.map(h => o[h] ?? "").join("\t");
  const tsv = [head.join("\t"), row({ SKU: "app", "Product Type Identifier": "1F", Units: "12", "Developer Proceeds": "0" }), row({ SKU: "app", "Product Type Identifier": "7", Units: "90" }), row({ SKU: "com.foldlatch.plus.yearly", "Product Type Identifier": "IAY", Units: "2", "Developer Proceeds": "16.99", "Currency of Proceeds": "USD" }), row({ SKU: "com.foldlatch.plus.yearly", "Product Type Identifier": "IAY", Units: "-1", "Developer Proceeds": "16.99", "Currency of Proceeds": "USD" })].join("\r\n");
  assert.deepEqual(totals(tsv), { downloads: 12, sold: { "com.foldlatch.plus.yearly": 1 }, proceeds: { USD: 16.99 } }); assert.throws(() => totals("<html>"));
  const k = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]), pem = `-----BEGIN PRIVATE KEY-----\n${Buffer.from(await crypto.subtle.exportKey("pkcs8", k.privateKey)).toString("base64")}\n-----END PRIVATE KEY-----`, seen = []; // gitleaks:allow (fresh test key made each run)
  const read = reader({ issuer: "i", keyId: "k", key: pem, vendor: "8" }, async (u, o) => { seen.push(u.searchParams.get("filter[reportDate]")); const [h, b, s] = o.headers.Authorization.slice(7).split("."); assert.ok(await crypto.subtle.verify({ name: "ECDSA", hash: "SHA-256" }, k.publicKey, Buffer.from(s, "base64url"), enc.encode(`${h}.${b}`))); return seen.length === 1 ? new Response(null, { status: 404 }) : new Response(gzipSync(tsv)); });
  const a = await read(null, 1.8e12), b = await read(a, 1.8e12); assert.equal(Object.keys(a.days).length, 11); assert.equal(Object.keys(b.days).length, 23); assert.equal(seen.filter(d => d === seen[0]).length, 2, "a day that wasn't ready is asked for again");
  await assert.rejects(reader({ issuer: "i", keyId: "k", key: pem, vendor: "8" }, async () => new Response("", { status: 403 }))(null, 1.8e12), /Sales role/);
});
test("the page is served locked down", async () => { const r = await room(); for (const f of ["", "app.js", "style.css"]) { const q = await fetch(`http://127.0.0.1:${r.x.port}/${f}`); assert.equal(q.status, 200); assert.match(q.headers.get("content-security-policy"), /default-src 'none'/); } assert.equal((await fetch(`http://127.0.0.1:${r.x.port}/../src/plan.js`)).status, 404); });
test("a slow sender holds nobody up", async () => {
  const { handleOwner } = await import("../src/owner-http.js"); let queue = Promise.resolve(); const one = work => { const p = queue.then(work); queue = p.catch(() => {}); return p; };
  const site = { origin: "https://owner.test", host: "owner.test" }, owner = { site, current: async () => "{}" };
  let end; const slow = new ReadableStream({ start(c) { end = () => c.close(); } });
  const stuck = handleOwner(new Request("https://owner.test/api/signin/start", { method: "POST", headers: { origin: site.origin, "content-type": "application/json" }, body: slow, duplex: "half" }), owner, one);
  const r = await Promise.race([handleOwner(new Request("https://owner.test/plan.json"), owner, one), new Promise(ok => setTimeout(() => ok("waited"), 1000))]); assert.notEqual(r, "waited"); assert.equal(r.status, 200); end(); await stuck;
});
