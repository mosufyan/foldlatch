// Carries sealed chat messages and sealed media between two phones. It never sees names, keys, words or pictures,
// and can't tell which two mailboxes belong to one conversation. Everything here deletes itself.
import { Refused } from "./share.js";
const DAY = 86400e3, MIN = 60e3, enc = new TextEncoder();
export const CHAT = { message: 300e3, waiting: 400, bytes: 12e6, keep: 30 * DAY, idle: 180 * DAY, invite: DAY, part: 8 << 20, parts: 16, mediaDays: 30, session: 5 * MIN, hold: 20e3 };
const TOKEN = /^[\w-]{43}$/, hash = async s => btoa(String.fromCharCode(...new Uint8Array(await crypto.subtle.digest("SHA-256", enc.encode("foldlatch/1/chat|" + s)))));
const eq = (a, b) => { if (!a || !b || a.length !== b.length) return false; let d = 0; for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i); return d === 0; };
const good = (...t) => { for (const x of t) if (typeof x !== "string" || !TOKEN.test(x)) throw new Refused(400, "request"); };
const size = n => n > 0;

/** One direction of one conversation. The reader made it and gave the writing key to the other person. */
export class Mailbox {
  /** store: get/put/delete by name, plus wake(time) and clear(). Run one request at a time, except wait(). */
  constructor({ store, now = Date.now }) { this.store = store; this.now = now; this.waiting = new Set(); }
  async head() { const h = await this.store.get("h"); if (!h || h.until <= this.now()) { if (h) await this.store.clear(); throw new Refused(404, "gone"); } return h; }
  async allow(token, which) { const h = await this.head(); if (!eq(await hash(token ?? ""), h[which])) throw new Refused(403, "no"); return h; }
  async save(h) { h.until = this.now() + CHAT.idle; await this.store.put("h", h); await this.store.wake(h.list.length ? Math.min(h.until, h.list[0].at + CHAT.keep) : h.until); }
  async create({ read, write }) { good(read, write); if (read === write) throw new Refused(400, "request"); if (await this.store.get("h")) throw new Refused(409, "taken"); await this.save({ read: await hash(read), write: await hash(write), next: 1, list: [] }); return { made: true }; }
  async post(token, body) {
    const h = await this.allow(token, "write"); await this.old(h); if (!size(body.byteLength) || body.byteLength > CHAT.message) throw new Refused(413, "size");
    if (h.list.length >= CHAT.waiting || h.list.reduce((a, m) => a + m.size, 0) + body.byteLength > CHAT.bytes) throw new Refused(429, "full");
    const n = h.next++; await this.store.put(`m${n}`, body); h.list.push({ n, at: this.now(), size: body.byteLength }); await this.save(h); this.wakeAll(); return { n };
  }
  /** Up to 20 messages. Sent as: number (4 bytes), length (4 bytes), message, again and again. */
  async read(token, after = 0) {
    const h = await this.allow(token, "read"); if (await this.old(h)) await this.save(h); const out = []; let total = 0;
    for (const m of h.list) { if (m.n <= after) continue; if (out.length >= 40 || total > 2e6) break; const b = await this.store.get(`m${m.n}`); if (!b) continue; const d = new Uint8Array(8); new DataView(d.buffer).setUint32(0, m.n); new DataView(d.buffer).setUint32(4, b.byteLength); out.push(d, new Uint8Array(b)); total += b.byteLength; }
    const all = new Uint8Array(out.reduce((a, b) => a + b.byteLength, 0)); let at = 0; for (const b of out) { all.set(b, at); at += b.byteLength; } return all;
  }
  /** Resolves when something arrives, or after a while. Runs outside the queue. */
  ring(ms = CHAT.hold) { return new Promise(ok => { const done = () => { clearTimeout(t); this.waiting.delete(done); ok(); }, t = setTimeout(done, ms); this.waiting.add(done); }); }
  wakeAll() { for (const done of [...this.waiting]) done(); }
  async done(token, upTo) { const h = await this.allow(token, "read"), gone = h.list.filter(m => m.n <= upTo); for (const m of gone) await this.store.delete(`m${m.n}`); h.list = h.list.filter(m => m.n > upTo); await this.save(h); return { left: h.list.length }; }
  async close(token) { const h = await this.head(), t = await hash(token ?? ""); if (!eq(t, h.read) && !eq(t, h.write)) throw new Refused(403, "no"); await this.store.clear(); this.wakeAll(); return { closed: true }; }
  async old(h) { const gone = h.list.filter(m => m.at + CHAT.keep <= this.now()); for (const m of gone) await this.store.delete(`m${m.n}`); h.list = h.list.filter(m => !gone.includes(m)); return gone.length > 0; }
  async tidy() { try { const h = await this.head(); if (await this.old(h)) await this.save(h); } catch (e) { if (!(e instanceof Refused)) throw e; } }
}

/** An invitation, sealed with a key that is only in the link or code. It can be opened once. */
export class Invite {
  constructor({ store, now = Date.now }) { this.store = store; this.now = now; }
  async create({ take, cancel, minutes }, box) { good(take, cancel); if (await this.store.get("h")) throw new Refused(409, "taken"); if (!(minutes >= 5 && minutes <= 1440)) throw new Refused(400, "request"); if (!size(box.byteLength) || box.byteLength > 40e3) throw new Refused(413, "size"); const until = this.now() + minutes * MIN; await this.store.put("h", { take: await hash(take), cancel: await hash(cancel), until }); await this.store.put("b", box); await this.store.wake(until); return { until }; }
  async take(token) { const h = await this.live(); if (!eq(await hash(token ?? ""), h.take)) throw new Refused(403, "no"); const b = await this.store.get("b"); await this.store.clear(); return b; }
  async cancel(token) { const h = await this.live(); if (!eq(await hash(token ?? ""), h.cancel)) throw new Refused(403, "no"); await this.store.clear(); return { closed: true }; }
  async live() { const h = await this.store.get("h"); if (!h || h.until <= this.now()) { if (h) await this.store.clear(); throw new Refused(404, "gone"); } return h; }
  async tidy() { await this.live().catch(e => { if (!(e instanceof Refused)) throw e; }); }
}

/** One sealed photo, video or voice message. The sender keeps the right to delete it, whatever the other phone does. */
export class Media {
  constructor({ id, store, blobs, now = Date.now }) { Object.assign(this, { id, store, blobs, now }); }
  async live() { const h = await this.store.get("h"); if (!h || h.until <= this.now() || (h.opens !== null && h.opened >= h.opens && !(h.session && h.session.until > this.now()))) { if (h) await this.wipe(h); throw new Refused(404, "gone"); } return h; }
  async wipe(h) { for (let i = 0; i < h.parts; i++) await this.blobs.delete(`c/${this.id}/${i}`); await this.store.clear(); }
  /** opens: how many times it may be opened, or null for no limit. */
  async create({ owner, reader, parts, opens, days }) {
    good(owner, reader); if (owner === reader || !Number.isInteger(parts) || parts < 1 || parts > CHAT.parts || !(opens === null || (Number.isInteger(opens) && opens >= 1 && opens <= 100)) || !(days > 0 && days <= CHAT.mediaDays)) throw new Refused(400, "request"); if (await this.store.get("h")) throw new Refused(409, "taken");
    const until = this.now() + days * DAY; await this.store.put("h", { owner: await hash(owner), reader: await hash(reader), parts, opens, opened: 0, until, got: [] }); await this.store.wake(until); return { until };
  }
  async own(token) { const h = await this.live(); if (!eq(await hash(token ?? ""), h.owner)) throw new Refused(403, "no"); return h; }
  async mayUpload(token, n) { const h = await this.own(token); if (n < 0 || n >= h.parts || h.got.includes(n)) throw new Refused(409, "part"); }
  async upload(token, n, body) { const h = await this.own(token); if (n < 0 || n >= h.parts || h.got.includes(n)) throw new Refused(409, "part"); if (!size(body.byteLength) || body.byteLength > CHAT.part + 4096) throw new Refused(413, "size"); await this.blobs.put(`c/${this.id}/${n}`, body); h.got.push(n); await this.store.put("h", h); return { got: h.got.length }; }
  /** Uses up one opening. The phone names the session, so asking twice counts once. The pieces can then be read for a few minutes, by this one reader. */
  async open(token, s) { good(s); const h = await this.live(); if (!eq(await hash(token ?? ""), h.reader)) throw new Refused(403, "no"); if (h.got.length < h.parts) throw new Refused(425, "early"); const again = await hash(s);
    if (h.session && h.session.until > this.now() && eq(again, h.session.h)) return { parts: h.parts, left: h.opens === null ? null : h.opens - h.opened }; // the same opening, after a lost reply
    if (h.opens !== null && h.opened >= h.opens) throw new Refused(410, "used"); h.opened++; h.session = { h: again, until: this.now() + CHAT.session }; await this.store.put("h", h); if (h.opens !== null && h.opened >= h.opens) await this.store.wake(Math.min(h.until, h.session.until)); return { parts: h.parts, left: h.opens === null ? null : h.opens - h.opened }; }
  async part(session, n) { const h = await this.live(); if (!h.session || h.session.until <= this.now() || !eq(await hash(session ?? ""), h.session.h)) throw new Refused(403, "no"); const b = n >= 0 && n < h.parts ? await this.blobs.get(`c/${this.id}/${n}`) : null; if (!b) throw new Refused(404, "gone"); return b; }
  /** The reader is done. If that was the last opening, the file goes now rather than in a few minutes. */
  async close(session) { const h = await this.live(); if (!h.session || !eq(await hash(session ?? ""), h.session.h)) throw new Refused(403, "no"); delete h.session; if (h.opens !== null && h.opened >= h.opens) await this.wipe(h); else await this.store.put("h", h); return { closed: true }; }
  async status(token) { const h = await this.own(token); return { opened: h.opened, until: h.until }; }
  async takeBack(token) { let h; try { h = await this.own(token); } catch (e) { if (e instanceof Refused && e.status === 404) return { gone: true }; throw e; } await this.wipe(h); return { gone: true }; }
  async tidy() { await this.live().catch(e => { if (!(e instanceof Refused)) throw e; }); }
}

/** Emergency access. The owner's recovery key, sealed for one trusted person, which the server can't open. That person can ask
 *  for it; it is released only after the owner's waiting time, and only if the owner doesn't refuse first. The owner's email,
 *  if given, is sealed with the trusted person's own token, so it can only be read at the moment they ask. */
export const TRUST = { box: 16384, mail: 1024, keep: 3 * 365 * DAY, days: [1, 2, 7, 14, 30] };
const mailKey = async token => crypto.subtle.importKey("raw", await crypto.subtle.digest("SHA-256", enc.encode("foldlatch/1/trust-mail|" + token)), "AES-GCM", false, ["decrypt"]);
export class Trust {
  constructor({ store, now = Date.now, mail = async () => false }) { this.store = store; this.now = now; this.mail = mail; }
  async live() { const h = await this.store.get("h"); if (!h || h.until <= this.now()) { if (h) await this.store.clear(); throw new Refused(404, "gone"); } return h; }
  async who(token, which) { const h = await this.live(); if (!eq(await hash(token ?? ""), h[which])) throw new Refused(403, "no"); return h; }
  async save(h) { await this.store.put("h", h); await this.store.wake(h.until); }
  view(h) { return { days: h.days, asked: h.asked, opens: h.asked === null ? null : h.asked + h.days * DAY, refused: h.refused }; }
  async create({ owner, contact, days, mail }, box) {
    good(owner, contact); if (owner === contact || !TRUST.days.includes(days)) throw new Refused(400, "request");
    if (!size(box.byteLength) || box.byteLength > TRUST.box || (mail !== undefined && (typeof mail !== "string" || mail.length > TRUST.mail))) throw new Refused(413, "size");
    if (await this.store.get("h")) throw new Refused(409, "taken");
    await this.store.put("b", box); await this.save({ owner: await hash(owner), contact: await hash(contact), days, mail: mail ?? null, asked: null, refused: null, until: this.now() + TRUST.keep });
    return this.view(await this.store.get("h"));
  }
  /** The owner checks in. Each check keeps it for another three years. */
  async status(token) { const h = await this.who(token, "owner"); h.until = this.now() + TRUST.keep; await this.save(h); return this.view(h); }
  async refuse(token) { const h = await this.who(token, "owner"); if (h.asked !== null) { h.asked = null; h.refused = this.now(); await this.save(h); } return this.view(h); }
  async cancel(token) { await this.who(token, "owner"); await this.store.clear(); return { closed: true }; }
  async seen(token) { return this.view(await this.who(token, "contact")); }
  /** Starts the waiting time. Asking again while waiting changes nothing. If the owner left an address, the time starts only once
   *  the email to them is on its way: whatever keeps it from being sent must never shorten their chance to refuse. */
  async ask(token) {
    const h = await this.who(token, "contact"); if (h.asked !== null) return this.view(h);
    let to = null; if (h.mail) try { const raw = Uint8Array.from(atob(h.mail), c => c.charCodeAt(0)); to = new TextDecoder().decode(await crypto.subtle.decrypt({ name: "AES-GCM", iv: raw.slice(0, 12) }, await mailKey(token), raw.slice(12))); } catch { /* a bad sealed address only means no email */ }
    if (to !== null && await this.mail(to, h.days).catch(() => false) === false) throw new Refused(503, "mail");
    h.asked = this.now(); await this.save(h); return this.view(h);
  }
  async open(token) {
    const h = await this.who(token, "contact");
    if (h.asked === null || this.now() < h.asked + h.days * DAY) throw new Refused(425, "early");
    return await this.store.get("b");
  }
  async tidy() { await this.live().catch(e => { if (!(e instanceof Refused)) throw e; }); }
}
