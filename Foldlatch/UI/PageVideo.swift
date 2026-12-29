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
            src = String(s.prefix(4000)); now = n("t"); length = n("d"); playing = m["p"] as? Bool ?? false; muted = m["m"] as? Bool ?? false
            rate = min(max(n("r"), 0.25), 4); lang = String((m["l"] as? String ?? "").prefix(20)); agent = String((m["a"] as? String ?? "").prefix(400))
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
        c.addUserScript(WKUserScript(source: Self.script, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: Self.world))
    }
    func detach() {
        if let c = web?.configuration.userContentController { c.removeScriptMessageHandler(forName: "film", contentWorld: Self.world) }
        web = nil; lost()
    }
    func lost() { state = nil; frame = nil; wantsPlayer = false; heard = nil; cue = nil }
    private final class Relay: NSObject, WKScriptMessageHandler {
        weak var to: PageVideo?; init(_ t: PageVideo) { to = t }
        func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) { to?.userContentController(c, didReceive: m) }
    }

    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        guard m.webView === web, web != nil, let b = m.body as? [String: Any], let kind = b["k"] as? String else { return }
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
    func send(_ what: String, _ value: Double = 0) { Task { await call(what, value) } }

    static let script = #"""
    (() => {
      if (globalThis.film) return;
      const post = o => { try { window.webkit.messageHandlers.film.postMessage(o); } catch {} };
      let v = null, timer = 0, saved = [], controls = null, tap = null, listening = false, cues = null, seen = new Set(), top = window === window.top;
      const snap = k => ({ k, src: v.currentSrc || v.src || "", t: v.currentTime || 0, d: isFinite(v.duration) ? v.duration : 0, p: !v.paused && !v.ended, m: v.muted, r: v.playbackRate || 1, l: v.getAttribute("lang") || document.documentElement.lang || "", a: navigator.userAgent });
      const follow = x => {
        if (!(x instanceof HTMLVideoElement)) return false;
        const r = x.getBoundingClientRect();
        if (r.width < 120 || r.height < 70 || (x.muted && x.loop && !x.controls)) return false;
        if (v !== x) { if (timer) return false; v = x; }
        return true;
      };
      document.addEventListener("play", e => { if (follow(e.target)) post(snap("play")); }, true);
      document.addEventListener("webkitbeginfullscreen", e => {
        if (!top || !follow(e.target)) return;
        const x = e.target; setTimeout(() => { try { x.webkitExitFullscreen(); } catch {} post(snap("full")); }, 50);
      }, true);
      document.addEventListener("fullscreenchange", () => {
        const f = document.fullscreenElement; if (!f || !top) return;
        const x = f instanceof HTMLVideoElement ? f : f.querySelector("video");
        if (!x || !follow(x)) return;
        document.exitFullscreen().catch(() => {}); post(snap("full"));
      });
      window.addEventListener("pagehide", () => { if (v) post({ k: "gone" }); });
      const style = (el, rules) => { saved.push([el, el.getAttribute("style")]); for (const [k, val] of Object.entries(rules)) el.style.setProperty(k, val, "important"); };
      const fill = () => {
        if (!top || saved.length) return;
        for (let p = v.parentElement; p; p = p.parentElement) style(p, { transform: "none", filter: "none", contain: "none", perspective: "none", "will-change": "auto", opacity: "1", "z-index": "2147483647", "backdrop-filter": "none", "clip-path": "none" });
        style(v, { position: "fixed", inset: "0", left: "0", top: "0", width: "100vw", height: "100vh", "max-width": "none", "max-height": "none", margin: "0", padding: "0", transform: "none", "object-fit": "contain", background: "#000", "z-index": "2147483647", opacity: "1", visibility: "visible" });
        controls = v.controls; v.controls = false;
      };
      const unfill = () => { for (const [el, s] of saved.reverse()) s === null ? el.removeAttribute("style") : el.setAttribute("style", s); saved = []; if (controls !== null) { v.controls = controls; controls = null; } };
      const hear = words => {
        if (listening) return "pcm";
        const C = window.AudioContext || window.webkitAudioContext;
        const src = v.currentSrc || v.src || "";
        let same = src.startsWith("blob:") || src.startsWith("data:") || !!v.crossOrigin;
        try { same = same || new URL(src).origin === location.origin; } catch {}
        if (!words && C && same && !v.mediaKeys) try {
          if (!tap || tap.v !== v) {
            const c = new C(), s = c.createMediaElementSource(v), g = c.createGain(), p = c.createScriptProcessor(4096, 1, 1), z = c.createGain(); z.gain.value = 0;
            s.connect(g); g.connect(c.destination); s.connect(p); p.connect(z); z.connect(c.destination);
            p.onaudioprocess = e => {
              if (!listening || v.paused) return;
              const f = e.inputBuffer.getChannelData(0), step = Math.max(1, Math.round(c.sampleRate / 16000)), n = Math.floor(f.length / step), b = new Uint8Array(n * 2);
              for (let i = 0; i < n; i++) { let a = 0; for (let j = 0; j < step; j++) a += f[i * step + j]; const q = Math.max(-1, Math.min(1, a / step)) * 32767 | 0; b[i * 2] = q & 255; b[i * 2 + 1] = (q >> 8) & 255; }
              let s2 = ""; for (let i = 0; i < b.length; i++) s2 += String.fromCharCode(b[i]);
              post({ k: "pcm", d: btoa(s2), r: c.sampleRate / step, t: v.currentTime });
            };
            tap = { v, c, g };
          }
          tap.c.resume(); listening = true; return "pcm";
        } catch {}
        const t = [...(v.textTracks || [])].find(t => (t.kind === "captions" || t.kind === "subtitles") && /^(en|hi)/i.test(t.language || ""));
        if (t) {
          cues = { t, was: t.mode, muted: v.muted }; if (t.mode === "disabled") t.mode = "hidden";
          cues.f = () => { for (const c of t.activeCues || []) { const id = c.startTime + c.text; if (seen.has(id)) continue; seen.add(id); post({ k: "cue", s: c.startTime, e: c.endTime, x: String(c.text || ""), l: t.language || "" }); } };
          t.addEventListener("cuechange", cues.f); return "cues";
        }
        return "";
      };
      const hush = () => { listening = false; if (tap) tap.g.gain.value = 1; if (cues) { cues.t.removeEventListener("cuechange", cues.f); cues.t.mode = cues.was; if (cues.lowered) v.muted = cues.muted; cues = null; } seen.clear(); };
      const tick = () => { if (!v || !v.isConnected) { clearInterval(timer); timer = 0; hush(); saved = []; v = null; post({ k: "gone" }); return; } post(snap("tick")); };
      globalThis.film = (what, n) => {
        if (!v || !v.isConnected) return null;
        switch (what) {
          case "open": fill(); // fall through
          case "take": clearInterval(timer); timer = setInterval(tick, 250); return snap("tick");
          case "close": clearInterval(timer); timer = 0; hush(); unfill(); return true;
          case "play": v.play().catch(() => {}); break;
          case "pause": v.pause(); break;
          case "seek": if (isFinite(v.duration)) v.currentTime = Math.max(0, Math.min(v.duration, n)); break;
          case "mute": if (tap && tap.v === v && listening) tap.g.gain.value = n ? 0 : (cues ? 1 : tap.level ?? 1); else v.muted = !!n; break;
          case "level": if (tap && tap.v === v && listening) { tap.level = n; tap.g.gain.value = n; } else if (cues) { cues.lowered = n < 1; v.muted = n < 1 ? true : cues.muted; } break;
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
