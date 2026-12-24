// Films load and play only while they're on screen. Nothing here talks to anyone else.
const still = matchMedia("(prefers-reduced-motion: reduce)");
const see = new IntersectionObserver(es => es.forEach(({ target: v, isIntersecting: on }) => { if (!on) return v.pause(); if (!v.src) v.src = v.dataset.src; if (still.matches) v.controls = true; else v.play().catch(() => { v.controls = true; }); }), { threshold: .25 });
document.querySelectorAll("video[data-src]").forEach(v => see.observe(v));
document.querySelectorAll(".tabs").forEach(tabs => {
  const all = [...tabs.children], pages = tabs.nextElementSibling;
  const show = (t, focus) => { all.forEach(b => { b.setAttribute("aria-selected", b === t); b.tabIndex = b === t ? 0 : -1; }); pages.setAttribute("aria-labelledby", t.id); [...pages.children].forEach(p => { p.hidden = p.dataset.p !== t.dataset.f; const v = p.querySelector("video"); if (p.hidden) v.pause(); else v.currentTime = 0; }); if (focus) t.focus(); t.scrollIntoView({ block: "nearest", inline: "nearest" }); };
  tabs.addEventListener("click", e => { const t = e.target.closest("button"); if (t) show(t); });
  // A link such as /#link opens on that film, so an email can point straight at the right one.
  const asked = all.find(b => b.dataset.f === location.hash.slice(1));
  if (asked) { show(asked); tabs.closest("section")?.scrollIntoView(); }
  tabs.addEventListener("keydown", e => { const i = all.indexOf(document.activeElement), n = { ArrowRight: i + 1, ArrowLeft: i - 1, Home: 0, End: all.length - 1 }[e.key]; if (n === undefined || i < 0) return; e.preventDefault(); show(all[(n + all.length) % all.length], true); });
});
