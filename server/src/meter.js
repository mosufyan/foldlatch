// Daily limits that hold across every link, so the service can't be used to flood someone's inbox or fill the storage.
export const DAY = 86400e3;
export const DAILY = { sharesPerNetwork: 40, shares: 2000, shareMegabytesPerNetwork: 2000, mailsPerPerson: 20, mails: 5000, trustMailsPerPerson: 20, trustMails: 1000, chatPerNetwork: 400, chat: 50000, chatMegabytesPerNetwork: 3000, chatMegabytes: 200000 };
export class Meter {
  /** store: get/put of one record, run one request at a time. */
  constructor(store, now = Date.now) { this.store = store; this.now = now; }
  async take(max, n = 1) {
    const t = this.now(); let r = await this.store.get(); if (!r || t >= r.until) r = { n: 0, until: t + DAY };
    if (r.n + n > max) return false;
    r.n += n; await this.store.put(r, r.until); return true;
  }
}
/** One home's IPv6 addresses count as one visitor. Otherwise a single person has billions of them. */
export function network(ip) {
  if (!ip.includes(":")) return ip; if (/^::ffff:\d+\.\d+\.\d+\.\d+$/i.test(ip)) return ip.slice(7);
  const [a, b] = ip.split("%")[0].toLowerCase().split("::"), left = a ? a.split(":") : [], right = b ? b.split(":") : [];
  const all = b === undefined ? left : [...left, ...Array(Math.max(0, 8 - left.length - right.length)).fill("0"), ...right];
  return all.slice(0, 4).map(x => x.replace(/^0+(?=.)/, "")).join(":") + "::/64";
}
