// Serves the website and share pages through the real worker code, as Cloudflare would, for checks on this machine and in CI.
// Never expose it to a network: it listens on 127.0.0.1 only.
import http from "node:http"; import { execFileSync } from "node:child_process"; import { readFile } from "node:fs/promises"; import { existsSync } from "node:fs";
import { register } from "node:module";
// Cloudflare's own module only exists on Cloudflare. Pages don't use it, so a stand-in is enough.
register("data:text/javascript," + encodeURIComponent(`export async function resolve(s, c, n) { return s === "cloudflare:workers" ? { url: "data:text/javascript,export class DurableObject {}", shortCircuit: true } : n(s, c); }`));
const { default: worker } = await import("../../server/src/worker.js");
const root = new URL("../../server/", import.meta.url).pathname, site = root + "site/";
const types = { html: "text/html; charset=utf-8", css: "text/css", js: "text/javascript", jpg: "image/jpeg", png: "image/png", mp4: "video/mp4" };
// Cloudflare's assets: /privacy and /privacy.html both serve privacy.html, / serves index.html, and a wrong address gets 404.html.
const ASSETS = { async fetch(req) {
  let p = decodeURIComponent(new URL(req.url).pathname); if (p.endsWith("/")) p += "index"; if (!/\.[a-z0-9]+$/.test(p)) p += ".html";
  if (p.includes("..") || !existsSync(site + p.slice(1))) return new Response(await readFile(site + "404.html"), { status: 404, headers: { "Content-Type": types.html } });
  return new Response(await readFile(site + p.slice(1)), { headers: { "Content-Type": types[p.split(".").pop()] ?? "application/octet-stream" } });
} };
export async function serve(port = 0) {
  execFileSync("node", ["dev/site.js"], { cwd: root });
  const s = http.createServer(async (q, a) => {
    const r = await worker.fetch(new Request(new URL(q.url, "http://127.0.0.1"), { method: q.method }), { ASSETS });
    a.writeHead(r.status, Object.fromEntries(r.headers)); a.end(q.method === "HEAD" ? undefined : Buffer.from(await r.arrayBuffer()));
  });
  return new Promise(ok => s.listen(port, "127.0.0.1", () => ok({ server: s, url: `http://127.0.0.1:${s.address().port}` })));
}
if (process.argv[1] === new URL(import.meta.url).pathname) { const { url } = await serve(Number(process.env.PORT ?? 8792)); console.log(url); }
