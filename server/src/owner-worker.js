// Cloudflare entry point for the owner's console. It runs apart from the sharing service, on its own address, and shares no data with it.
import { DurableObject } from "cloudflare:workers";
import { Owner } from "./owner.js"; import { fail, handleOwner } from "./owner-http.js"; import { reader } from "./sales.js"; import { HEADERS } from "./http.js"; import { network } from "./meter.js"; import { Bad } from "./plan.js";

export class OwnerObject extends DurableObject {
  constructor(ctx, env) { super(ctx, env); this.queue = Promise.resolve(); }
  fetch(req) {
    const e = this.env, s = this.ctx.storage, u = new URL(e.SITE); if (!e.PLAN_KEY) return fail(new Error("PLAN_KEY is not set"));
    const sales = e.ASC_KEY && e.ASC_VENDOR ? reader({ issuer: e.ASC_ISSUER, keyId: e.ASC_KEY_ID, key: e.ASC_KEY, vendor: e.ASC_VENDOR }) : null;
    const o = new Owner({ store: { get: k => s.get(k), put: (k, v) => s.put(k, v) }, site: { origin: u.origin, host: u.hostname }, setup: e.OWNER_SETUP, planKey: e.PLAN_KEY, sales });
    return handleOwner(req, o, work => { const p = this.queue.then(work); this.queue = p.catch(() => {}); return p; }); // one at a time
  }
}
export default {
  async fetch(req, env) {
    const p = new URL(req.url).pathname;
    if (p === "/plan.json" || p.startsWith("/api/")) {
      if (p !== "/plan.json" && !(await env.OWNER_LIMIT.limit({ key: network(req.headers.get("cf-connecting-ip") ?? "") })).success) return fail(new Bad(429, "Too many tries. Wait a minute."));
      return env.OWNER.get(env.OWNER.idFromName("owner")).fetch(req);
    }
    const page = await env.ASSETS.fetch(req), r = new Response(page.body, page); for (const [k, v] of Object.entries(HEADERS)) r.headers.set(k, v); return r;
  },
};
