import test from "node:test"; import assert from "node:assert/strict"; import { serve } from "../dev/local.js"; import { LIMITS, isEmail } from "../src/share.js"; import { DAY, Meter, network } from "../src/meter.js"; import "../public/open.js";
const { keys, part, unpack } = globalThis.openShare, enc = new TextEncoder(), id = () => Buffer.from(crypto.getRandomValues(new Uint8Array(16))).toString("base64url");
let clock = 1.8e12; const x = await serve(0, { now: () => clock, print: false }); test.after(() => x.server.close());
const api = async (i, path, method, body, token) => { const r = await fetch(`http://127.0.0.1:${x.port}/api/shares/${i}${path}`, { method, headers: token ? { authorization: `Bearer ${token}` } : {}, body: body instanceof Uint8Array ? body : body && JSON.stringify(body) }); const b = new Uint8Array(await r.arrayBuffer()); let j; try { j = JSON.parse(new TextDecoder().decode(b)); } catch {} return { status: r.status, bytes: b, ...j, headers: r.headers }; };
async function seal(i, secret, password, payload, size = 1000) { // what the app does
  const m = new Uint8Array(password ? 96 : 32); m.set(secret); if (password) { const p = await crypto.subtle.importKey("raw", enc.encode(password), "PBKDF2", false, ["deriveBits"]); m.set(new Uint8Array(await crypto.subtle.deriveBits({ name: "PBKDF2", hash: "SHA-512", salt: enc.encode("foldlatch/1/link-password|" + i), iterations: 600000 }, p, 512)), 32); }
  const key = await crypto.subtle.deriveKey({ name: "HKDF", hash: "SHA-512", salt: enc.encode(i), info: enc.encode("foldlatch/1/link-content") }, await crypto.subtle.importKey("raw", m, "HKDF", false, ["deriveKey"]), { name: "AES-GCM", length: 256 }, false, ["encrypt"]);
  const n = Math.ceil(payload.length / size), out = []; for (let k = 0; k < n; k++) { const iv = new Uint8Array(12); new DataView(iv.buffer).setUint32(8, k); out.push(new Uint8Array(await crypto.subtle.encrypt({ name: "AES-GCM", iv, additionalData: enc.encode(`foldlatch/1/link|${i}|${k}|${n}`) }, key, payload.subarray(k * size, (k + 1) * size)))); } const w = await keys(secret, i, password ?? ""); out[0] = new Uint8Array([...w.commit, ...out[0]]); return out;
}
async function make(o = {}) {
  const i = id(), secret = crypto.getRandomValues(new Uint8Array(32)), k = await keys(secret, i, ""), file = crypto.getRandomValues(new Uint8Array(2500)), head = enc.encode(JSON.stringify({ from: "Ana", files: [{ name: "a.jpg", type: "image/jpeg", size: 2500 }] })), payload = new Uint8Array(4 + head.length + 2500);
  new DataView(payload.buffer).setUint32(0, head.length); payload.set(head, 4); payload.set(file, 4 + head.length); const parts = await seal(i, secret, o.password, payload);
  const c = await api(i, "", "POST", { access: k.access, emails: ["Ana@Example.com"], lifetime: 3600e3, once: false, parts: parts.length, ...o.set }); assert.equal(c.status, 201);
  for (const [n, p] of parts.entries()) assert.equal((await api(i, `/parts/${n}`, "PUT", p, c.owner)).status, 200); return { i, secret, k, file, owner: c.owner, parts: parts.length };
}
const code = async s => { const r = await api(s.i, "/code", "POST", { access: s.k.access, email: " ana@example.COM " }); assert.equal(r.status, 200); return x.mails.at(-1).code; };
const open = (s, c, email = "ana@example.com") => api(s.i, "/open", "POST", { access: s.k.access, email, code: c });

test("the right person with the link and the code sees the files", async () => {
  const s = await make(), o = await open(s, await code(s)); assert.equal(o.status, 200); const got = [];
  for (let n = 0; n < o.parts; n++) got.push(new Uint8Array(await part(s.k.content, s.i, n, o.parts, (await api(s.i, `/parts/${n}`, "GET", null, o.session)).bytes, s.k.commit)));
  const m = unpack(new Uint8Array(Buffer.concat(got))); assert.deepEqual(m.files[0].bytes, s.file); assert.equal((await api(s.i, "", "GET", null, s.owner)).opened.length, 1);
});
test("the server never holds the key, the address, the code or anything readable", async () => {
  const s = await make(), c = await code(s), all = [...x.records.values()].map(b => Buffer.from(b).toString("latin1")).join() + [...x.files.values()].map(b => Buffer.from(b).toString("latin1")).join();
  for (const bad of [Buffer.from(s.secret).toString("base64url"), s.k.access, "ana@example.com", c, "a.jpg", s.owner, "expires", "opened", Buffer.from(s.file).toString("latin1").slice(0, 40)]) assert.ok(!all.toLowerCase().includes(bad.toLowerCase()));
});
test("the address alone, without the link's key, does nothing", async () => {
  const s = await make(), n = x.mails.length; assert.equal((await api(s.i, "/code", "POST", { access: "A".repeat(43), email: "ana@example.com" })).status, 404); assert.equal(x.mails.length, n);
  for (const p of ["/parts/0", ""]) assert.equal((await api(s.i, p, "GET", null, "x")).status, 403);
});
test("a stranger's address gets the same answer and no email", async () => {
  const s = await make(), n = x.mails.length, r = await api(s.i, "/code", "POST", { access: s.k.access, email: "eve@example.com" }); assert.equal(r.status, 200); assert.equal(r.sent, true); assert.equal(x.mails.length, n);
  assert.equal((await open(s, "00000000", "eve@example.com")).status, 403); const c = await code(s); assert.equal((await open(s, c, "eve@example.com")).status, 403);
});
test("five guesses end a code, even sent all at once, and codes expire and work once", async () => {
  let s = await make(), c = await code(s); const wrong = c === "11111111" ? "22222222" : "11111111"; await Promise.all(Array.from({ length: 5 }, () => open(s, wrong))); assert.equal((await open(s, c)).status, 403);
  c = await code(s); assert.equal((await open(s, c)).status, 200); assert.equal((await open(s, c)).status, 403); c = await code(s); clock += LIMITS.codeLife; assert.equal((await open(s, c)).status, 403);
});
test("codes are limited per hour and in total", async () => { const s = await make({ set: { lifetime: 30 * 86400e3 } }); let sent = 0; for (let h = 0; h < 8; h++) { for (let n = 0; n < 7; n++) if ((await api(s.i, "/code", "POST", { access: s.k.access, email: "ana@example.com" })).status === 200) sent++; clock += 3601e3; } assert.equal(sent, LIMITS.codesEver); });
test("open once means once, then the files are erased", async () => {
  const s = await make({ set: { once: true, lifetime: 86400e3 } }), o = await open(s, await code(s)); assert.equal((await api(s.i, "/parts/0", "GET", null, o.session)).status, 200); assert.equal((await api(s.i, "/code", "POST", { access: s.k.access, email: "ana@example.com" })).status, 404);
  clock += LIMITS.session; assert.equal((await api(s.i, "/parts/0", "GET", null, o.session)).status, 404); assert.ok(![...x.files.keys()].some(k => k.startsWith(s.i)));
});
test("stopping or expiring a link erases it", async () => {
  let s = await make(); const o = await open(s, await code(s)); assert.equal((await api(s.i, "", "DELETE", null, "wrong")).status, 403); assert.equal((await api(s.i, "", "DELETE", null, s.owner)).status, 200); assert.equal((await api(s.i, "/parts/0", "GET", null, o.session)).status, 404); assert.ok(![...x.files.keys()].some(k => k.startsWith(s.i)));
  s = await make(); clock += 3600e3; assert.equal((await api(s.i, "", "GET", null, s.owner)).status, 404); assert.ok(!x.records.has(s.i));
});
test("sessions end and belong to one share", async () => { const a = await make(), b = await make(), o = await open(a, await code(a)); assert.equal((await api(b.i, "/parts/0", "GET", null, o.session)).status, 403); clock += LIMITS.session; assert.equal((await api(a.i, "/parts/0", "GET", null, o.session)).status, 403); });
test("a spoken password is needed even with everything else", async () => {
  const s = await make({ password: "blue kettle" }), o = await open(s, await code(s)), b = (await api(s.i, "/parts/0", "GET", null, o.session)).bytes; for (const [w, ok] of [["", false], ["red kettle", false], ["blue kettle", true]]) { const k = await keys(s.secret, s.i, w), p = part(k.content, s.i, 0, o.parts, b, k.commit); ok ? await p : await assert.rejects(p); }
});
test("changed, moved or dropped parts don't open", async () => { const s = await make(), get = n => x.files.get(`${s.i}/${n}`), b = new Uint8Array(get(0)); b[45] ^= 1; const k = s.k, bad = p => assert.rejects(p); await part(k.content, s.i, 0, s.parts, get(0), k.commit); await bad(part(k.content, s.i, 0, s.parts, b, k.commit)); await bad(part(k.content, s.i, 1, s.parts, get(0).subarray(32), k.commit)); await bad(part(k.content, s.i, 0, s.parts - 1, get(0), k.commit)); await bad(part(k.content, s.i, 0, s.parts, get(0), new Uint8Array(32))); });
test("bad requests are refused", async () => {
  const s = await make(); assert.equal((await api(s.i, "", "POST", { access: s.k.access, emails: ["a@b.co"], lifetime: 3600e3, parts: 1 })).status, 409); assert.equal((await api(s.i, "/parts/0", "PUT", new Uint8Array(9), s.owner)).status, 409);
  for (const bad of [{}, { access: s.k.access, emails: [], lifetime: 3600e3, parts: 1 }, { access: s.k.access, emails: ["a@b.co"], lifetime: 1e15, parts: 1 }, { access: s.k.access, emails: ["a@b.co"], lifetime: 3600e3, parts: 999 }, { access: s.k.access, emails: ["a@b.co\nBcc: x@y.z"], lifetime: 3600e3, parts: 1 }]) assert.equal((await api(id(), "", "POST", bad)).status, 400);
  const i = id(), c = await api(i, "", "POST", { access: s.k.access, emails: ["a@b.co"], lifetime: 3600e3, parts: 1 }); assert.equal((await api(i, "/parts/0", "PUT", new Uint8Array(LIMITS.partBytes + 1), c.owner)).status, 413); assert.equal((await api(i, "/code", "POST", { access: s.k.access, email: "a@b.co" })).status, 404);
  assert.ok(!isEmail("a@b")); assert.ok(!isEmail("a b@c.de")); assert.ok(isEmail("a+b@c.co.uk"));
});
test("pages carry strict headers and can't be framed", async () => { const r = await fetch(`http://127.0.0.1:${x.port}/s/${id()}`), c = r.headers.get("content-security-policy"); assert.match(c, /default-src 'none'/); assert.match(c, /frame-ancestors 'none'/); assert.equal(r.headers.get("referrer-policy"), "no-referrer"); const h = await r.text(); assert.ok(!/<script>|onclick|https?:\/\//.test(h)); assert.equal((await fetch(`http://127.0.0.1:${x.port}/..%2fsrc%2fshare.js`)).status, 404); });

test("the invitation page is as strict", async () => { const r = await fetch(`http://127.0.0.1:${x.port}/i`), h = await r.text(); assert.equal(r.status, 200); assert.match(r.headers.get("content-security-policy"), /default-src 'none'/); assert.match(h, /invited to a private chat/); assert.ok(!/<script>|onclick|https?:\/\//.test(h)); });

test("someone with only the link can't use up the right person's codes or tries", async () => {
  const s = await make(); for (let n = 0; n < 60; n++) await api(s.i, "/code", "POST", { access: s.k.access, email: `x${n}@evil.org` });
  const c = await code(s); for (let n = 0; n < 20; n++) assert.equal((await open(s, "00000000", "x@evil.org")).status, 403); assert.equal((await open(s, c)).status, 200);
});
test("a stranger's upload is refused before its bytes are taken, and can't hold up the owner", async () => {
  const s = await make(); let stop; const slow = new ReadableStream({ start(c) { c.enqueue(new Uint8Array(10)); stop = () => c.close(); } });
  const waiting = fetch(`http://127.0.0.1:${x.port}/api/shares/${s.i}/parts/0`, { method: "PUT", body: slow, duplex: "half", headers: { authorization: "Bearer wrong" } });
  assert.equal((await api(s.i, "", "GET", null, s.owner)).status, 200); stop(); assert.equal((await waiting).status, 403);
});
test("a dropped download can be asked for again in the same visit", async () => { const s = await make({ set: { once: true } }), o = await open(s, await code(s)); for (let n = 0; n < 3; n++) assert.equal((await api(s.i, "/parts/0", "GET", null, o.session)).status, 200); });
test("daily limits count, stop and start again", async () => {
  let r, t = 0; const m = new Meter({ get: async () => r, put: async v => void (r = v) }, () => t); for (let n = 0; n < 3; n++) assert.ok(await m.take(3)); assert.ok(!await m.take(3)); t = DAY; assert.ok(await m.take(3));
  assert.equal(network("203.0.113.9"), "203.0.113.9"); assert.equal(network("2001:db8:0:1::5"), network("2001:db8::1:ffff:0:0:9")); assert.notEqual(network("2001:db8:0:1::5"), network("2001:db8:0:2::5")); assert.equal(network("::ffff:203.0.113.9"), "203.0.113.9");
});

test("a code email that couldn't be sent shows up for the owner only", async () => {
  const s = await make(), st = async () => api(s.i, "", "GET", null, s.owner);
  assert.equal((await st()).undelivered, 0);
  x.mails.fail = true;
  try { const r = await api(s.i, "/code", "POST", { access: s.k.access, email: "ana@example.com" }); assert.equal(r.status, 200); assert.equal(r.sent, true, "the public page says the same either way"); }
  finally { x.mails.fail = false; }
  for (let k = 0; k < 50 && (await st()).undelivered === 0; k++) await new Promise(r => setTimeout(r, 10));
  assert.equal((await st()).undelivered, 1);
});

test("the owner sees counts of codes asked, strangers and full loads, and nothing else", async () => {
  const s = await make(), st = () => api(s.i, "", "GET", null, s.owner);
  let v = await st(); assert.deepEqual([v.asked, v.strangers, v.loaded], [0, 0, 0]);
  await api(s.i, "/code", "POST", { access: s.k.access, email: "mallory@example.com" });
  const c = await code(s), o = await api(s.i, "/open", "POST", { access: s.k.access, email: "ana@example.com", code: c });
  for (let n = 0; n < o.parts; n++) await fetch(`http://127.0.0.1:${x.port}/api/shares/${s.i}/parts/${n}`, { headers: { authorization: `Bearer ${o.session}` } });
  v = await st(); assert.deepEqual([v.asked, v.strangers, v.loaded, v.opened.length], [1, 1, 1, 1]);
  assert.equal(JSON.stringify(v).includes("mallory"), false); assert.equal(JSON.stringify(v).includes("ana@"), false);
});

const ask = async (s, email) => { const n = x.mails.length; assert.equal((await api(s.i, "/code", "POST", { access: s.k.access, email })).status, 200); return x.mails.length > n ? x.mails.at(-1).code : null; };
const two = ["ana@example.com", "ben@example.com"], tokenOf = () => Buffer.from(crypto.getRandomValues(new Uint8Array(32))).toString("base64url");
test("two people can use one link at the same time without ending each other's code or visit", async () => {
  const s = await make({ set: { emails: two } }), a = await ask(s, two[0]), b = await ask(s, two[1]);
  assert.equal((await open(s, a, two[1])).status, 403, "a code belongs to one person"); const A = await open(s, a, two[0]); assert.equal(A.status, 200);
  assert.equal((await api(s.i, "/parts/0", "GET", null, A.session)).status, 200); const B = await open(s, b, two[1]); assert.equal(B.status, 200);
  for (const o of [A, B]) for (let n = 0; n < o.parts; n++) assert.equal((await api(s.i, `/parts/${n}`, "GET", null, o.session)).status, 200);
});
test("opens only once means once for each person, and everything goes after the last", async () => {
  const s = await make({ set: { emails: two, once: true } }), A = await open(s, await ask(s, two[0]), two[0]); assert.equal(A.status, 200);
  const sent = x.mails.length; assert.equal(await ask(s, two[0]), null, "no second code"); assert.equal(x.mails.length, sent); assert.equal((await open(s, "12345678", two[0])).status, 403);
  assert.equal((await api(s.i, "", "GET", null, s.owner)).used, false); clock += LIMITS.session + 1; assert.equal((await api(s.i, "/parts/0", "GET", null, A.session)).status, 403);
  const B = await open(s, await ask(s, two[1]), two[1]); assert.equal(B.status, 200, "the second person still has theirs"); assert.equal((await api(s.i, "", "GET", null, s.owner)).used, true);
  assert.equal((await api(s.i, "/code", "POST", { access: s.k.access, email: two[1] })).status, 404); clock += LIMITS.session + 1; assert.equal((await api(s.i, "/parts/0", "GET", null, B.session)).status, 404); assert.ok(![...x.files.keys()].some(k => k.startsWith(s.i)), "erased");
});
test("a lost answer doesn't use up a link that opens once, and nobody else can use that", async () => {
  const s = await make({ set: { once: true } }), c = await code(s), session = tokenOf(), go = (session, email = "ana@example.com") => api(s.i, "/open", "POST", { access: s.k.access, email, code: c, session });
  assert.equal((await go("short")).status, 400); const first = await go(session); assert.equal(first.status, 200); assert.equal(first.session, session);
  const again = await go(session); assert.equal(again.status, 200); assert.equal((await api(s.i, "", "GET", null, s.owner)).opened.length, 1, "counted once");
  assert.equal((await go(tokenOf())).status, 404); assert.equal((await go(session, "eve@example.com")).status, 404); clock += LIMITS.session + 1; assert.equal((await go(session)).status, 404);
});
test("a link made before this version still opens", async () => {
  const s = await make(), r = x.share(s.i), old = await r.store.get(); for (const k of ["codes", "sessions", "done"]) delete old[k]; old.code = null; old.session = null; await r.store.put(old);
  const o = await open(s, await code(s)); assert.equal(o.status, 200); assert.equal((await api(s.i, "/parts/0", "GET", null, o.session)).status, 200);
});
