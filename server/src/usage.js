// Watches file storage against Cloudflare's free allowance, which is billed past this point. It warns the owner by email
// at 80% and stops taking new files at 95%, so nothing is charged by surprise. Reading what is already stored still works.
export const FREE = { stored: 10e9, writes: 1e6, reads: 10e6 }; // R2 Standard per month, checked 21 December 2026
export const WARN = 0.8, STOP = 0.95;
const month = t => new Date(t).toISOString().slice(0, 7);
export class Usage {
  /** store: get/put of one record. */
  constructor(store, now = Date.now) { this.store = store; this.now = now; }
  async read() { const m = month(this.now()); let r = await this.store.get(); if (!r || r.month !== m) r = { month: m, writes: 0, reads: 0, stored: r?.stored ?? 0, warned: [] }; return r; }
  /** Counts one use. A write is refused once anything is near the free limit. */
  async use(kind, n = 1) {
    const r = await this.read(); if (kind === "write" && this.over(r, STOP).length) return false;
    r[kind === "write" ? "writes" : "reads"] += n; await this.store.put(r); return true;
  }
  over(r, share) { return Object.keys(FREE).filter(k => r[k] >= FREE[k] * share); }
  /** Once a day, with what is really stored. Returns what has newly gone past 80%, to tell the owner once. */
  async review(stored, listed = 0) {
    const r = await this.read(); r.stored = stored; r.writes += listed;
    const fresh = this.over(r, WARN).filter(k => !r.warned.includes(k)); r.warned.push(...fresh); await this.store.put(r);
    return { fresh, stopped: this.over(r, STOP), usage: { stored: r.stored, writes: r.writes, reads: r.reads } };
  }
}
export const report = (u, stopped) => [
  `Foldlatch's file storage this month: ${(u.stored / 1e9).toFixed(2)} GB of ${FREE.stored / 1e9} GB stored, ${u.writes.toLocaleString("en")} of ${FREE.writes.toLocaleString("en")} uploads, ${u.reads.toLocaleString("en")} of ${FREE.reads.toLocaleString("en")} downloads.`,
  stopped.length ? "New uploads are paused until the next month, so nothing beyond the free allowance is charged. Raise the limits in server/src/usage.js if you choose to pay." : "Uploads stop on their own at 95%, before anything is charged.",
].join("\n\n");
