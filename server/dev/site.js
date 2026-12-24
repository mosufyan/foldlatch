// Puts the share pages and the public website into one folder for Cloudflare. Run by `wrangler deploy`.
import { cpSync, existsSync, readdirSync, rmSync } from "node:fs";
const here = new URL("..", import.meta.url).pathname, out = here + "site", web = here + "../website";
rmSync(out, { recursive: true, force: true }); cpSync(here + "public", out, { recursive: true });
for (const f of readdirSync(web)) {
  // Only what visitors need: pages, styles, scripts, pictures and the films. Anything else, such as tests and build tools, stays out.
  if (!(f === "media" || /^[a-z0-9-]+\.(html|css|js|png|jpg|svg|ico|webmanifest|txt)$/.test(f)) || f.endsWith(".template.html")) continue;
  if (existsSync(`${out}/${f}`)) throw new Error(`${f} is in both the website and the share pages`);
  cpSync(`${web}/${f}`, `${out}/${f}`, { recursive: true });
}
