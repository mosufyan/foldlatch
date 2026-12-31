// The web side of a share. Works the same on Cloudflare and in the local test server.
import { LIMITS, Refused } from "./share.js";

export const HEADERS = {
  "Content-Security-Policy": "default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; img-src 'self' blob:; media-src blob:; base-uri 'none'; form-action 'none'; frame-ancestors 'none'; require-trusted-types-for 'script'",
  "Referrer-Policy": "no-referrer", "X-Content-Type-Options": "nosniff", "X-Frame-Options": "DENY", "Cross-Origin-Opener-Policy": "same-origin",
  "Cross-Origin-Resource-Policy": "same-origin", "Permissions-Policy": "camera=(), microphone=(), geolocation=()", "X-Robots-Tag": "noindex, nofollow",
  "Strict-Transport-Security": "max-age=63072000; includeSubDomains; preload", "Cache-Control": "no-store, no-transform", // no-transform: nothing on the way may add to our pages
};
/// The public website shows films and pictures from this address and may be kept for a while. It is still not indexed: it isn't the launch site.
export const SITE_HEADERS = { ...HEADERS, "Content-Security-Policy": "default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self'; media-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'", "Cache-Control": "public, max-age=300, no-transform" };
/// Pages that belong to the website rather than to a shared item.
export const isSite = path => path === "/" || /^\/(index|privacy|security|support|terms)(\.html)?$/.test(path) || /^\/(media\/(dark\/)?)?[a-z0-9-]+\.(jpg|png|mp4|css|js)$/.test(path) && !/^\/(view|invite|open)\./.test(path);

export const ID = /^[\w-]{22}$/;
export const json = (o, status = 200) => new Response(JSON.stringify(o), { status, headers: { ...HEADERS, "Content-Type": "application/json" } });
export const refuse = e => e instanceof Refused ? json({ error: e.message }, e.status) : json({ error: "server" }, 500);

export async function body(req, max) {
  let timer; const late = new Promise((_, no) => { timer = setTimeout(() => no(new Refused(408, "slow")), 60e3); });
  try { return await Promise.race([read(req, max), late]); } finally { clearTimeout(timer); }
}
async function read(req, max) {
  if (Number(req.headers.get("content-length") ?? 0) > max) throw new Refused(413, "size");
  const out = []; let n = 0;
  for await (const c of req.body ?? []) { n += c.byteLength; if (n > max) throw new Refused(413, "size"); out.push(c); }
  const all = new Uint8Array(n); let at = 0; for (const c of out) { all.set(c, at); at += c.byteLength; }
  return all;
}
async function fields(req) { try { const o = JSON.parse(new TextDecoder().decode(await body(req, 8192))); if (o && typeof o === "object") return o; } catch (e) { if (e instanceof Refused) throw e; } throw new Refused(400, "request"); }
export const bearer = req => (req.headers.get("authorization") ?? "").replace(/^Bearer /, "");

/** path: what follows /api/shares/<id>. background(promise) lets mail finish after the reply.
 *  one(work) runs one thing at a time for this share. Reading from the network always happens outside it. */
export async function handle(req, share, path, background, one = w => w()) {
  try {
    const [what = "", n] = path.split("/").filter(Boolean), m = req.method, part = /^\d{1,3}$/.test(n ?? "") ? Number(n) : -1;
    if (m === "POST" && what === "") { const f = await fields(req); return json(await one(() => share.create(f)), 201); }
    if (m === "GET" && what === "") return json(await one(() => share.status(bearer(req))));
    if (m === "DELETE" && what === "") return json(await one(() => share.stop(bearer(req))));
    if (m === "PUT" && what === "parts") { await one(() => share.mayUpload(bearer(req), part)); const b = await body(req, LIMITS.partBytes); return json(await one(() => share.upload(bearer(req), part, b))); }
    if (m === "GET" && what === "parts") return new Response(await one(() => share.download(bearer(req), part)), { headers: { ...HEADERS, "Content-Type": "application/octet-stream" } });
    if (m === "POST" && what === "code") { const f = await fields(req), r = await one(() => share.sendCode(f.access, f.email)); if (r.later) background(r.later.then(ok => ok === false ? one(() => share.undelivered()) : null).catch(() => {})); return json({ sent: true }); }
    if (m === "POST" && what === "open") { const f = await fields(req); return json(await one(() => share.open(f.access, f.email, f.code, f.session))); }
    throw new Refused(404, "gone");
  } catch (e) { return refuse(e); }
}
export { alertMessage, message, trustMessage } from "./mail.js";
