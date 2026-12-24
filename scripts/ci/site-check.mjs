// Checks the website the way visitors get it: every page answers, every link and picture exists,
// the security headers are strict, and nothing loads from anywhere else.
import { serve } from "./serve-site.mjs";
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
server.close();
console.log(`${seen.size} addresses checked`);
if (problems.length) { console.error(problems.join("\n")); process.exit(1); }
