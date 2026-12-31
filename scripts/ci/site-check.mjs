// Checks the website the way visitors get it: every page answers, every link and picture exists,
// the security headers are strict, and nothing loads from anywhere else.
import { readFileSync } from "node:fs"; import { createRequire } from "node:module";
import { additions } from "./live-check.mjs"; import { serve } from "./serve-site.mjs";
const { server, url } = await serve(), problems = [], seen = new Set(), queue = ["/", "/s/x", "/i/x"];
const fail = (where, what) => problems.push(`${where}: ${what}`);
while (queue.length) {
  const path = queue.shift(); if (seen.has(path)) continue; seen.add(path);
  const r = await fetch(url + path), type = r.headers.get("content-type") ?? "";
  if (r.status !== 200) { fail(path, `answered ${r.status}`); continue; }
  for (const h of ["content-security-policy", "x-content-type-options", "referrer-policy"]) if (!r.headers.get(h)) fail(path, `no ${h} header`);
  const csp = r.headers.get("content-security-policy") ?? "";
  if (!csp.includes("default-src 'none'")) fail(path, "the page policy doesn't start from nothing allowed");
  if (/unsafe-inline|unsafe-eval|\*/.test(csp)) fail(path, `the page policy is loose: ${csp}`);
  if (!/frame-ancestors 'none'/.test(csp)) fail(path, "other sites could frame this page");
  if (!type.startsWith("text/html")) continue;
  const html = await r.text();
  if (/<script(?![^>]*\bsrc=)[^>]*>/i.test(html)) fail(path, "has an inline script, which the page policy blocks");
  if (/\sstyle=|<style/i.test(html)) fail(path, "has inline styles, which the page policy blocks");
  if (/\son[a-z]+=/i.test(html)) fail(path, "has an inline event handler");
  if (!/<html[^>]+lang=/.test(html)) fail(path, "doesn't say its language");
  if (!/<meta name="viewport"/.test(html)) fail(path, "has no viewport setting for phones");
  for (const [, attr, link] of html.matchAll(/\s(href|src|poster|srcset)="([^"]+)"/g)) {
    for (const one of attr === "srcset" ? link.split(",").map(x => x.trim().split(" ")[0]) : [link]) {
      if (/^(mailto:|#)/.test(one)) continue;
      if (/^https?:/.test(one)) { if (attr !== "href") fail(path, `loads ${one} from another site`); continue; }
      const target = new URL(one, url + path).pathname; if (!seen.has(target) && !queue.includes(target)) queue.push(target);
    }
  }
}
// A tiny sample of what must be refused.
for (const [path, want] of [["/../wrangler.jsonc", 404], ["/api/nothing", 404], ["/build.py", 404], ["/test/package.json", 404], ["/test/site.spec.mjs", 404], ["/theme.js", 200], ["/index.template.html", 404]]) { const r = await fetch(url + path); if (r.status !== want) fail(path, `answered ${r.status}, not ${want}`); }
// The page for a wrong address can be shown at any depth, so everything it uses must start from the top of the site.
// It is read from the server, as a visitor gets it, so nothing from a file on disk decides what is asked for.
const wrong = await fetch(url + "/no/such-page"), lost = await wrong.text();
if (wrong.status !== 404) fail("/no/such-page", `answered ${wrong.status}, not 404`);
for (const [, , link] of lost.matchAll(/\s(href|src)="([^"]+)"/g)) { if (!link.startsWith("/")) fail("404.html", `${link} doesn't start with /`); else if ((await fetch(url + link)).status !== 200) fail("404.html", `${link} is missing`); }
if (!/<a [^>]*href="\/"/.test(lost)) fail("404.html", "has no link home");
// Coral words, and the button's white ones, must be readable in light and dark, and light coral must be the app's.
const site = new URL("../../website/", import.meta.url), css = readFileSync(new URL("style.css", site), "utf8"), swift = readFileSync(new URL("../../Foldlatch/UI/Theme.swift", import.meta.url), "utf8");
const lum = h => [1, 3, 5].map(i => parseInt(h.slice(i, i + 2), 16) / 255).map(v => v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4).reduce((t, v, i) => t + v * [0.2126, 0.7152, 0.0722][i], 0);
const ratio = (a, b) => { const [x, y] = [lum(a), lum(b)].sort((p, q) => q - p); return (x + 0.05) / (y + 0.05); }, long = h => h.length === 4 ? "#" + [...h.slice(1)].map(c => c + c).join("") : h;
for (const [name, from] of [["light", ":root{"], ["dark", ":root[data-theme=dark]{"]]) {
  const block = css.slice(css.indexOf(from)).split("}")[0], get = k => long(block.match(new RegExp(`--${k}:(#[0-9a-f]+)`))[1]);
  for (const back of ["paper", "sheet"]) if (ratio(get("coral"), get(back)) < 4.5) fail("style.css", `coral on ${back} is too faint in ${name}`);
  if (name === "light" && get("coral") !== "#" + swift.match(/static let coral = Color\(light: 0x(\w{6})/)[1].toLowerCase()) fail("style.css", "light coral isn't the app's");
}
if (ratio("#ffffff", css.match(/\.btn\{[^}]*background:(#[0-9a-f]{6})/)[1]) < 4.5) fail("style.css", "the button's words are too faint");
if (ratio("#ff9b80", "#f7f2ea") >= 4.5) fail("site-check.mjs", "the contrast check lets faint colours through");
// The check after a deploy must notice what Cloudflare can add to a page, and nothing in our own pages.
const got = html => additions(async () => new Response(html)), home = await (await fetch(url)).text();
for (const [html, want] of [[home, 0], ["<script src='https://static.cloudflareinsights.com/beacon.min.js/v1' data-cf-beacon='{}'></script>", 2], ["<script>(function(){a.src='/cdn-cgi/challenge-platform/scripts/jsd/main.js'})()</script>", 2], ["<script>1</script>", 2], ["<script src=/view.js></script>", 0]]) if ((await got(html)).length !== want) fail("live-check.mjs", `noticed ${(await got(html)).length} added scripts, not ${want}, in ${html.slice(0, 60)}`);
if ((await additions(async () => { throw new TypeError("network"); })).length || (await additions(async () => new Response("<script>1</script>", { status: 403, headers: { server: "cloudflare" } }))).length) fail("live-check.mjs", "blames our pages when they couldn't be looked at");
// The rest needs a browser. Where none is installed, website/test runs the same checks.
let web = null; try { web = createRequire(new URL("test/package.json", site))("@playwright/test").chromium; } catch { /* not installed */ }
const browser = await web?.launch().catch(() => null);
if (browser) {
  const checks = await import(new URL("test/small.mjs", site));
  for (const [name, options] of [["sideways"], ["rings"], ["pausing"], ["calm"], ["plain", { javaScriptEnabled: false }]]) { const c = await browser.newContext(options); for (const w of await checks[name](await c.newPage(), url)) fail("in a browser", w); await c.close(); }
  await browser.close();
} else console.log("No browser here, so 320 px, focus and pause are left to website/test");
server.close();
console.log(`${seen.size} addresses checked`);
if (problems.length) { console.error(problems.join("\n")); process.exit(1); }
