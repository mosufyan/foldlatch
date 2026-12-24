"use strict";
const $ = id => document.getElementById(id), DAY = 86400e3, iso = t => new Date(t).toISOString().slice(0, 10);
const nice = s => new Date(s + "T00:00:00Z").toLocaleDateString(undefined, { day: "numeric", month: "long", year: "numeric", timeZone: "UTC" });
const make = (tag, text, more = {}) => { const e = document.createElement(tag); if (text != null) e.textContent = text; Object.assign(e, more); return e; };
const u8 = s => Uint8Array.from(atob(s.replaceAll("-", "+").replaceAll("_", "/")), c => c.charCodeAt(0)), s64 = b => btoa(String.fromCharCode(...new Uint8Array(b))).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
let state, draft;
const say = (t, good = false) => { $("say").textContent = t; $("say").className = good ? "good" : ""; };
async function api(path, body) {
  const r = await fetch("/api/" + path, body === undefined ? {} : { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) }).catch(() => { throw new Error("You're offline. Nothing was changed."); }), o = await r.json().catch(() => ({}));
  if (r.status === 401 && path !== "state") door(); if (!r.ok) throw Object.assign(new Error(o.error ?? "Something went wrong."), { status: r.status }); return o;
}
async function use({ challenge, host }) { // show the passkey you have
  const c = await navigator.credentials.get({ publicKey: { challenge: u8(challenge), rpId: host, userVerification: "required", timeout: 240000 } });
  return { id: c.id, client: s64(c.response.clientDataJSON), auth: s64(c.response.authenticatorData), sig: s64(c.response.signature) };
}
async function create({ challenge, host }, name) {
  const c = await navigator.credentials.create({ publicKey: { challenge: u8(challenge), rp: { id: host, name: "Foldlatch owner" }, user: { id: crypto.getRandomValues(new Uint8Array(16)), name, displayName: name }, pubKeyCredParams: [{ type: "public-key", alg: -7 }], authenticatorSelection: { residentKey: "required", userVerification: "required" }, attestation: "none", timeout: 240000 } });
  return { id: c.id, client: s64(c.response.clientDataJSON), auth: s64(c.response.getAuthenticatorData()), key: s64(c.response.getPublicKey()) };
}
const act = (button, work) => async e => { e?.preventDefault?.(); if (button.disabled) return; button.disabled = true; say(""); try { await work(); } catch (x) { say(x.name === "NotAllowedError" ? "The passkey was cancelled. Nothing was changed." : x.message); } finally { button.disabled = false; if (state) changes(); } };
const door = () => { state = draft = null; $("door").hidden = false; $("room").hidden = $("out").hidden = true; };
const enter = async () => show(await api("state"));

function show(s) { state = s; draft = structuredClone(s.current.plan); $("door").hidden = true; $("room").hidden = $("out").hidden = false; $("note").value = ""; $("when").value ||= iso(s.now); $("always").replaceChildren(...s.always.map(t => make("li", t))); past(); keys(); sales(); render(); }
function render() {
  $("live").checked = draft.live; $("free").value = draft.freeItems; const body = $("perks").tBodies[0]; body.replaceChildren();
  for (const [k, info] of Object.entries(state.perks)) {
    const x = draft.perks[k], row = body.insertRow(); row.dataset.perk = k;
    const a = row.insertCell(); a.append(make("b", info.name), make("small", info.why));
    const pick = make("select"); pick.setAttribute("aria-label", `Plan for ${info.name}`); for (const [v, t] of [["free", "Free"], ["until", "Free until a date"], ["plus", "Plus now"]]) pick.append(make("option", t, { value: v })); pick.value = x.plan === "free" ? "free" : x.from > iso(state.now) ? "until" : "plus"; row.insertCell().append(pick);
    pick.onchange = () => { draft.perks[k] = pick.value === "free" ? { plan: "free" } : { plan: "plus", from: iso(pick.value === "plus" ? state.now : state.now + 180 * DAY), keep: true }; render(); body.querySelector(`[data-perk="${k}"] select`).focus(); };
    const d = row.insertCell(), e = row.insertCell();
    if (x.plan === "plus") {
      const when = make("input", null, { type: "date", value: x.from }); when.setAttribute("aria-label", `${info.name} is in Plus from`); when.onchange = () => { if (when.value) { x.from = when.value; render(); } }; d.append(when);
      const keep = make("input", null, { type: "checkbox", checked: x.keep }), l = make("label", null, { className: "check" }); keep.onchange = () => { x.keep = keep.checked; render(); }; l.append(keep, make("span", "Keep it if they had the app before that date")); e.append(l);
    } else { d.textContent = "Stays free"; e.textContent = "Nothing changes"; }
  }
  see(); changes();
}
const paid = (p, k, day) => p.live && p.perks[k].plan === "plus" && p.perks[k].from <= day;
function see() {
  const day = $("when").value || iso(state.now), today = iso(state.now), list = (title, joined) => { const d = make("div"), u = make("ul"); d.append(make("h3", title), u); for (const [k, i] of Object.entries(state.perks)) { const x = draft.perks[k], p = paid(draft, k, day) && !(x.keep && joined < x.from); u.append(make("li", k === "items" && p ? `${i.name} (free up to ${draft.freeItems.toLocaleString()})` : i.name, { className: p ? "is-plus" : "is-free" })); } return d; };
  $("see").replaceChildren(list(`Someone who installs on ${nice(day)}`, day), list(`Someone who installed on ${nice(today)}`, today));
}
const words = (p, k) => p.perks[k].plan === "free" ? "free" : `in Plus from ${nice(p.perks[k].from)}${p.perks[k].keep ? ", early users keep it" : ", for everyone"}`;
function diff(a, b) { const o = []; if (a.live !== b.live) o.push(b.live ? "Plus goes on sale" : "Plus comes off sale, and everything becomes free"); if (a.freeItems !== b.freeItems) o.push(`Free items: ${a.freeItems.toLocaleString()} becomes ${b.freeItems.toLocaleString()}`); for (const k of Object.keys(state.perks)) if (words(a, k) !== words(b, k)) o.push(`${state.perks[k].name}: ${words(b, k)}`); return o; }
function changes() { const o = diff(state.current.plan, draft); $("changes").replaceChildren(...(o.length ? o : ["No changes yet."]).map(t => make("li", t))); $("publish").disabled = $("undo").disabled = !o.length; for (const r of $("perks").tBodies[0].rows) r.className = words(state.current.plan, r.dataset.perk) !== words(draft, r.dataset.perk) ? "changed" : ""; }
function past() { $("past").replaceChildren(...state.history.map((h, i) => { const l = make("li"), before = state.history[i + 1]; l.append(make("b", h.at ? `${new Date(h.at).toLocaleString()} by ${h.by}` : h.note)); if (before) l.append(make("small", diff(before.plan, h.plan).join(". ") || "No changes")); if (h.at && h.note) l.append(make("small", h.note)); return l; })); }
function keys() { $("keys").replaceChildren(...state.keys.map(k => { const l = make("li"), b = make("button", "Remove", { className: "quiet" }), s = make("span"); s.append(make("b", k.name), make("small", `Last used ${new Date(k.last).toLocaleString()}`)); b.setAttribute("aria-label", `Remove ${k.name}`); b.disabled = state.keys.length < 2; b.onclick = act(b, async () => { if (!confirm(`Remove ${k.name}? It won't be able to sign in. Every device will be signed out.`)) return; await api("keys/dropped", { answer: await use(await api("keys/drop", { id: k.id })) }); door(); say(`${k.name} was removed. Sign in again.`, true); }); l.append(s, b); return l; })); }
function sales() {
  const box = $("sales"); $("fresh").hidden = !state.connected; if (!state.connected) return box.replaceChildren(make("p", "App Store Connect isn’t connected yet. The steps are in docs/LAUNCH.md.")); if (!state.sales) return box.replaceChildren(make("p", "Press Update to read the first reports."));
  const days = Object.entries(state.sales.days), sum = n => { const from = iso(state.sales.read - n * DAY), o = { downloads: 0, sold: {}, proceeds: {} }; for (const [d, v] of days) if (d >= from) { o.downloads += v.downloads; for (const g of ["sold", "proceeds"]) for (const [k, x] of Object.entries(v[g])) o[g][k] = (o[g][k] ?? 0) + x; } return o; }, w = sum(7), m = sum(30), t = make("table"), h = t.createTHead().insertRow(), b = t.createTBody();
  for (const x of ["", "Last 7 days", "Last 30 days"]) h.append(make("th", x, { scope: "col" })); const line = (n, a, c) => { const r = b.insertRow(); for (const x of [n, a, c]) r.insertCell().textContent = x; }, amount = (v, c) => { try { return new Intl.NumberFormat(undefined, { style: "currency", currency: c }).format(v); } catch { return `${v} ${c}`; } };
  line("Downloads", w.downloads.toLocaleString(), m.downloads.toLocaleString()); for (const k of Object.keys(m.sold)) line({ monthly: "Plus, monthly", yearly: "Plus, yearly", lifetime: "Plus, pay once" }[k.split(".").at(-1)] ?? k, (w.sold[k] ?? 0).toLocaleString(), m.sold[k].toLocaleString()); for (const k of Object.keys(m.proceeds)) line(`Your share in ${k}`, amount(w.proceeds[k] ?? 0, k), amount(m.proceeds[k], k));
  box.replaceChildren(t, make("p", `Read ${new Date(state.sales.read).toLocaleString()}. Apple’s figures are about a day behind.`, { className: "small" }));
}
$("live").onchange = e => { draft.live = e.target.checked; render(); }; $("free").onchange = e => { const n = Math.round(Number(e.target.value)); if (n >= 50 && n <= 100000) draft.freeItems = n; render(); }; $("when").onchange = see; $("undo").onclick = () => { draft = structuredClone(state.current.plan); say(""); render(); };
$("suggest").onclick = () => { const now = iso(state.now), later = iso(state.now + 180 * DAY); draft.live = true; draft.freeItems = Math.max(250, state.current.plan.freeItems); for (const k of Object.keys(state.perks)) if (state.current.plan.perks[k].plan === "free") draft.perks[k] = { plan: "plus", from: !state.launched && ["items", "autoBackup", "spaceSaver"].includes(k) ? now : later, keep: true }; render(); say("Suggested plan filled in. Nothing is published until you use your passkey.", true); };
$("in").onclick = act($("in"), async () => { await api("signin/finish", { answer: await use(await api("signin/start", {})) }); await enter(); });
$("setup").onsubmit = act($("setup").querySelector("button"), async () => { const code = $("code").value.trim(), name = $("device").value.trim(); await api("setup/finish", { code, name, answer: await create(await api("setup/start", { code }), name) }); $("code").value = ""; await enter(); });
$("more").onsubmit = act($("more").querySelector("button"), async () => { const name = $("newname").value.trim(), next = await api("keys/allow", { answer: await use(await api("keys/start", {})) }); const s = await api("keys/finish", { name, answer: await create(next, name) }), d = draft; show(s); draft = d; render(); $("newname").value = ""; say(`${name} can now sign in.`, true); });
$("publish").onclick = act($("publish"), async () => { const q = await api("publish/start", { plan: draft, note: $("note").value }); show(await api("publish/finish", { answer: await use(q) })); say("Published. Phones will pick it up within about a day.", true); });
$("fresh").onclick = act($("fresh"), async () => { state.sales = await api("sales", {}); sales(); });
$("out").onclick = act($("out"), async () => { await api("signout", {}); door(); });
enter().catch(() => door());
