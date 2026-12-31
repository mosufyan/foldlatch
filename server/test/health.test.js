// The health page an outside monitor looks at, and the check that runs after a deploy.
import test from "node:test"; import assert from "node:assert/strict"; import { register } from "node:module";
register("data:text/javascript," + encodeURIComponent(`export async function resolve(s, c, n) { return s === "cloudflare:workers" ? { url: "data:text/javascript,export class DurableObject { constructor(ctx, env) { this.ctx = ctx; this.env = env; } }", shortCircuit: true } : n(s, c); }`));
const { default: worker, MeterObject } = await import("../src/worker.js"), { HEADERS, SITE_HEADERS } = await import("../src/http.js"), { isLive, sent, turnedAway, visit } = await import("../../scripts/ci/live-check.mjs");
const env = more => { const asked = { meter: 0, files: 0 }, m = new MeterObject({ storage: { get: async () => { asked.meter++; } } }, {}); return { asked, SECRET: "local-only-secret-that-is-long-enough-0123", MAIL_KEY: "test", METERS: { idFromName: n => n, get: () => m }, SEALED: { head: async () => { asked.files++; return null; } }, ...more }; };
const ask = (e, method = "GET") => worker.fetch(new Request("https://x.test/health", { method }), e);

test("health says ok, or only that something isn't, and remembers it for a minute", async t => {
  let at = Date.now(); t.mock.method(Date, "now", () => at); t.mock.method(console, "error", () => {}); const later = () => { at += 61e3; };
  const e = env(); let r = await ask(e); assert.equal(r.status, 200); assert.equal(await r.text(), "foldlatch ok"); assert.equal(r.headers.get("cache-control"), "no-store, no-transform"); assert.equal(r.headers.get("content-security-policy"), HEADERS["Content-Security-Policy"]);
  for (let n = 0; n < 50; n++) await ask(e); assert.deepEqual(e.asked, { meter: 1, files: 1 }, "asking often costs nothing");
  r = await ask(e, "HEAD"); assert.equal(r.status, 200); assert.equal(await r.text(), "");
  const broken = { files: { SEALED: { head: async () => { throw new Error("bucket foldlatch-sealed"); } } }, storage: { METERS: { idFromName: n => n, get: () => ({ ready: async () => { throw new Error("down"); } }) } }, secret: { SECRET: "short" }, mail: { MAIL_KEY: undefined } };
  for (const [name, b] of Object.entries(broken)) { later(); r = await ask(env(b)); assert.equal(r.status, 503, name); assert.equal(await r.text(), "unavailable", "never says which part"); }
  later(); assert.equal((await ask(env())).status, 200, "well again after a minute");
});
test("a part that never answers counts as down", async t => {
  const at = Date.now() + 1e9; t.mock.method(Date, "now", () => at); t.mock.method(console, "error", () => {}); t.mock.timers.enable({ apis: ["setTimeout"] });
  const r = ask(env({ SEALED: { head: () => new Promise(() => {}) } })); await new Promise(setImmediate); t.mock.timers.tick(5001); assert.equal((await r).status, 503);
});

const answer = (status, headers, body = "") => new Response(body, { status, headers }), page = () => answer(200, SITE_HEADERS);
const site = changes => async url => { const p = new URL(url).pathname; return (changes[p] ?? changes.all ?? (p === "/health" ? () => answer(200, HEADERS, "foldlatch ok") : p === "/wrangler.jsonc" ? () => answer(404, HEADERS) : page))(); };
const challenge = () => answer(403, { server: "cloudflare", "cf-mitigated": "challenge", "content-security-policy": "default-src 'none'; script-src 'nonce-x'" });
test("the deploy check knows which version it sent and whether everyone gets it", () => {
  assert.equal(sent('{"type":"wrangler-session"}\n{"type":"deploy","version_id":"a"}\n'), "a"); assert.equal(sent('{"type":"wrangler-session"}\n'), null); assert.equal(sent(""), null);
  const v = (version_id, percentage) => ({ version_id, percentage });
  assert.ok(isLive({ versions: [v("a", 100)] }, "a")); assert.ok(!isLive({ versions: [v("old", 100)] }, "a")); assert.ok(!isLive({ versions: [v("a", 50), v("old", 50)] }, "a")); assert.ok(!isLive(null, "a")); assert.ok(!isLive({ versions: [v(null, 100)] }, null));
});
test("being turned away as a bot is told apart from a broken site", async () => {
  assert.deepEqual(await visit(site({})), { wrong: [], blocked: [] });
  let r = await visit(site({ all: challenge })); assert.deepEqual(r.wrong, []); assert.equal(r.blocked.length, 7); assert.ok(r.blocked[0].includes("403, challenge"));
  assert.ok(!turnedAway(answer(403, { ...SITE_HEADERS, server: "cloudflare" })), "a 403 of our own is a fault"); assert.ok(!turnedAway(answer(500, { server: "cloudflare" }))); assert.ok(!turnedAway(answer(403, {})));
  for (const [path, bad] of [["/", () => answer(500, { server: "cloudflare" })], ["/privacy", () => answer(404, SITE_HEADERS)], ["/security", () => answer(200, { ...SITE_HEADERS, "Content-Security-Policy": "default-src *" })], ["/terms", () => { throw new TypeError("network"); }], ["/health", () => answer(503, HEADERS, "unavailable")], ["/wrangler.jsonc", page]]) { r = await visit(site({ [path]: bad })); assert.ok(r.wrong.some(w => w.startsWith(path + ":")), path); }
});
