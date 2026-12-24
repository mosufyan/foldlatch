// Daily totals from App Store Connect. Apple's report has no names, and only totals are kept from it.
import { Bad, unb64 } from "./plan.js"; import { url64 } from "./passkey.js";
const DAY = 86400e3, enc = new TextEncoder(), day = t => new Date(t).toISOString().slice(0, 10);
async function token({ issuer, keyId, key }, now) {
  const part = o => url64(enc.encode(JSON.stringify(o))), at = Math.floor(now / 1000), t = `${part({ alg: "ES256", kid: keyId, typ: "JWT" })}.${part({ iss: issuer, iat: at, exp: at + 600, aud: "appstoreconnect-v1" })}`;
  const k = await crypto.subtle.importKey("pkcs8", unb64(key.replace(/-----[^-]+-----|\s/g, "")), { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);
  return `${t}.${url64(await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, k, enc.encode(t)))}`;
}
/** One day's report as totals. Columns are found by name, because Apple adds new ones. */
export function totals(tsv) {
  const [head = "", ...rows] = tsv.replace(/\r/g, "").split("\n").filter(Boolean), cols = head.split("\t").map(s => s.trim()), at = n => cols.indexOf(n);
  const [type, units, sku, money, currency] = ["Product Type Identifier", "Units", "SKU", "Developer Proceeds", "Currency of Proceeds"].map(at); if (type < 0 || units < 0) throw new Bad(502, "App Store Connect sent a report this page can't read.");
  const out = { downloads: 0, sold: {}, proceeds: {} };
  for (const r of rows) {
    const c = r.split("\t"), n = Number(c[units]) || 0, t = (c[type] ?? "").trim();
    if (/^(1|1F|1T)$/.test(t)) out.downloads += n;
    else if (/^IA/.test(t)) { const s = c[sku]?.trim() || "other"; out.sold[s] = (out.sold[s] ?? 0) + n; const p = n * (Number(c[money]) || 0), u = c[currency]?.trim(); if (p && u) out.proceeds[u] = Math.round(((out.proceeds[u] ?? 0) + p) * 100) / 100; }
  }
  return out;
}
/** Returns a function that fills in the days not read yet, a few at a time. */
export const reader = (cfg, get = fetch) => async (had, now) => {
  const days = { ...had?.days }, t = await token(cfg, now); let asked = 0;
  for (let i = 1; i <= 30 && asked < 12; i++) {
    const d = day(now - i * DAY); if (days[d]) continue; asked++;
    const u = new URL("https://api.appstoreconnect.apple.com/v1/salesReports"); for (const [k, v] of Object.entries({ frequency: "DAILY", reportType: "SALES", reportSubType: "SUMMARY", vendorNumber: cfg.vendor, reportDate: d })) u.searchParams.set(`filter[${k}]`, v);
    const r = await get(u, { headers: { Authorization: `Bearer ${t}`, Accept: "application/a-gzip" } });
    if (r.status === 404) { if (i > 3) days[d] = { downloads: 0, sold: {}, proceeds: {} }; continue; } // no sales that day, or not ready yet
    if (r.status === 401 || r.status === 403) throw new Bad(502, "App Store Connect refused the key. Check that it has the Sales role."); if (!r.ok) throw new Bad(502, "App Store Connect isn't answering. Try again later.");
    days[d] = totals(await new Response(r.body.pipeThrough(new DecompressionStream("gzip"))).text());
  }
  const oldest = day(now - 91 * DAY); return { read: now, days: Object.fromEntries(Object.entries(days).filter(([d]) => d > oldest).sort()) };
};
