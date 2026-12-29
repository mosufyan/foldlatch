// Photographs every email the server sends, with made-up details, into docs/emails. Nothing is sent.
// Run it after changing server/src/mail.js: node scripts/emails.mjs   (needs Google Chrome, and npm ci in website/test)
import { createRequire } from "node:module"; import { mkdirSync } from "node:fs";
import { alertMessage, message, trustMessage } from "../server/src/mail.js"; import { LOGO } from "../server/src/brand.js";
const root = new URL("..", import.meta.url).pathname, out = root + "docs/emails/", { chromium } = createRequire(root + "website/test/package.json")("@playwright/test");
const from = "Foldlatch <codes@contact.mohammedsufyan.com>", to = "you@example.com";
const all = {
  "share-code": message(from, to, "48207315"), "emergency-access": trustMessage(from, to, 7),
  "storage-warning": alertMessage(from, to, { stored: 8.1e9, writes: 312480, reads: 1904233 }), "storage-paused": alertMessage(from, to, { stored: 9.62e9, writes: 871200, reads: 4120877 }, ["stored"]),
};
mkdirSync(out, { recursive: true }); const chrome = await chromium.launch({ channel: "chrome" }); let wide = 0;
const page = async (html, width, colorScheme, scale) => { const c = await chrome.newContext({ viewport: { width, height: 300 }, deviceScaleFactor: scale, colorScheme }), p = await c.newPage(); await p.setContent(html); return p; };
for (const [name, m] of Object.entries(all)) {
  const html = m.html.replaceAll("cid:foldlatch-logo", "data:image/png;base64," + LOGO), shots = [];
  for (const [width, shown] of [[320, 0], [390, 360], [760, 560]]) for (const mode of ["light", "dark"]) {
    const p = await page(html, width, mode, 2); if (await p.evaluate(() => document.documentElement.scrollWidth > innerWidth)) { wide++; console.error(name, width, mode, "is wider than the screen"); }
    if (shown) shots.push(`<figure><figcaption>${width < 500 ? "iPhone" : "Computer"} size, ${mode}</figcaption><img width="${shown}" src="data:image/png;base64,${(await p.screenshot({ fullPage: true })).toString("base64")}"></figure>`); await p.context().close();
  }
  const p = await page(`<style>body{margin:0;padding:36px;background:#d9d6e4;font:600 17px/1.5 -apple-system,sans-serif;color:#1b1d3a}div{display:flex;gap:26px;align-items:flex-start}figure{margin:0}figcaption{margin-bottom:8px}img{display:block;border-radius:18px}</style><div>${shots.join("")}</div>`, 1990, "light", 1);
  await p.screenshot({ path: `${out}${name}.png`, fullPage: true }); await p.context().close(); console.log(name, m.subject);
}
await chrome.close(); process.exit(wide ? 1 : 0);
