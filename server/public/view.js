"use strict";
(() => {
  const $ = id => document.getElementById(id), { keys, part, unpack, unb64 } = globalThis.openShare;
  const id = location.pathname.split("/")[2] ?? "", mark = location.hash.slice(1), locked = mark.startsWith("p.");
  // Taken out of the address bar, so it doesn't stay in history or show over someone's shoulder.
  history.replaceState(null, "", location.pathname);
  let secret, email = "", k, got, session, named, parts = [];
  const name = () => btoa(String.fromCharCode(...crypto.getRandomValues(new Uint8Array(32)))).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
  const show = step => { for (const s of ["ask", "code", "password", "busy", "shown", "over"]) $(s).hidden = s !== step; $(step).querySelector("input,h1")?.focus(); };
  const say = t => { $("say").textContent = t; };
  const el = (tag, text, cls) => { const e = document.createElement(tag); if (text != null) e.textContent = text; if (cls) e.className = cls; return e; };
  const over = t => { $("why").textContent = t; say(""); show("over"); };
  const why = { gone: "This link has ended, was stopped by the person who sent it, or isn’t complete. Ask them for a new one.", wait: "Too many tries. Wait a while and try again.", code: "That code isn’t right, or it’s out of date. After five tries you need a new one.", email: "Check the email address.", session: "This page has been open too long. Open the link again for a new code." };
  async function call(path, body, token) {
    let r; try { r = await fetch(`/api/shares/${id}${path}`, { method: body ? "POST" : "GET", headers: { ...(body ? { "Content-Type": "application/json" } : {}), ...(token ? { Authorization: `Bearer ${token}` } : {}) }, body: body && JSON.stringify(body), cache: "no-store", credentials: "omit" }); }
    catch { throw new Error("You seem to be offline. Try again."); }
    if (r.ok) return r;
    const e = (await r.json().catch(() => ({}))).error; if (e === "gone") over(why.gone); throw new Error(why[e] ?? "Something went wrong. Try again.");
  }
  const form = (name, work) => $(name).querySelector("form").addEventListener("submit", async e => { e.preventDefault(); const b = e.target.querySelector("button"); b.disabled = true; say(""); try { await work(); } catch (x) { say(x.message); } b.disabled = false; });

  async function start() {
    try { secret = unb64(locked ? mark.slice(2) : mark); } catch { secret = new Uint8Array(); }
    if (!/^[\w-]{22}$/.test(id) || secret.length !== 32) return over("Part of this link is missing. Copy the whole link from the message, or ask for a new one.");
    k = await keys(secret, id, ""); show("ask");
  }
  form("ask", async () => { email = $("email").value.trim(); await call("/code", { access: k.access, email }); session = named = undefined; parts = []; $("to").textContent = email; show("code"); });
  $("again").addEventListener("click", () => { say(""); show("ask"); });
  form("code", async () => {
    // A link that opens once is used up by the code, so a dropped connection must carry on, never start again.
    // The page names its own visit, so if the answer is lost the same button asks for the same one.
    session ??= await (await call("/open", { access: k.access, email, code: $("digits").value, session: named ??= name() })).json(); show("busy"); const o = session;
    while (parts.length < o.parts) { $("bar").value = parts.length / o.parts; parts.push(await piece(parts.length, o.session)); }
    got = { parts, once: o.once }; if (locked) show("password"); else await reveal(k);
  });
  async function piece(n, token) {
    for (let tries = 1; ; tries++) {
      try { return new Uint8Array(await (await call(`/parts/${n}`, null, token)).arrayBuffer()); }
      catch (e) { if (e.message === why.session) { session = named = undefined; parts = []; } if (e.message === why.session || !$("over").hidden) throw e; if (tries >= 5) { show("code"); throw new Error("The connection dropped. Press the button again to carry on. You don’t need a new code."); } await new Promise(r => setTimeout(r, tries * 1000)); }
    }
  }
  form("password", async () => { let with_ = await keys(secret, id, $("words").value); try { await reveal(with_); } catch { throw new Error("That password doesn’t open it. Ask the person who sent the link."); } });

  async function reveal(key) {
    const c = got.parts.length, open = []; for (let n = 0; n < c; n++) open.push(new Uint8Array(await part(key.content, id, n, c, got.parts[n], key.commit)));
    const all = new Uint8Array(open.reduce((a, b) => a + b.length, 0)); let at = 0; for (const o of open) { all.set(o, at); at += o.length; }
    const m = unpack(all), list = $("list"); list.replaceChildren(); $("from").textContent = m.from ? `${m.from} shared this with you` : "Shared with you";
    $("once").hidden = !got.once;
    for (const f of m.files) {
      // Only types that can't run code are ever shown in the page. Everything else is a plain download.
      const image = ["image/jpeg", "image/png"].includes(f.type), video = f.type === "video/mp4", url = URL.createObjectURL(new Blob([f.bytes], { type: image || video ? f.type : "application/octet-stream" }));
      const card = el("figure"), name = String(f.name).slice(0, 120);
      if (image) { const i = el("img"); i.src = url; i.alt = name; card.append(i); } else if (video) { const v = el("video"); v.src = url; v.controls = true; v.playsInline = true; card.append(v); }
      const cap = el("figcaption", name), a = el("a", "Save"); a.href = url; a.download = name; cap.append(a); card.append(cap); list.append(card);
    }
    for (const r of m.records ?? []) {
      const card = el("section", null, "record"); card.append(el("h2", String(r.title)));
      for (const f of r.fields ?? []) {
        const row = el("div", null, "row"), v = el(f.long ? "pre" : "code", f.secret ? "••••••••" : String(f.value)); row.append(el("span", String(f.name)), v);
        if (f.secret) { const b = el("button", "Show"); b.addEventListener("click", () => { const h = b.textContent === "Show"; v.textContent = h ? String(f.value) : "••••••••"; b.textContent = h ? "Hide" : "Show"; }); row.append(b); }
        const copy = el("button", "Copy"); copy.addEventListener("click", async () => { try { await navigator.clipboard.writeText(String(f.value)); copy.textContent = "Copied"; } catch { copy.textContent = "Couldn’t copy"; } setTimeout(() => copy.textContent = "Copy", 2000); }); row.append(copy); card.append(row);
      }
      list.append(card);
    }
    show("shown");
  }
  start();
})();
