// Light, dark or the device's own setting. The choice stays in this browser only; nothing is sent anywhere.
(() => {
  const root = document.documentElement, names = { auto: "Automatic", light: "Light", dark: "Dark" }, order = ["auto", "light", "dark"];
  let pick = "auto"; try { pick = localStorage.getItem("theme") || "auto"; } catch {}
  const apply = () => { if (pick === "auto") delete root.dataset.theme; else root.dataset.theme = pick; };
  apply();
  addEventListener("DOMContentLoaded", () => {
    for (const b of document.querySelectorAll("button.theme")) {
      const show = () => { b.textContent = names[pick]; b.setAttribute("aria-label", `Appearance: ${names[pick]}. Change`); b.dataset.pick = pick; };
      show();
      b.addEventListener("click", () => {
        pick = order[(order.indexOf(pick) + 1) % order.length]; apply(); show();
        try { pick === "auto" ? localStorage.removeItem("theme") : localStorage.setItem("theme", pick); } catch {}
      });
    }
  });
})();
