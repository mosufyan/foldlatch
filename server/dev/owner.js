// The owner's console on this computer, for trying it out. Nothing here touches the real one.
import http from "node:http"; import { readFile } from "node:fs/promises";
import { Owner } from "../src/owner.js"; import { handleOwner } from "../src/owner-http.js"; import { HEADERS } from "../src/http.js";
export async function serveOwner(port = 8790, o = {}) {
  const data = new Map(), k = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]), setup = o.setup ?? Buffer.from(crypto.getRandomValues(new Uint8Array(18))).toString("base64url"); let owner, q = Promise.resolve();
  const s = http.createServer(async (rq, rs) => {
    const u = new URL(rq.url, owner.site.origin); let r;
    if (u.pathname === "/plan.json" || u.pathname.startsWith("/api/")) {
      const c = []; for await (const x of rq) c.push(x);
      const req = new Request(u, { method: rq.method, headers: Object.entries(rq.headers).filter(([h]) => !["connection", "transfer-encoding"].includes(h)), body: rq.method === "POST" ? Buffer.concat(c) : undefined });
      q = q.then(() => handleOwner(req, owner)); r = await q;
    } else { const f = u.pathname === "/" ? "index.html" : u.pathname.slice(1), t = { html: "text/html; charset=utf-8", js: "text/javascript", css: "text/css" }[f.split(".").pop()]; try { if (!/^[a-z]+\.(html|js|css)$/.test(f)) throw 0; r = new Response(await readFile(new URL(`../public-owner/${f}`, import.meta.url)), { headers: { ...HEADERS, "Content-Type": t } }); } catch { r = new Response("Not found", { status: 404, headers: HEADERS }); } }
    rs.writeHead(r.status, Object.fromEntries(r.headers)); rs.end(Buffer.from(await r.arrayBuffer()));
  });
  await new Promise(ok => s.listen(port, "127.0.0.1", ok)); const at = s.address().port;
  owner = new Owner({ store: { get: async n => structuredClone(data.get(n)), put: async (n, v) => void data.set(n, structuredClone(v)) }, site: { origin: `http://localhost:${at}`, host: "localhost" }, setup, planKey: Buffer.from(await crypto.subtle.exportKey("pkcs8", k.privateKey)).toString("base64"), now: o.now, sales: o.sales });
  return { server: s, port: at, owner, data, setup, publicKey: k.publicKey };
}
if (process.argv[1] === new URL(import.meta.url).pathname) { const x = await serveOwner(); console.log(`Open http://localhost:${x.port}\nSetup code: ${x.setup}`); }
