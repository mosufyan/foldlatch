import test from "node:test"; import assert from "node:assert/strict"; import { serve } from "../dev/local.js"; import { CHAT } from "../src/chat.js";
let clock = 1.8e12; const x = await serve(0, { now: () => clock, print: false }); test.after(() => { x.server.closeAllConnections(); x.server.close(); });
const b64 = n => Buffer.from(crypto.getRandomValues(new Uint8Array(n))).toString("base64url"), id = () => b64(16), key = () => b64(32), DAY = 86400e3, some = n => crypto.getRandomValues(new Uint8Array(n));
const api = async (path, method, token, body) => { const r = await fetch(`http://127.0.0.1:${x.port}/api/chat/${path}`, { method, headers: token ? { authorization: `Bearer ${token}` } : {}, body: body instanceof Uint8Array ? body : body && JSON.stringify(body) }), bytes = new Uint8Array(await r.arrayBuffer()); let j; try { j = JSON.parse(new TextDecoder().decode(bytes)); } catch {} return { status: r.status, bytes, ...j }; };
const split = b => { const o = []; for (let i = 0; i < b.length;) { const v = new DataView(b.buffer, b.byteOffset + i), n = v.getUint32(4); o.push({ n: v.getUint32(0), body: b.subarray(i + 8, i + 8 + n) }); i += 8 + n; } return o; };
const box = async () => { const b = { id: id(), read: key(), write: key() }; assert.equal((await api(`box/${b.id}`, "POST", null, { read: b.read, write: b.write })).status, 201); return b; };

const openIt = async m => { const session = key(); assert.equal((await api(`media/${m.id}/open`, "POST", m.reader, { session })).status, 200); return session; };
test("messages arrive in order, once, and only for the right person", async () => {
  const b = await box(), sent = [some(100), some(5000), some(3)]; for (const m of sent) assert.equal((await api(`box/${b.id}/messages`, "POST", b.write, m)).status, 201);
  const got = split((await api(`box/${b.id}/messages`, "GET", b.read)).bytes); assert.deepEqual(got.map(g => [...g.body]), sent.map(m => [...m])); assert.deepEqual(got.map(g => g.n), [1, 2, 3]);
  for (const [m, p, t] of [["GET", "/messages", b.write], ["POST", "/messages", b.read], ["GET", "/messages", key()], ["DELETE", "/messages/3", b.write], ["DELETE", "", key()]]) assert.equal((await api(`box/${b.id}${p}`, m, t, m === "POST" ? some(5) : undefined)).status, 403, m + p);
  assert.equal((await api(`box/${b.id}/messages/2`, "DELETE", b.read)).left, 1); assert.equal(split((await api(`box/${b.id}/messages`, "GET", b.read)).bytes).length, 1); assert.equal((await api(`box/${b.id}`, "POST", null, { read: key(), write: key() })).status, 409, "nobody can take over a mailbox");
});
test("waiting for a message ends the moment one arrives", async () => { const b = await box(), t = Date.now(), w = api(`box/${b.id}/messages?wait=1`, "GET", b.read); await new Promise(r => setTimeout(r, 150)); await api(`box/${b.id}/messages`, "POST", b.write, some(9)); assert.equal(split((await w).bytes).length, 1); assert.ok(Date.now() - t < 3000); });
test("a full mailbox stops, and old messages go by themselves", async () => {
  const b = await box(); assert.equal((await api(`box/${b.id}/messages`, "POST", b.write, new Uint8Array(CHAT.message + 1))).status, 413); assert.equal((await api(`box/${b.id}/messages`, "POST", b.write, new Uint8Array(0))).status, 413);
  const big = new Uint8Array(CHAT.message); let n = 0; while ((await api(`box/${b.id}/messages`, "POST", b.write, big)).status === 201) n++; assert.equal(n, 40); clock += CHAT.keep + 1; assert.equal((await api(`box/${b.id}/messages`, "POST", b.write, some(5))).status, 201); assert.equal(split((await api(`box/${b.id}/messages`, "GET", b.read)).bytes).length, 1);
  clock += CHAT.idle + 1; assert.equal((await api(`box/${b.id}/messages`, "GET", b.read)).status, 404);
});
test("either person can end it", async () => { for (const who of ["read", "write"]) { const b = await box(); await api(`box/${b.id}/messages`, "POST", b.write, some(5)); assert.equal((await api(`box/${b.id}`, "DELETE", b[who])).status, 200); assert.equal((await api(`box/${b.id}/messages`, "GET", b.read)).status, 404); assert.equal(x.chats.get(`box/${b.id}`).d.size, 0); } });
test("an invitation opens once", async () => {
  const make = async (o = {}) => { const i = { id: id(), take: key(), cancel: key() }; const r = await api(`invite/${i.id}`, "POST", null, { take: i.take, cancel: i.cancel, minutes: 60, box: Buffer.from("sealed").toString("base64"), ...o }); return { ...i, status: r.status }; };
  const i = await make(); assert.equal((await api(`invite/${i.id}/take`, "POST", key())).status, 403); assert.equal(Buffer.from((await api(`invite/${i.id}/take`, "POST", i.take)).bytes).toString(), "sealed"); assert.equal((await api(`invite/${i.id}/take`, "POST", i.take)).status, 404);
  const c = await make(); assert.equal((await api(`invite/${c.id}`, "DELETE", c.take)).status, 403); assert.equal((await api(`invite/${c.id}`, "DELETE", c.cancel)).status, 200); assert.equal((await api(`invite/${c.id}/take`, "POST", c.take)).status, 404); const l = await make(); clock += 61 * 60e3; assert.equal((await api(`invite/${l.id}/take`, "POST", l.take)).status, 404); for (const o of [{ minutes: 9e9 }, { take: "short" }, { box: "%%" }, { minutes: "x" }]) assert.equal((await make(o)).status, 400);
});
const media = async (o = {}) => { const m = { id: id(), owner: key(), reader: key(), files: [some(4000), some(70)] }; const r = await api(`media/${m.id}`, "POST", null, { owner: m.owner, reader: m.reader, parts: 2, opens: null, days: 7, ...o }); assert.equal(r.status, 201); return m; }, fill = async m => { for (const [n, f] of m.files.entries()) assert.equal((await api(`media/${m.id}/parts/${n}`, "PUT", m.owner, f)).status, 200); return m; };
const left = m => [...x.files.keys()].filter(k => k.includes(m.id)).length;
test("a view-once photo opens once and is then gone from the server", async () => {
  const m = await media({ opens: 1 }); assert.equal((await api(`media/${m.id}/open`, "POST", m.reader, { session: key() })).status, 425); await fill(m); assert.equal((await api(`media/${m.id}/open`, "POST", m.owner, { session: key() })).status, 403);
  const tries = [key(), key()], both = await Promise.all(tries.map(session => api(`media/${m.id}/open`, "POST", m.reader, { session }))); assert.equal(both.filter(r => r.status === 200).length, 1, "two at once can't both open it"); const s = tries[both.findIndex(r => r.status === 200)]; assert.equal((await api(`media/${m.id}/open`, "POST", m.reader, { session: s })).status, 200, "the same opening again, after a lost reply"); assert.equal((await api(`media/${m.id}/open`, "POST", m.owner, { session: s })).status, 403); assert.equal((await api(`media/${m.id}/open`, "POST", m.reader, {})).status, 400);
  for (const [n, f] of m.files.entries()) assert.deepEqual([...(await api(`media/${m.id}/parts/${n}`, "GET", s)).bytes], [...f]); assert.equal((await api(`media/${m.id}/parts/0`, "GET", m.reader)).status, 403); assert.equal((await api(`media/${m.id}/close`, "POST", s)).status, 200); assert.equal(left(m), 0); assert.equal((await api(`media/${m.id}/open`, "POST", m.reader, { session: key() })).status, 404);
});
test("a view that is never closed still ends", async () => { const m = await fill(await media({ opens: 1 })), s = await openIt(m); clock += CHAT.session + 1; assert.equal((await api(`media/${m.id}/parts/0`, "GET", s)).status, 404); assert.equal(left(m), 0); });
test("the sender can take it back at any moment, even while it's open", async () => {
  const m = await fill(await media()), s = await openIt(m); assert.equal((await api(`media/${m.id}/parts/0`, "GET", s)).status, 200); assert.equal((await api(`media/${m.id}`, "DELETE", m.reader)).status, 403); assert.equal((await api(`media/${m.id}`, "GET", m.owner)).opened, 1);
  assert.equal((await api(`media/${m.id}`, "DELETE", m.owner)).status, 200); assert.equal((await api(`media/${m.id}/parts/1`, "GET", s)).status, 404); assert.equal(left(m), 0); assert.equal((await api(`media/${m.id}`, "DELETE", m.owner)).status, 200, "taking back twice is fine");
});
test("a date limit holds, and odd requests are refused", async () => {
  const m = await fill(await media({ days: 1 })); clock += DAY + 1; assert.equal((await api(`media/${m.id}/open`, "POST", m.reader, { session: key() })).status, 404); assert.equal(left(m), 0);
  for (const o of [{ parts: 0 }, { parts: 99 }, { opens: 0 }, { opens: "1" }, { days: 400 }, { days: -1 }, { owner: "x" }, { opens: undefined }]) assert.equal((await api(`media/${id()}`, "POST", null, { owner: key(), reader: key(), parts: 1, opens: 1, days: 1, ...o })).status, 400, JSON.stringify(o));
  const k = await media(); assert.equal((await api(`media/${k.id}/parts/7`, "PUT", k.owner, some(5))).status, 409); await api(`media/${k.id}/parts/0`, "PUT", k.owner, some(5)); assert.equal((await api(`media/${k.id}/parts/0`, "PUT", k.owner, some(5))).status, 409, "a sent piece can't be swapped"); assert.equal((await api("other/" + id(), "GET")).status, 404); assert.equal((await api("box/../../x", "GET")).status, 404);
});
test("the server's memory holds no key it was given", async () => { const b = await box(), m = await media(), all = JSON.stringify([...x.chats.values()].map(c => [...c.d.values()])); for (const s of [b.read, b.write, m.owner, m.reader]) assert.ok(!all.includes(s)); });
test("an address can only be written one way, and waiting leaves nothing behind", async () => {
  for (const p of ["media/" + id() + "/", "box/" + id() + "/", "box/" + id() + "//messages", "box/" + id() + "/messages/1/2"]) assert.equal((await api(p, "POST", null, { owner: key(), reader: key(), read: key(), write: key(), parts: 1, opens: 1, days: 1 })).status, 404, p);
  const { Mailbox } = await import("../src/chat.js"), m = new Mailbox({ store: {} }); await Promise.all(Array.from({ length: 500 }, () => m.ring(1))); assert.equal(m.waiting.size, 0);
  const a = [m.ring(5000), m.ring(5000)]; m.wakeAll(); await Promise.all(a); assert.equal(m.waiting.size, 0);
  const { Meter } = await import("../src/meter.js"); let r; const w = new Meter({ get: async () => r, put: async v => void (r = v) }, () => 0); assert.ok(await w.take(10, 9)); assert.ok(!await w.take(10, 2)); assert.ok(await w.take(10, 1));
});
test("emergency access opens only after the waiting time, and the owner can refuse", async () => {
  const t = { id: id(), owner: key(), contact: key() }, box = Buffer.from("sealed key").toString("base64");
  // The owner's email is sealed with the trusted person's token, so it is read only when they ask.
  const k = await crypto.subtle.importKey("raw", await crypto.subtle.digest("SHA-256", new TextEncoder().encode("foldlatch/1/trust-mail|" + t.contact)), "AES-GCM", false, ["encrypt"]), iv = crypto.getRandomValues(new Uint8Array(12));
  const mail = Buffer.concat([iv, Buffer.from(await crypto.subtle.encrypt({ name: "AES-GCM", iv }, k, new TextEncoder().encode("owner@example.org")))]).toString("base64");
  assert.equal((await api(`trust/${t.id}`, "POST", null, { owner: t.owner, contact: t.contact, days: 3, box })).status, 400, "only the offered waits");
  assert.equal((await api(`trust/${t.id}`, "POST", null, { owner: t.owner, contact: t.contact, days: 7, box, mail })).status, 201);
  assert.equal((await api(`trust/${t.id}`, "POST", null, { owner: key(), contact: key(), days: 7, box })).status, 409);
  assert.equal((await api(`trust/${t.id}/open`, "POST", t.contact)).status, 425, "not before asking");
  assert.equal((await api(`trust/${t.id}`, "GET", t.contact)).status, 403); assert.equal((await api(`trust/${t.id}/ask`, "POST", t.owner)).status, 403);
  const before = x.mails.length, asked = await api(`trust/${t.id}/ask`, "POST", t.contact); assert.equal(asked.status, 200); assert.equal(asked.opens, clock + 7 * DAY);
  assert.deepEqual(x.mails.slice(before), [{ to: "owner@example.org", days: 7 }]);
  assert.equal((await api(`trust/${t.id}`, "GET", t.owner)).asked, clock);
  clock += 6 * DAY; assert.equal((await api(`trust/${t.id}/open`, "POST", t.contact)).status, 425, "still waiting");
  assert.equal((await api(`trust/${t.id}/refuse`, "POST", t.owner)).asked, null); clock += 2 * DAY; assert.equal((await api(`trust/${t.id}/open`, "POST", t.contact)).status, 425, "refused");
  await api(`trust/${t.id}/ask`, "POST", t.contact); clock += 7 * DAY;
  assert.equal((await api(`trust/${t.id}/open`, "POST", key())).status, 403);
  assert.equal(Buffer.from((await api(`trust/${t.id}/open`, "POST", t.contact)).bytes).toString(), "sealed key");
  assert.equal((await api(`trust/${t.id}`, "DELETE", t.contact)).status, 403); assert.equal((await api(`trust/${t.id}`, "DELETE", t.owner)).status, 200); assert.equal((await api(`trust/${t.id}/open`, "POST", t.contact)).status, 404);
});
