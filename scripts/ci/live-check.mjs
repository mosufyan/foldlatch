// Runs after a deploy. First it asks Cloudflare which version is live: that must be the one just sent, or the job fails.
// Then it visits the real pages. Cloudflare's bot protection often turns GitHub away with a 403. That says nothing about
// the website, so it is only a warning. Anything else that is wrong, such as a missing page or header, fails the job.
import { execFileSync } from "node:child_process"; import { readFileSync } from "node:fs"; import { fileURLToPath } from "node:url";
import { SITE_HEADERS } from "../../server/src/http.js";
const SITE = "https://vault.mohammedsufyan.com", PAGES = ["/", "/privacy", "/terms", "/support", "/security"];

/** The version wrangler says it sent, from the file it writes while deploying (one JSON object a line). */
export const sent = lines => lines.split("\n").filter(l => l.trim()).map(l => JSON.parse(l)).findLast(o => o.type === "deploy")?.version_id ?? null;
/** Whether every visitor gets that version. */
export const isLive = (deployment, id) => !!id && deployment?.versions?.length === 1 && deployment.versions[0].version_id === id && deployment.versions[0].percentage === 100;
/** Turned away by Cloudflare before reaching our server. Our own answers always carry our page policy. */
export const turnedAway = r => [403, 429].includes(r.status) && r.headers.get("server") === "cloudflare" && r.headers.get("content-security-policy") !== SITE_HEADERS["Content-Security-Policy"];
/** What a page carries that we didn't put there. Our page policy stops it from running, but it shows something on the way adds to our pages. */
export function added(html) {
  const found = new Set(); if (/cloudflareinsights/i.test(html)) found.add("Cloudflare's visitor counter");
  for (const [, tag, code] of html.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script/gi)) {
    if (/cloudflareinsights/i.test(tag + code)) continue;
    if (/cdn-cgi/i.test(tag + code)) found.add("a script from cdn-cgi, such as Cloudflare's bot check"); else if (!/\bsrc\s*=/i.test(tag)) found.add("a script written into the page");
  }
  return [...found];
}
const BROWSER = "Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Mobile/15E148 Safari/604.1";
/** Visits the live site. Returns what is wrong, and which addresses couldn't be looked at. */
export async function visit(get = fetch) {
  const wrong = [], blocked = [];
  const look = async (path, check) => { let r; try { r = await get(SITE + path, { redirect: "manual", signal: AbortSignal.timeout(20e3) }); } catch (e) { wrong.push(`${path}: no answer (${e.name})`); return; }
    if (turnedAway(r)) blocked.push(`${path} (${r.status}${r.headers.get("cf-mitigated") ? ", " + r.headers.get("cf-mitigated") : ""})`); else await check(r); };
  for (const path of PAGES) await look(path, r => { if (r.status !== 200) wrong.push(`${path}: answered ${r.status}`); for (const h of ["Content-Security-Policy", "X-Content-Type-Options", "Referrer-Policy", "X-Frame-Options"]) if (r.headers.get(h) !== SITE_HEADERS[h]) wrong.push(`${path}: ${h} isn't what we set`); });
  await look("/health", async r => { const t = (await r.text()).trim(); if (r.status !== 200 || t !== "foldlatch ok") wrong.push(`/health: answered ${r.status}`); });
  await look("/wrangler.jsonc", r => { if (r.status !== 404) wrong.push(`/wrangler.jsonc: answered ${r.status}, should be 404`); });
  return { wrong, blocked };
}
/** Looks at the home page and a share page as a browser would get them, because such scripts are only added for browsers.
 *  A share page matters most: it handles the key. A page that can't be looked at says nothing either way. */
export async function additions(get = fetch) {
  const extra = [];
  for (const path of ["/", "/s/x"]) try {
    const r = await get(SITE + path, { redirect: "manual", headers: { "User-Agent": BROWSER, Accept: "text/html" }, signal: AbortSignal.timeout(20e3) });
    if (!turnedAway(r)) for (const a of added(await r.text())) extra.push(`${path}: ${a}`);
  } catch { /* the visit above reports pages that don't answer */ }
  return extra;
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const id = sent(readFileSync(process.env.WRANGLER_OUTPUT_FILE_PATH, "utf8")), wait = s => new Promise(r => setTimeout(r, s * 1000)); let live = false;
  if (!id) { console.error("::error::The deploy didn't say which version it sent"); process.exit(1); }
  for (let n = 0; n < 6 && !live; n++) { if (n) await wait(10); try { live = isLive(JSON.parse(execFileSync("npx", ["--yes", `wrangler@${process.env.WRANGLER}`, "deployments", "status", "--json"], { cwd: new URL("../../server", import.meta.url), encoding: "utf8" })), id); } catch (e) { console.error(`Couldn't ask Cloudflare: ${e.message.split("\n")[0]}`); } }
  if (!live) { console.error(`::error::Cloudflare doesn't say version ${id} is live`); process.exit(1); }
  console.log(`Cloudflare says version ${id} is live for everyone`);
  let r; for (let n = 0; n < 3; n++) { if (n) await wait(10); r = await visit(); if (!r.wrong.length) break; } // a new version takes a moment to reach every place
  if (r.wrong.length) { for (const w of r.wrong) console.error(`::error::${w}`); process.exit(1); }
  const extra = await additions(); if (extra.length) console.log(`::warning title=Something was added to our pages::${extra.join(", ")}. Our page policy keeps it from running.`);
  if (r.blocked.length) console.log(`::warning title=Live pages not looked at::The new version is live, but Cloudflare's bot protection turned GitHub away from ${r.blocked.join(", ")}. The same pages were checked before the deploy.`);
  else console.log("The live pages answer, with our security headers");
}
