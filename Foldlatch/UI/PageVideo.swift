import Foundation
import WebKit

/// Follows the video playing on a page, from a world of its own that the page can't read or call.
@MainActor @Observable final class PageVideo: NSObject, WKScriptMessageHandler {
    struct State: Equatable {
        var src = "", now = 0.0, length = 0.0, playing = false, muted = false, rate = 1.0, lang = "", agent = ""
        init() {}
        init?(_ m: [String: Any]) {
            func n(_ k: String) -> Double { let v = (m[k] as? NSNumber)?.doubleValue ?? 0; return v.isFinite ? max(0, v) : 0 }
            guard let s = m["src"] as? String else { return nil }
            src = String(s.prefix(4000)); now = min(n("t"), 1_000_000); length = min(n("d"), 1_000_000); playing = m["p"] as? Bool ?? false; muted = m["m"] as? Bool ?? false
            rate = min(max(n("r"), 0.25), 4); lang = String((m["l"] as? String ?? "").prefix(20)); agent = String((m["a"] as? String ?? "").unicodeScalars.filter { $0.value >= 0x20 && $0.value < 0x7f }.prefix(400).map(Character.init))
        }
    }
    private(set) var state: State?
    /// Raised when the person taps the page's own full-screen button.
    var wantsPlayer = false
    @ObservationIgnored var heard: (([Float], Double, Double) -> Void)?
    @ObservationIgnored var cue: ((Double, Double, String, String) -> Void)?
    @ObservationIgnored private weak var web: WKWebView?
    @ObservationIgnored private var frame: WKFrameInfo?
    static let world = WKContentWorld.world(name: "foldlatch-video")

    func attach(_ w: WKWebView) {
        detach(); web = w
        let c = w.configuration.userContentController
        c.add(Relay(self), contentWorld: Self.world, name: "film")
        // Nothing is ever added to the page's own world: a site could find it there and know this is Foldlatch.
        c.addUserScript(WKUserScript(source: Self.script, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: Self.world))
    }
    func detach() {
        if let c = web?.configuration.userContentController { c.removeScriptMessageHandler(forName: "film", contentWorld: Self.world) }
        web = nil; lost()
    }
    func lost() { state = nil; frame = nil; wantsPlayer = false; heard = nil; cue = nil; }
    private final class Relay: NSObject, WKScriptMessageHandler {
        weak var to: PageVideo?; init(_ t: PageVideo) { to = t }
        func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) { to?.userContentController(c, didReceive: m) }
    }

    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        // Videos inside another site's frame are left to the page: only the page itself is followed.
        guard m.webView === web, web != nil, m.frameInfo.isMainFrame, let b = m.body as? [String: Any], let kind = b["k"] as? String else { return }
        // Only the frame playing the video has a say about it.
        if kind != "play", kind != "full" { guard let f = frame, f.isMainFrame == m.frameInfo.isMainFrame, f.securityOrigin.host == m.frameInfo.securityOrigin.host else { return } }
        if kind == "play", state != nil, heard != nil || cue != nil { return }
        switch kind {
        case "play", "full":
            guard let s = State(b) else { return }; state = s; frame = m.frameInfo
            if kind == "full" { wantsPlayer = true }
        case "tick":
            guard state != nil, let s = State(b) else { return }; state = s
        case "pcm":
            guard let d = b["d"] as? String, d.count < 200_000, let data = Data(base64Encoded: d), let rate = (b["r"] as? NSNumber)?.doubleValue, (8000...96000).contains(rate) else { return }
            heard?(Self.samples(data), rate, (b["t"] as? NSNumber)?.doubleValue ?? 0)
        case "cue":
            guard let t = b["x"] as? String, let s = (b["s"] as? NSNumber)?.doubleValue, let e = (b["e"] as? NSNumber)?.doubleValue, s.isFinite, e.isFinite else { return }
            cue?(s, e, String(t.prefix(500)), String((b["l"] as? String ?? "").prefix(20)))
        case "gone": lost()
        default: break
        }
    }
    /// Little-endian 16-bit samples, as the page sends them.
    nonisolated static func samples(_ d: Data) -> [Float] {
        var out = [Float](); out.reserveCapacity(d.count / 2)
        d.withUnsafeBytes { r in
            var i = 0; while i + 1 < r.count { out.append(Float(Int16(bitPattern: UInt16(r[i]) | UInt16(r[i + 1]) << 8)) / 32768); i += 2 }
        }
        return out
    }

    @discardableResult func call(_ what: String, _ value: Double = 0) async -> Any? {
        guard let web, let frame else { return nil }
        return try? await web.callAsyncJavaScript("return globalThis.film ? globalThis.film(what, value) : null", arguments: ["what": what, "value": value], in: frame, contentWorld: Self.world)
    }
    @ObservationIgnored private var sending: Task<Void, Never>?
    /// Sent in the order asked, so a pause never overtakes the play before it.
    func send(_ what: String, _ value: Double = 0) {
        let before = sending
        sending = Task { [weak self] in await before?.value; await self?.call(what, value) }
    }
    /// Stops the page's sound from outside it, for when the page is too busy to listen.
    func silence() { web?.pauseAllMediaPlayback() }
    func settled() async { await sending?.value }

    static let script = #"""
    (() => {
      if (globalThis.film) return;
      const post = o => { try { window.webkit.messageHandlers.film.postMessage(o); } catch {} };
      let v = null, timer = 0, saved = [], controls = null, tap = null, listening = false, cues = null, owned = false, seen = new Set(), top = window === window.top;
      const snap = k => ({ k, src: v.currentSrc || v.src || "", t: v.currentTime || 0, d: isFinite(v.duration) ? v.duration : 0, p: !v.paused && !v.ended, m: v.muted, r: v.playbackRate || 1, l: v.getAttribute("lang") || document.documentElement.lang || "", a: navigator.userAgent });
      const follow = x => {
        if (!(x instanceof HTMLVideoElement) || !x.isConnected) return false;
        const r = x.getBoundingClientRect();
        if (r.width < 120 || r.height < 70 || (x.muted && x.loop && !x.controls)) return false;
        if (v !== x) { if (timer) return false; v = x; }
        return true;
      };
      // Videos start in the page; full screen is the player's.
      const inline = x => { if (x instanceof HTMLVideoElement && !x.hasAttribute("playsinline")) x.setAttribute("playsinline", ""); };
      document.addEventListener("loadstart", e => inline(e.target), true);
      document.addEventListener("play", e => {
        // While the player shows the file itself, the page's copy stays quiet even if the page starts it again.
        if (owned && e.target === v) { v.pause(); return; }
        inline(e.target); if (follow(e.target) && !timer) post(snap("play")); }, true);
      document.addEventListener("pause", e => { if (e.target === v && !timer) post(snap("tick")); }, true);
      document.addEventListener("emptied", e => { if (e.target === v && !timer) { v = null; post({ k: "gone" }); } }, true);
      document.addEventListener("webkitbeginfullscreen", e => {
        // Only the real thing, which needs the person's tap. A page can make up an event, but not a trusted one.
        if (!e.isTrusted || !top || (!timer && !follow(e.target))) return;
        // Leave the system player once it has finished opening, then open ours.
        const x = e.target; let tries = 0;
        const leave = () => {
          try { x.webkitExitFullscreen(); } catch {}
          if (x.webkitDisplayingFullscreen && tries++ < 20) { setTimeout(leave, 100); return; }
          if (v === x && !timer) post(snap("full"));
        };
        setTimeout(leave, 50);
      }, true);
      document.addEventListener("fullscreenchange", e => {
        if (!e.isTrusted) return;
        const f = document.fullscreenElement; if (!f || !top) return;
        const x = f instanceof HTMLVideoElement ? f : f.querySelector("video");
        if (!x) return;
        if (timer) { document.exitFullscreen().catch(() => {}); return; }
        if (!follow(x)) return;
        document.exitFullscreen().catch(() => {}).then(() => { if (v === x) post(snap("full")); });
      });
      window.addEventListener("pagehide", () => { if (v) post({ k: "gone" }); });
      // Only what is changed is put back, so the page's own changes made meanwhile stay.
      const style = (el, rules) => {
        const was = el.getAttribute("style"), ks = [];
        for (const [k, val] of Object.entries(rules)) { ks.push([k, el.style.getPropertyValue(k), el.style.getPropertyPriority(k)]); el.style.setProperty(k, val, "important"); }
        saved.push([el, ks, was, el.getAttribute("style")]);
      };
      const fill = () => {
        if (!top || saved.length) return;
        // In the top layer the video sits above the whole page, whatever the page's own layout does around it.
        if (typeof v.showPopover === "function" && !v.hasAttribute("popover")) {
          v.setAttribute("popover", "manual");
          try { v.showPopover(); lifted = true; } catch { v.removeAttribute("popover"); }
        }
        if (!lifted) for (let p = v.parentElement || v.parentNode?.host; p; p = p.parentElement || p.parentNode?.host) style(p, { transform: "none", filter: "none", contain: "none", perspective: "none", "will-change": "auto", opacity: "1", "z-index": "2147483647", "backdrop-filter": "none", "clip-path": "none", "container-type": "normal", translate: "none", scale: "none", rotate: "none", "mix-blend-mode": "normal", mask: "none", overflow: "visible" });
        style(v, { display: "block", position: "fixed", left: "0", top: "0", right: "0", bottom: "0", translate: "none", scale: "none", rotate: "none", width: "100%", height: "100%", "min-width": "0", "min-height": "0", "max-width": "none", "max-height": "none", "box-sizing": "border-box", border: "0", "border-radius": "0", margin: "0", padding: "0", transform: "none", "object-fit": "contain", "object-position": "center", "aspect-ratio": "auto", overflow: "hidden", filter: "none", "clip-path": "none", background: "#000", "z-index": "2147483647", opacity: "1", visibility: "visible" });
        // Nothing of the page around it shows.
        style(document.documentElement, { overflow: "hidden", background: "#000", visibility: "hidden" });
        if (document.body) style(document.body, { visibility: "hidden", background: "#000" });
        if (lifted) for (let p = v.parentElement || v.parentNode?.host; p && p !== document.body; p = p.parentElement || p.parentNode?.host) style(p, { visibility: "hidden" });
        // Under the notch and the home bar too.
        let m = document.querySelector('meta[name="viewport"]');
        if (m) { viewport = [m, m.getAttribute("content") || ""]; m.setAttribute("content", (viewport[1].replace(/,?\s*viewport-fit\s*=\s*\w+/i, "") + ",viewport-fit=cover").replace(/^,/, "")); }
        controls = v.controls; v.controls = false;
      };
      let lifted = false, viewport = null;
      const unfill = () => {
        if (viewport) { viewport[0].setAttribute("content", viewport[1]); viewport = null; }
        if (lifted) { lifted = false; try { v.hidePopover(); } catch {} v.removeAttribute("popover"); }
        for (const [el, ks, was, set] of saved.reverse()) {
          if (el.getAttribute("style") === set) was === null ? el.removeAttribute("style") : el.setAttribute("style", was);
          else { for (const [k] of ks) el.style.removeProperty(k); for (const [k, val, pri] of ks) if (val) el.style.setProperty(k, val, pri); }
        }
        saved = []; if (controls !== null) { v.controls = controls; controls = null; } };
      const hear = async words => {
        if (listening) return "pcm";
        const C = window.AudioContext || window.webkitAudioContext;
        const src = v.currentSrc || v.src || "";
        let same = src.startsWith("blob:") || src.startsWith("data:") || !!v.crossOrigin;
        try { same = same || new URL(src).origin === location.origin; } catch {}
        if (!words && C && same && !v.mediaKeys) try {
          if (!tap || tap.v !== v) {
            // The video's sound can only be taken over once, so only when the takeover will really play.
            const c = new C(); c.resume().catch(() => {});
            for (let i = 0; i < 10 && c.state !== "running"; i++) await new Promise(r => setTimeout(r, 50));
            if (c.state !== "running" || !v || !timer) { c.close().catch(() => {}); throw 0; }
            const x = v, s = c.createMediaElementSource(x), g = c.createGain(), p = c.createScriptProcessor(4096, 1, 1), z = c.createGain(); z.gain.value = 0;
            s.connect(g); g.connect(c.destination); s.connect(p); p.connect(z); z.connect(c.destination);
            p.onaudioprocess = e => {
              if (!listening || v !== x || x.paused) return;
              const f = e.inputBuffer.getChannelData(0), step = Math.max(1, Math.round(c.sampleRate / 16000)), n = Math.floor(f.length / step), b = new Uint8Array(n * 2);
              for (let i = 0; i < n; i++) { let a = 0; for (let j = 0; j < step; j++) a += f[i * step + j]; const q = Math.max(-1, Math.min(1, a / step)) * 32767 | 0; b[i * 2] = q & 255; b[i * 2 + 1] = (q >> 8) & 255; }
              let s2 = ""; for (let i = 0; i < b.length; i++) s2 += String.fromCharCode(b[i]);
              post({ k: "pcm", d: btoa(s2), r: c.sampleRate / step, t: v.currentTime });
            };
            tap = { v, c, g };
          }
          tap.c.resume().catch(() => {}); listening = true; sound(); return "pcm";
        } catch {}
        if (!v || !timer) return "";
        const t = [...(v.textTracks || [])].find(t => (t.kind === "captions" || t.kind === "subtitles") && /^(en|hi|zh|ja)/i.test(t.language || ""));
        if (t) {
          cues = { t, was: t.mode }; if (t.mode === "disabled") t.mode = "hidden";
          // Captions a little ahead of the picture, so their translation is ready when they come up.
          const read = () => {
            const at = v.currentTime;
            for (const c of t.cues || []) {
              if (c.endTime < at) continue; if (c.startTime > at + 15) break;
              const id = c.startTime + c.text; if (seen.has(id)) continue; seen.add(id);
              post({ k: "cue", s: c.startTime, e: c.endTime, x: String(c.text || ""), l: t.language || "" });
            }
          };
          cues.read = read; return "cues";
        }
        return "";
      };
      // The language the site itself found spoken, from its own automatic captions.
      const guess = () => {
        try {
          for (const s of document.querySelectorAll("script")) {
            const x = s.textContent || ""; if (!x.includes("captionTracks") || !x.includes("\"asr\"")) continue;
            const id = new URL(location.href).searchParams.get("v"); if (id && !x.includes("\"videoId\":\"" + id + "\"")) continue;
            const m = /"languageCode":"([\w-]+)"[^{}]*?"kind":"asr"|"kind":"asr"[^{}]*?"languageCode":"([\w-]+)"/.exec(x);
            if (m) return m[1] || m[2] || "";
          }
        } catch {}
        return "";
      };
      let quietNow = false, level = 1;
      // Muting the element would silence what is heard too, so while listening the volume after the tap is lowered instead.
      const sound = () => {
        if (tap && tap.v === v) { v.muted = false; tap.g.gain.value = quietNow ? 0 : (listening ? level : 1); }
        else v.muted = quietNow || level < 1;
      };
      const hush = () => { listening = false; level = 1; if (cues) { clearInterval(cues.i); cues.t.mode = cues.was; cues = null; } seen.clear(); if (v && timer) sound(); };
      const hold = () => {
        if (!timer || !saved.length) return;
        if (lifted && !v.matches(":popover-open")) { try { if (!v.hasAttribute("popover")) v.setAttribute("popover", "manual"); v.showPopover(); } catch {} }
        const r = v.getBoundingClientRect();
        if (Math.abs(r.width - innerWidth) > 2 || Math.abs(r.height - innerHeight) > 2 || Math.abs(r.left) > 2 || Math.abs(r.top) > 2) {
          for (const [k, val] of Object.entries({ position: "fixed", left: "0", top: "0", right: "0", bottom: "0", width: innerWidth + "px", height: innerHeight + "px", margin: "0", transform: "none" })) v.style.setProperty(k, val, "important");
        }
      };
      window.addEventListener("resize", () => { if (timer && saved.length) { v.style.setProperty("width", "100%", "important"); v.style.setProperty("height", "100%", "important"); setTimeout(hold, 50); } });
      const tick = () => { if (!v || !v.isConnected) { clearInterval(timer); timer = 0; hush(); if (v) unfill(); v = null; post({ k: "gone" }); return; } hold(); post(snap("tick")); };
      const board = () => {
        const id = new URL(location.href).searchParams.get("v"); if (!id) return "";
        for (const s of document.querySelectorAll("script")) {
          const x = s.textContent || ""; const m = /"playerStoryboardSpecRenderer":\{"spec":"([^"]{0,20000})"/.exec(x);
          if (m && m[1].includes("/sb/" + id + "/")) return m[1].replace(/\\u0026/g, "&");
        }
        return "";
      };
      let twin = null;
      const dropTwin = () => { if (twin) { twin.removeAttribute("src"); twin.load(); twin = null; } };
      const still = async at => {
        const src = v.currentSrc || v.src || "";
        if (!/^(https:|data:)/.test(src) || v.mediaKeys) return "";
        if (!twin || twin.dataset.s !== src.slice(0, 200) + src.length) {
          dropTwin(); twin = document.createElement("video"); twin.muted = true; twin.preload = "auto"; twin.setAttribute("playsinline", "");
          if (/^https:/.test(src) && new URL(src).origin !== location.origin) twin.crossOrigin = "anonymous";
          twin.src = src; twin.dataset.s = src.slice(0, 200) + src.length;
        }
        const t = twin;
        const wait = (e, ms) => new Promise(r => { const f = () => { clearTimeout(k); t.removeEventListener(e, f); r(true); }; const k = setTimeout(() => { t.removeEventListener(e, f); r(false); }, ms); t.addEventListener(e, f); });
        if (t.readyState < 1 && !(await wait("loadedmetadata", 3000))) return "";
        const done = wait("seeked", 2000); t.fastSeek ? t.fastSeek(at) : (t.currentTime = at);
        if (Math.abs(t.currentTime - at) > 0.01 || t.seeking) await done;
        if (!t.videoWidth) return "";
        try { const c = document.createElement("canvas"); c.width = 240; c.height = Math.max(1, Math.round(240 * t.videoHeight / t.videoWidth)); c.getContext("2d").drawImage(t, 0, 0, c.width, c.height); return c.toDataURL("image/jpeg", 0.6); } catch { return ""; }
      };
      globalThis.film = (what, n) => {
        if (!v || !v.isConnected) return null;
        switch (what) {
          case "open": if (!timer) { quietNow = v.muted; level = 1; } fill(); // fall through
          case "take": owned = false; clearInterval(timer); timer = setInterval(tick, 250); return snap("tick");
          case "look": return snap("tick");
          case "board": return board();
          case "still": return still(n);
          case "own": owned = true; v.pause(); return true;
          case "close": owned = false; dropTwin(); hush();
            // The page gets its own sound back: its mute button has to be what decides again.
            if (tap && tap.v === v) { tap.g.gain.value = 1; v.muted = quietNow; }
            clearInterval(timer); timer = 0; unfill(); return true;
          case "play": v.play().catch(() => {}); break;
          case "pause": v.pause(); break;
          case "seek": if (isFinite(v.duration)) { v.currentTime = Math.max(0, Math.min(v.duration, n)); seen.clear(); } break;
          case "tongue": return cues ? cues.t.language || "" : guess();
          case "listen": if (cues && !cues.i) { cues.read(); cues.i = setInterval(cues.read, 500); } return true;
          case "mute": quietNow = !!n; sound(); break;
          case "level": level = n; sound(); break;
          case "rate": v.playbackRate = n; break;
          case "hear": return hear(false);
          case "words": hush(); return hear(true);
          case "hush": hush(); seen.clear(); return true;
        }
        tick(); return true;
      };
    })();
    """#
}
