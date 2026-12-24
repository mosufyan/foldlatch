// The web side of the owner's console. Works the same on Cloudflare and in the local test server.
import { HEADERS, body } from "./http.js"; import { Refused } from "./share.js"; import { Bad } from "./plan.js";
const json = (o, status = 200, more = {}) => new Response(JSON.stringify(o), { status, headers: { ...HEADERS, "Content-Type": "application/json", ...more } });
export const fail = e => e instanceof Bad ? json({ error: e.message }, e.status) : (console.error("owner", e?.name), json({ error: "Something went wrong. Nothing was changed." }, 500));
const NAME = "__Host-owner", cookie = (t, age = 1800) => ({ "Set-Cookie": `${NAME}=${t}; Path=/; Secure; HttpOnly; SameSite=Strict; Max-Age=${age}` });
async function fields(req) { let t; try { t = new TextDecoder().decode(await body(req, 20000)); } catch (e) { throw e instanceof Refused ? new Bad(e.status, e.status === 413 ? "That's too big." : "That took too long.") : e; } try { const o = JSON.parse(t || "{}"); if (o && typeof o === "object" && !Array.isArray(o)) return o; } catch {} throw new Bad(400, "That request wasn't complete."); }

/** one(work) runs one thing at a time. The request is read before that, so a slow sender holds nobody up. */
export async function handleOwner(req, owner, one = w => w()) {
  try {
    const p = new URL(req.url).pathname;
    if (p === "/plan.json" && req.method === "GET") return new Response(await one(() => owner.current()), { headers: { ...HEADERS, "Content-Type": "application/json", "Cache-Control": "public, max-age=3600" } });
    const t = (req.headers.get("cookie") ?? "").split(/;\s*/).find(c => c.startsWith(NAME + "="))?.slice(NAME.length + 1);
    if (p === "/api/state" && req.method === "GET") return json(await one(() => owner.state(t)));
    if (req.method !== "POST" || !p.startsWith("/api/")) throw new Bad(404, "Not found.");
    if (req.headers.get("origin") !== owner.site.origin || !(req.headers.get("content-type") ?? "").startsWith("application/json")) throw new Bad(403, "That request came from somewhere else.");
    const f = await fields(req), a = f.answer ?? {};
    return await one(async () => { switch (p.slice(5)) {
      case "setup/start": return json(await owner.setupStart(f.code));
      case "setup/finish": return json({ ok: true }, 200, cookie(await owner.setupFinish(f.code, f.name, a)));
      case "signin/start": return json(await owner.signInStart());
      case "signin/finish": return json({ ok: true }, 200, cookie(await owner.signInFinish(a)));
      case "signout": await owner.signOut(t); return json({ ok: true }, 200, cookie("", 0));
      case "publish/start": return json(await owner.publishStart(t, f.plan, f.note));
      case "publish/finish": return json(await owner.publishFinish(t, a));
      case "keys/start": return json(await owner.addKeyStart(t));
      case "keys/allow": return json(await owner.addKeyAllow(t, a));
      case "keys/finish": return json(await owner.addKeyFinish(t, f.name, a));
      case "keys/drop": return json(await owner.dropStart(t, String(f.id ?? "")));
      case "keys/dropped": return json(await owner.dropFinish(t, a));
      case "sales": return json(await owner.refreshSales(t));
      default: throw new Bad(404, "Not found.");
    } });
  } catch (e) { return fail(e); }
}
