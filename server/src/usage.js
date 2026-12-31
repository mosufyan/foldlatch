// Watches file storage against Cloudflare's free allowance, which is billed past this point. It warns the owner by email
// at 80%, stops taking new files at 95% and emails again, so nothing is charged by surprise. Reading what is already stored still works.
export const FREE = { stored: 10e9, writes: 1e6, reads: 10e6 }; // R2 Standard per month, checked 21 December 2026
export const WARN = 0.8, STOP = 0.95;
const month = t => new Date(t).toISOString().slice(0, 7);
export class Usage {
  /** store: get/put of one record. */
  constructor(store, now = Date.now) { this.store = store; this.now = now; }
  async read() { const m = month(this.now()); let r = await this.store.get(); if (!r || r.month !== m) r = { month: m, writes: 0, reads: 0, stored: r?.stored ?? 0, warned: [] }; return r; }
  /** Counts one use. A write is refused once anything is near the free limit. Its bytes count at once, so a busy day can't pass the limit; the daily check then puts in what is really stored. */
  async use(kind, n = 1, bytes = 0) {
    const r = await this.read(); if (kind === "write" && this.over(r, STOP).length) return false;
    r[kind === "write" ? "writes" : "reads"] += n; r.stored += bytes; await this.store.put(r); return true;
  }
  over(r, share) { return Object.keys(FREE).filter(k => r[k] >= FREE[k] * share); }
  /** Once a day, with what is really stored. Returns what the owner hasn't been told yet: past 80% (`fresh`), and past 95%, where uploads stop (`halted`). */
  async review(stored, listed = 0) {
    const r = await this.read(); r.stored = stored; r.writes += listed;
    const stopped = this.over(r, STOP); r.paused = (r.paused ?? []).filter(k => stopped.includes(k)); await this.store.put(r); // told again if uploads start and stop once more
    return { fresh: this.over(r, WARN).filter(k => !r.warned.includes(k)), halted: stopped.filter(k => !r.paused.includes(k)), stopped, usage: { stored: r.stored, writes: r.writes, reads: r.reads } };
  }
  /** The email about these went out. Until then every daily check tries again. */
  async told({ fresh, halted }) {
    const r = await this.read(); r.warned = [...new Set([...r.warned, ...fresh, ...halted])]; r.paused = [...new Set([...(r.paused ?? []), ...halted])]; await this.store.put(r);
  }
}
/** When uploads start again. The upload and download counts start over each month; a full store doesn't empty by itself. */
export const resume = stopped => {
  const full = stopped.includes("stored"), counts = stopped.some(k => k !== "stored"), room = "stored files have expired or been deleted and a daily check finds less than 95% in use";
  return full && counts ? `Uploads start again next month, once ${room}.` : full ? `Uploads start again once ${room}. A new month alone doesn’t free any space.` : "Uploads start again next month, when the counts start over.";
};
/** The same facts in plain words, for mail apps that show no design. */
export const report = (u, stopped) => [
  `Foldlatch’s file storage this month: ${(u.stored / 1e9).toFixed(2)} GB of ${FREE.stored / 1e9} GB stored, ${u.writes.toLocaleString("en")} of ${FREE.writes.toLocaleString("en")} uploads, ${u.reads.toLocaleString("en")} of ${FREE.reads.toLocaleString("en")} downloads.`,
  ...(stopped.length ? [resume(stopped), "Nothing beyond the free allowance is charged. To pay for more instead, raise the limits in server/src/usage.js."] : []),
].join("\n\n");
