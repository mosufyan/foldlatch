// The owner's side. Every change needs the owner's passkey again, tied to that exact change, so a stolen session can't publish anything.
import { ALWAYS_FREE, Bad, check, NOTICE_DAYS, PERKS, sign, START } from "./plan.js"; import { made, same, url64, used } from "./passkey.js";
const MIN = 60e3, enc = new TextEncoder(), random = () => url64(crypto.getRandomValues(new Uint8Array(32)));
const hash = async s => url64(await crypto.subtle.digest("SHA-256", enc.encode(s)));
const words = (s, max) => String(s ?? "").replace(/[\p{C}]/gu, "").trim().slice(0, max);

export class Owner {
  /** store: get/put/delete by name, one request at a time. site: {origin, host}. setup: a one-time code. sales: optional, see sales.js. */
  constructor({ store, site, setup, planKey, now = Date.now, sales = null }) { Object.assign(this, { store, site, setup, planKey, now, sales }); }
  async keys() { return await this.store.get("keys") ?? []; }
  async plans() { return await this.store.get("plans") ?? [{ seq: 0, at: 0, by: "", note: "Before launch", plan: START }]; }
  async ask(kind, extra = {}, seed = random()) {
    let all = (await this.store.get("asks") ?? []).filter(a => a.until > this.now()); const open = all.filter(a => a.kind === "signin").slice(-200); // strangers can only ask to sign in, so they can't push out anything else
    all = [...all.filter(a => a.kind !== "signin").slice(-20), ...open]; all.push({ c: seed, kind, until: this.now() + 5 * MIN, ...extra });
    await this.store.put("asks", all); return seed;
  }
  /** Each challenge works once. */
  async answer(a, kind) {
    let c; try { c = JSON.parse(atob(a.client.replaceAll("-", "+").replaceAll("_", "/"))).challenge; } catch { throw new Bad(400, "That request wasn't complete."); }
    const all = await this.store.get("asks") ?? [], x = all.find(q => q.c === c && q.kind === kind); await this.store.put("asks", all.filter(q => q !== x));
    if (!x || x.until <= this.now()) throw new Bad(403, "That took too long. Try again."); return x;
  }
  async prove(a, kind) {
    const x = await this.answer(a, kind), all = await this.keys(), k = all.find(k => k.id === a.id); if (!k) throw new Bad(403, "That passkey didn't work.");
    k.count = await used(a, x.c, this.site, k); k.last = this.now(); await this.store.put("keys", all); return { ...x, by: k.name };
  }

  async codeWorks(code) { const h = await hash(String(code ?? "")); return (this.setup ?? "").length >= 20 && same(enc.encode(h), enc.encode(await hash(this.setup))) && !(await this.store.get("spent") ?? []).includes(h); }
  async setupStart(code) { if (!await this.codeWorks(code)) throw new Bad(403, "That setup code doesn't work."); return { challenge: await this.ask("setup"), host: this.site.host }; }
  async setupFinish(code, name, a) {
    if (!await this.codeWorks(code)) throw new Bad(403, "That setup code doesn't work.");
    const x = await this.answer(a, "setup"), k = await made(a, x.c, this.site); await this.store.put("spent", [...await this.store.get("spent") ?? [], await hash(code)]); return this.keep(k, name);
  }
  async keep(k, name) { const all = await this.keys(); if (all.length >= 10) throw new Bad(409, "Remove a passkey first."); if (all.some(o => o.id === k.id)) throw new Bad(409, "That passkey is already here."); all.push({ ...k, name: words(name, 40) || "Passkey", added: this.now(), last: this.now() }); await this.store.put("keys", all); return this.session(); }

  async session() { const t = random(), all = (await this.store.get("sessions") ?? []).filter(s => s.until > this.now()).slice(-9); all.push({ h: await hash(t), until: this.now() + 30 * MIN }); await this.store.put("sessions", all); return t; }
  async inside(token) { const h = await hash(token ?? ""); if (!token || !(await this.store.get("sessions") ?? []).some(s => s.h === h && s.until > this.now())) throw new Bad(401, "Sign in again."); }
  async signOut(token) { const h = await hash(token ?? ""); await this.store.put("sessions", (await this.store.get("sessions") ?? []).filter(s => s.h !== h)); }
  async signInStart() { return { challenge: await this.ask("signin"), host: this.site.host }; }
  async signInFinish(a) { await this.prove(a, "signin"); return this.session(); }

  async addKeyStart(token) { await this.inside(token); return { challenge: await this.ask("allow-key"), host: this.site.host }; }
  /** First the passkey they have, then the new one. */
  async addKeyAllow(token, a) { await this.inside(token); await this.prove(a, "allow-key"); return { challenge: await this.ask("new-key"), host: this.site.host }; }
  async addKeyFinish(token, name, a) { await this.inside(token); const x = await this.answer(a, "new-key"); await this.keep(await made(a, x.c, this.site), name); return this.state(token); }
  async dropStart(token, id) { await this.inside(token); if ((await this.keys()).length < 2) throw new Bad(409, "This is your only passkey. Add another first."); return { challenge: await this.ask("drop", { id }), host: this.site.host }; }
  async dropFinish(token, a) { await this.inside(token); const x = await this.prove(a, "drop"), all = await this.keys(); if (all.length < 2) throw new Bad(409, "This is your only passkey."); await this.store.put("keys", all.filter(k => k.id !== x.id)); await this.store.put("sessions", []); return { left: all.length - 1 }; }

  async publishStart(token, plan, note) {
    await this.inside(token); const all = await this.plans(), old = all.at(-1), clean = check(plan, old.plan, all.some(p => p.plan.live), this.now()), n = words(note, 200);
    // The challenge is made from the change itself, so what the passkey approves is what gets published.
    const seed = await hash(`${random()}|${old.seq}|${JSON.stringify(clean)}|${n}`); return { challenge: await this.ask("publish", { plan: clean, note: n, seq: old.seq }, seed), host: this.site.host, plan: clean };
  }
  async publishFinish(token, a) {
    await this.inside(token); const x = await this.prove(a, "publish"), all = await this.plans(); if (all.at(-1).seq !== x.seq) throw new Bad(409, "Someone else published first. Look at their change, then try again.");
    const e = { seq: x.seq + 1, at: this.now(), by: x.by, note: x.note, plan: check(x.plan, all.at(-1).plan, all.some(p => p.plan.live), this.now()) }, signed = await sign(e, this.planKey);
    await this.store.put("signed", signed); await this.store.put("plans", [...all.slice(-199), e]); return this.state(token);
  }
  /** What every copy of the app downloads. It is the same for everyone. */
  async current() { let s = await this.store.get("signed"); if (!s) { s = await sign((await this.plans()).at(-1), this.planKey); await this.store.put("signed", s); } return s; }

  async state(token) {
    await this.inside(token); const plans = await this.plans(), keys = await this.keys();
    return { now: this.now(), perks: PERKS, always: ALWAYS_FREE, notice: NOTICE_DAYS, launched: plans.some(p => p.plan.live), current: plans.at(-1), history: plans.slice(-50).reverse(), keys: keys.map(({ id, name, added, last }) => ({ id, name, added, last })), sales: await this.store.get("sales") ?? null, connected: !!this.sales };
  }
  async refreshSales(token) { await this.inside(token); if (!this.sales) throw new Bad(409, "App Store Connect isn't connected yet."); const had = await this.store.get("sales"); if (had && this.now() - had.read < 10 * MIN) return had; const s = await this.sales(had, this.now()); await this.store.put("sales", s); return s; }
}
