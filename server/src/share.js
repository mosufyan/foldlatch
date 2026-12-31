// One shared link. It holds sealed data it cannot read, and decides who may download it.
// The key is in the part of the link after "#", which browsers never send. Nothing here ever sees it.

export const LIMITS = {
  parts: 26, partBytes: 4 * 1024 * 1024 + 48, emails: 10, longest: 30 * 86400e3,
  codeLife: 10 * 60e3, codeTries: 5, codesPerHour: 5, codesEver: 30, strangers: 50, session: 15 * 60e3, uploadTime: 3600e3,
};
const enc = new TextEncoder();
export const b64u = b => btoa(String.fromCharCode(...new Uint8Array(b))).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
export const random = n => b64u(crypto.getRandomValues(new Uint8Array(n)));
export const sha = async s => b64u(await crypto.subtle.digest("SHA-256", enc.encode(s)));
export const cleanEmail = e => String(e ?? "").trim().toLowerCase();
export const isEmail = e => e.length <= 254 && /^[^\s@<>"',;:\\]+@[a-z0-9-]+(\.[a-z0-9-]+)+$/.test(e);

/** Same time whatever differs, so replies don't reveal how close a guess was. */
export function same(a, b) {
  if (typeof a !== "string" || typeof b !== "string" || a.length !== b.length) return false;
  let d = 0; for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return d === 0;
}
export async function mac(secret, text) {
  const k = await crypto.subtle.importKey("raw", enc.encode(secret), { name: "HMAC", hash: "SHA-512" }, false, ["sign"]);
  return b64u(await crypto.subtle.sign("HMAC", k, enc.encode(text)));
}
function newCode() { // 8 digits without bias
  const limit = 4_200_000_000, a = new Uint32Array(1);
  do crypto.getRandomValues(a); while (a[0] >= limit);
  return String(a[0] % 1e8).padStart(8, "0");
}
/** The record is encrypted by us before the database sees it, on top of what the host does. A copied database shows nothing. */
function sealed(store, secret, id) {
  const key = (async () => crypto.subtle.deriveKey({ name: "HKDF", hash: "SHA-512", salt: enc.encode(id), info: enc.encode("foldlatch/1/server-record") }, await crypto.subtle.importKey("raw", enc.encode(secret), "HKDF", false, ["deriveKey"]), { name: "AES-GCM", length: 256 }, false, ["encrypt", "decrypt"]))();
  const aad = enc.encode("record|" + id);
  return {
    get: async () => { const b = await store.get(); return b ? JSON.parse(new TextDecoder().decode(await crypto.subtle.decrypt({ name: "AES-GCM", iv: b.slice(0, 12), additionalData: aad }, await key, b.slice(12)))) : undefined; },
    put: async r => {
      const iv = crypto.getRandomValues(new Uint8Array(12)), c = new Uint8Array(await crypto.subtle.encrypt({ name: "AES-GCM", iv, additionalData: aad }, await key, enc.encode(JSON.stringify(r)))), out = new Uint8Array(12 + c.length);
      out.set(iv); out.set(c, 12); await store.put(out, r.ready ? r.expires : Math.min(r.expires, r.created + LIMITS.uploadTime)); // the second value is only when to wake and erase
    },
    clear: () => store.clear(),
  };
}
export class Refused extends Error { constructor(status, reason) { super(reason); this.status = status; } }

export class Share {
  /** store: get/put/clear of one record, run one request at a time. blobs: get/put/delete by name. mail(to, code). */
  constructor({ id, store, blobs, mail, secret, now = Date.now }) { Object.assign(this, { id, blobs, mail, secret, now }); this.store = sealed(store, secret, id); }

  async create({ access, emails, lifetime, once, parts }) {
    if (await this.store.get()) throw new Refused(409, "exists");
    if (!/^[\w-]{43}$/.test(access ?? "") || !Number.isInteger(parts) || parts < 1 || parts > LIMITS.parts) throw new Refused(400, "request");
    if (!Number.isFinite(lifetime) || lifetime < 60e3 || lifetime > LIMITS.longest) throw new Refused(400, "lifetime");
    const list = [...new Set((Array.isArray(emails) ? emails : []).map(cleanEmail))];
    if (!list.length || list.length > LIMITS.emails || !list.every(isEmail)) throw new Refused(400, "emails");
    const owner = random(32), t = this.now();
    await this.store.put({
      owner: await sha(owner), access: await sha(access), once: !!once, parts, have: [], ready: false, created: t, expires: t + lifetime,
      // Addresses are kept only as keyed hashes, enough to recognise one when the visitor types it.
      people: await Promise.all(list.map(e => mac(this.secret, `${this.id}|email|${e}`))),
      codes: {}, sent: {}, sessions: {}, done: [], opened: [], used: false,
    });
    return { owner, expires: t + lifetime };
  }
  async live() {
    const r = await this.store.get();
    if (!r) throw new Refused(404, "gone");
    if (this.now() >= r.expires || (!r.ready && this.now() >= r.created + LIMITS.uploadTime)) { await this.erase(); throw new Refused(404, "gone"); }
    return r;
  }
  async owned(token) { const r = await this.live(); if (!same(await sha(String(token)), r.owner)) throw new Refused(403, "owner"); return r; }

  /** Checked before the bytes are read, so a stranger can't make us take in data or keep a share busy. */
  async mayUpload(token, n) {
    const r = await this.owned(token);
    if (r.ready || !Number.isInteger(n) || n < 0 || n >= r.parts || r.have.includes(n)) throw new Refused(409, "part");
    return r;
  }
  async upload(token, n, bytes) {
    const r = await this.mayUpload(token, n);
    if (!bytes.byteLength || bytes.byteLength > LIMITS.partBytes) throw new Refused(413, "size");
    await this.blobs.put(`${this.id}/${n}`, bytes);
    r.have.push(n); r.ready = r.have.length === r.parts; await this.store.put(r);
    return { ready: r.ready };
  }
  /** Asks for the proof derived from the link's key, so knowing only the address of a share is useless. */
  async visited(access) {
    const r = await this.live();
    if (!r.ready || !same(await sha(String(access)), r.access)) throw new Refused(404, "gone");
    return r;
  }
  /** The answer is the same whether or not the address is on the list. */
  async sendCode(access, email) {
    const r = await this.visited(access), e = cleanEmail(email), t = this.now();
    if (r.used) throw new Refused(404, "gone");
    if (!isEmail(e)) throw new Refused(400, "email");
    const who = await mac(this.secret, `${this.id}|email|${e}`);
    const known = r.people.some(p => same(p, who)), code = newCode(), mine = r.sent[who] ?? { times: [], ever: 0 };
    // Counted for each address, so a stranger with the link can't use up the right person's codes.
    mine.times = mine.times.filter(x => x > t - 3600e3);
    if (mine.times.length >= LIMITS.codesPerHour || mine.ever >= LIMITS.codesEver) throw new Refused(429, "wait");
    mine.times.push(t); mine.ever++; r.sent[who] = mine;
    const others = Object.keys(r.sent).filter(k => !r.people.includes(k)); for (const k of others.slice(0, Math.max(0, others.length - LIMITS.strangers))) delete r.sent[k];
    // Counts only, for the owner: how often the right people asked, and how often someone tried an address that isn't on the list.
    if (known) r.asked = (r.asked ?? 0) + 1; else r.strangers = (r.strangers ?? 0) + 1;
    // Each person has their own code, so one asking never ends another's. Someone who has used up their one opening gets no new code,
    // and the answer doesn't say so, because it would show that the address is on the list.
    const again = known && !(r.done ?? []).includes(who); if (again) (r.codes ??= {})[who] = { hash: await mac(this.secret, `${this.id}|code|${who}|${code}`), until: t + LIMITS.codeLife, tries: 0 };
    await this.store.put(r);
    // Not awaited by the caller, so timing doesn't reveal which addresses are on the list.
    return { sent: true, later: again ? this.mail(e, code) : null };
  }
  /** The page names the session, 256 random bits only it knows, so asking again after a lost reply is the same opening and not a second one. */
  async open(access, email, code, named) {
    const r = await this.visited(access), t = this.now();
    if (named !== undefined && !/^[\w-]{43}$/.test(named)) throw new Refused(400, "request");
    const who = await mac(this.secret, `${this.id}|email|${cleanEmail(email)}`), was = r.sessions?.[who], c = r.codes?.[who];
    if (named && was && t < was.until && same(await sha(named), was.hash)) return { session: named, parts: r.parts, once: r.once };
    if (r.used) throw new Refused(404, "gone");
    const hash = await mac(this.secret, `${this.id}|code|${who}|${String(code ?? "").replace(/\D/g, "")}`);
    if (!c || t >= c.until || c.tries >= LIMITS.codeTries) throw new Refused(403, "code");
    // Counted before it is checked. A guess under another address finds no code there, so it doesn't use up a try.
    c.tries++; await this.store.put(r);
    if (!same(hash, c.hash)) throw new Refused(403, "code");
    const token = named ?? random(32), until = Math.min(t + LIMITS.session, r.expires);
    delete r.codes[who]; for (const [k, s] of Object.entries(r.sessions ??= {})) if (t >= s.until) delete r.sessions[k];
    r.sessions[who] = { hash: await sha(token), until };
    r.opened = [...r.opened, t].slice(-50);
    // "Opens only once" is once for each person. After the last of them, everything goes as soon as the open visits end.
    if (r.once) { r.done = [...(r.done ?? []), who]; if (r.people.every(p => r.done.includes(p))) { r.used = true; r.expires = Math.max(...Object.values(r.sessions).map(s => s.until)); } }
    await this.store.put(r);
    return { session: token, parts: r.parts, once: r.once };
  }
  async download(token, n) {
    const r = await this.live(), mine = await sha(String(token)), t = this.now();
    if (!Object.values(r.sessions ?? {}).some(s => t < s.until && same(mine, s.hash))) throw new Refused(403, "session");
    if (!Number.isInteger(n) || n < 0 || n >= r.parts) throw new Refused(404, "part");
    const b = await this.blobs.get(`${this.id}/${n}`); if (!b) throw new Refused(404, "gone");
    if (n === r.parts - 1) { r.loaded = (r.loaded ?? 0) + 1; await this.store.put(r); }
    return b;
  }
  async status(token) { const r = await this.owned(token); return { expires: r.expires, opened: r.opened, used: r.used, ready: r.ready, undelivered: r.undelivered ?? 0, asked: r.asked ?? 0, strangers: r.strangers ?? 0, loaded: r.loaded ?? 0 }; }
  /** A code email the mail service refused. Only the owner hears of it: the public page must not say which addresses are real. */
  async undelivered() { const r = await this.store.get(); if (!r) return; r.undelivered = (r.undelivered ?? 0) + 1; await this.store.put(r); }
  async stop(token) { await this.owned(token); await this.erase(); return { stopped: true }; }
  async erase() {
    const r = await this.store.get(); if (!r) return;
    for (let n = 0; n < r.parts; n++) await this.blobs.delete(`${this.id}/${n}`);
    await this.store.clear();
  }
}
