// Films load and play only while they're on screen. Nothing here talks to anyone else.
const still = matchMedia("(prefers-reduced-motion: reduce)");
// In dark mode a film recorded in the app's dark mode is shown, where there is one.
const sky = matchMedia("(prefers-color-scheme: dark)");
const dark = () => { const t = document.documentElement.dataset.theme; return t ? t === "dark" : sky.matches; };
const films = [...document.querySelectorAll("video[data-src]")];
const dress = v => { const base = v.dataset.dark && dark() ? v.dataset.dark : v.dataset.src.slice(0, -4); if (v.dataset.shown === base) return; v.dataset.shown = base; v.poster = base + ".jpg"; if (v.getAttribute("src")) { const on = !v.paused; v.src = base + ".mp4"; if (on) v.play().catch(() => {}); } };
films.forEach(dress); sky.addEventListener("change", () => films.forEach(dress));
new MutationObserver(() => films.forEach(dress)).observe(document.documentElement, { attributes: true, attributeFilter: ["data-theme"] });
const see = new IntersectionObserver(es => es.forEach(({ target: v, isIntersecting: on }) => { if (!on) return v.pause(); if (!v.getAttribute("src")) v.src = v.dataset.shown + ".mp4"; if (still.matches) v.controls = true; else v.play().catch(() => { v.controls = true; }); }), { threshold: .25 });
films.forEach(v => see.observe(v));
document.querySelectorAll(".tabs").forEach(tabs => {
  const all = [...tabs.children], pages = tabs.nextElementSibling;
  const show = (t, focus) => { all.forEach(b => { b.setAttribute("aria-selected", b === t); b.tabIndex = b === t ? 0 : -1; }); pages.setAttribute("aria-labelledby", t.id); [...pages.children].forEach(p => { p.hidden = p.dataset.p !== t.dataset.f; const v = p.querySelector("video"); if (p.hidden) v.pause(); else v.currentTime = 0; }); if (focus) t.focus(); t.scrollIntoView({ block: "nearest", inline: "nearest" }); };
  tabs.addEventListener("click", e => { const t = e.target.closest("button"); if (t) show(t); });
  // A link such as /#link opens on that film, so an email can point straight at the right one.
  const asked = all.find(b => b.dataset.f === location.hash.slice(1));
  if (asked) { show(asked); tabs.closest("section")?.scrollIntoView(); }
  tabs.addEventListener("keydown", e => { const i = all.indexOf(document.activeElement), n = { ArrowRight: i + 1, ArrowLeft: i - 1, Home: 0, End: all.length - 1 }[e.key]; if (n === undefined || i < 0) return; e.preventDefault(); show(all[(n + all.length) % all.length], true); });
});
