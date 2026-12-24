// The web side of chat. Works the same on Cloudflare and in the local test server.
import { body, HEADERS, json, bearer, refuse } from "./http.js"; import { CHAT } from "./chat.js"; import { Refused } from "./share.js";
const num = s => /^\d{1,9}$/.test(s ?? "") ? Number(s) : -1, bytes = b => new Response(b, { headers: { ...HEADERS, "Content-Type": "application/octet-stream" } });
async function fields(req, max = 4096) { let o; try { o = JSON.parse(new TextDecoder().decode(await body(req, max))); } catch (e) { if (e instanceof Refused) throw e; } if (!o || typeof o !== "object") throw new Refused(400, "request"); return o; }
/** kind: box, invite or media. path: what follows the id. one(work) runs one thing at a time; the network is read outside it. */
export async function handleChat(req, kind, thing, path, one) {
  try {
    const parts = path ? path.split("/") : []; if (parts.length > 2 || parts.some(x => !x)) throw new Refused(404, "gone"); // one way to write each address, so nothing slips past the checks made on it
    const [what = "", n] = parts, m = req.method, t = bearer(req), q = new URL(req.url).searchParams;
    if (kind === "box") {
      if (m === "POST" && !what) { const f = await fields(req); return json(await one(() => thing.create(f)), 201); }
      if (m === "POST" && what === "messages") { await one(() => thing.allow(t, "write")); const b = await body(req, CHAT.message); return json(await one(() => thing.post(t, b)), 201); }
      if (m === "GET" && what === "messages") { const after = Math.max(0, num(q.get("after"))); let b = await one(() => thing.read(t, after)); if (!b.byteLength && q.get("wait") === "1") { await thing.ring(); b = await one(() => thing.read(t, after)); } return bytes(b); }
      if (m === "DELETE" && what === "messages") return json(await one(() => thing.done(t, num(n))));
      if (m === "DELETE" && !what) return json(await one(() => thing.close(t)));
    }
    if (kind === "invite") {
      if (m === "POST" && !what) { const f = await fields(req, 60e3); let b; try { b = Uint8Array.from(atob(f.box), c => c.charCodeAt(0)); } catch { throw new Refused(400, "request"); } return json(await one(() => thing.create(f, b)), 201); }
      if (m === "POST" && what === "take") return bytes(await one(() => thing.take(t))); if (m === "DELETE" && !what) return json(await one(() => thing.cancel(t)));
    }
    if (kind === "media") {
      if (m === "POST" && !what) { const f = await fields(req); return json(await one(() => thing.create(f)), 201); }
      if (m === "PUT" && what === "parts") { await one(() => thing.mayUpload(t, num(n))); const b = await body(req, CHAT.part + 4096); return json(await one(() => thing.upload(t, num(n), b))); }
      if (m === "POST" && what === "open") { const f = await fields(req); return json(await one(() => thing.open(t, f.session))); } if (m === "GET" && what === "parts") return bytes(await one(() => thing.part(t, num(n))));
      if (m === "POST" && what === "close") return json(await one(() => thing.close(t))); if (m === "GET" && !what) return json(await one(() => thing.status(t))); if (m === "DELETE" && !what) return json(await one(() => thing.takeBack(t)));
    }
    if (kind === "trust") {
      if (m === "POST" && !what) { const f = await fields(req, 40e3); let b; try { b = Uint8Array.from(atob(f.box), c => c.charCodeAt(0)); } catch { throw new Refused(400, "request"); } return json(await one(() => thing.create(f, b)), 201); }
      if (m === "GET" && !what) return json(await one(() => thing.status(t))); if (m === "POST" && what === "refuse") return json(await one(() => thing.refuse(t))); if (m === "DELETE" && !what) return json(await one(() => thing.cancel(t)));
      if (m === "GET" && what === "asked") return json(await one(() => thing.seen(t))); if (m === "POST" && what === "ask") return json(await one(() => thing.ask(t))); if (m === "POST" && what === "open") return bytes(await one(() => thing.open(t)));
    }
    throw new Refused(404, "gone");
  } catch (e) { return refuse(e); }
}
