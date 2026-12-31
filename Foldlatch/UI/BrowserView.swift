import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// Keeps cookies and history in memory only. Downloads go to the vault, not to Photos or Files.
/// Every visit asks WebKit for its strictest page mode, an encrypted connection and no tracking.
@MainActor @Observable final class Browser: NSObject, WKNavigationDelegate, WKDownloadDelegate, WKUIDelegate {
    private(set) var web: WKWebView
    /// Turns off the riskier parts of web pages, as iOS Lockdown Mode does. Some sites need it eased.
    var strict = true { didSet { if started, strict != oldValue { web.reload() } } }
    var stopped: (url: URL, why: [Finding])?
    var unencrypted: URL?
    /// The quick cover has to look like any browser, so it shows no warnings of ours.
    @ObservationIgnored let guarded: Bool
    @ObservationIgnored private var trusted: Set<String> = []
    @ObservationIgnored private var plain: Set<String> = []
    @ObservationIgnored private var asked: URL?
    /// The last address loaded without its tracking tags. A site that puts them back is let through, or it would load for ever.
    @ObservationIgnored private var cleaned: URL?
    @ObservationIgnored private var shielded = false
    /// What the address field holds. Unless someone is typing in it, that is always the page on screen, never one still on its way.
    var address = ""
    /// The page on screen. A page that has only been asked for isn't it: the old one is still showing, and could pretend to be the new one.
    private(set) var committed: URL?
    /// A page has arrived in this visit. Until then the empty page, which is always white, stays out of sight.
    private(set) var arrived = false
    /// The site someone asked for by typing, until it is on screen.
    private(set) var opening: String?
    @ObservationIgnored var typing = false { didSet { if !typing { showAddress() } } }
    /// The load this app itself asked for last. Until it is on screen, WebKit already gives its address.
    @ObservationIgnored private var heading: WKNavigation?
    @ObservationIgnored private var watching: [NSKeyValueObservation] = []
    var loading = false
    var canBack = false
    var canForward = false
    var started = false
    var message: String? { didSet { if message == nil, oldValue != nil { calm = .now + 0.7 } } }
    /// Puts a finished download in the vault. It must hold on to nothing of the screen: that kept the page, and the open vault, alive after both were closed.
    @ObservationIgnored var save: ((URL, String) async throws -> Void)?
    var saved = 0
    /// The download being fetched, by name.
    private(set) var fetching: String?
    /// The largest file taken from the web, so one page can't fill the phone.
    static let most: Int64 = 300_000_000
    @ObservationIgnored private var active: [ObjectIdentifier: WKDownload] = [:]
    /// A file the page wants to hand over. Nothing is fetched until the person says so.
    struct Offer: Identifiable { let id = UUID(); let name: String, size: Int64?, site: String }
    private(set) var offer: Offer?
    @ObservationIgnored private var offered: CheckedContinuation<Bool, Never>?
    /// After a no, the page has to wait for a tap before it can ask again.
    @ObservationIgnored private var refused = false
    /// A page's own question, shown with the site's name so it can't pass for one of ours.
    struct Dialog: Identifiable { enum Kind { case tell, ask, type }; let id = UUID(); let kind: Kind, site: String, text: String }
    private(set) var dialog: Dialog?
    var reply = ""
    @ObservationIgnored private var answered: CheckedContinuation<String?, Never>?
    /// Sites whose questions are no longer shown.
    @ObservationIgnored private var hushed: Set<String> = []
    /// Whether a question could be seen. Off screen, or under something else, a page gets no for an answer.
    @ObservationIgnored var onScreen = false
    /// One alert has to be gone before iOS shows the next.
    @ObservationIgnored private var calm = Date.distantPast
    @ObservationIgnored private let touch = Touch()
    var looking = false
    @ObservationIgnored private var targets: [ObjectIdentifier: (URL, String)] = [:]
    @ObservationIgnored private var waiting: [ObjectIdentifier: (limit: Int64, done: CheckedContinuation<(URL, String)?, Never>)] = [:]
    /// A page can leave the size out, or lie about it, so what actually arrives is counted too.
    @ObservationIgnored private var counting: [ObjectIdentifier: NSKeyValueObservation] = [:]
    let video = PageVideo()
    var player: BrowserPlayer?
    #if DEBUG
    /// The one made last, for the test that nothing holds on to it.
    static weak var latest: Browser?
    #endif
    init(guarded: Bool = true) {
        self.guarded = guarded; web = Self.fresh(); super.init(); attach()
        #if DEBUG
        Self.latest = self
        #endif
    }
    func openPlayer() {
        guard player == nil, guarded, let s = video.state else { return }
        let p = BrowserPlayer(video, s); p.autoplay = video.wantsPlayer; player = p
        video.wantsPlayer = false
        p.talk.reopen = { [weak self] c in self?.reopen(c) ?? false }
        if let c = asking { asking = nil; p.talk.choice = c }
        web.endEditing(true)
        // Edge to edge while the page shows the video.
        let sv = web.scrollView
        inset = (sv.contentInsetAdjustmentBehavior, sv.contentInset, web.underPageBackgroundColor, web.minimumViewportInset, web.maximumViewportInset)
        sv.contentInsetAdjustmentBehavior = .never; sv.contentInset = .zero; web.obscuredContentInsets = .zero
        web.isOpaque = false; web.backgroundColor = .black; sv.backgroundColor = .black
        web.setMinimumViewportInset(.zero, maximumViewportInset: .zero); web.underPageBackgroundColor = .black
        sv.setZoomScale(sv.minimumZoomScale, animated: false); sv.isScrollEnabled = false
        web.allowsBackForwardNavigationGestures = false
        let w = web; Task { await p.open(in: w) }
    }
    @ObservationIgnored private var inset: (UIScrollView.ContentInsetAdjustmentBehavior, UIEdgeInsets, UIColor?, UIEdgeInsets, UIEdgeInsets)?
    /// A translation chosen on a page that streams, waiting for the page to be open again.
    @ObservationIgnored private var asking: TalkChoice?
    var reopening = false
    @ObservationIgnored private var back: (url: URL, at: Double, length: Double)?
    private func reopen(_ c: TalkChoice) -> Bool {
        guard guarded, let u = committed, let h = u.host(), let s = video.state else { return false }
        let site = LinkCheck.site(h.lowercased()); guard video.hearing != site else { return false }
        // Not from inside the player's own work, which closing it ends.
        Task {
            closePlayer(); asking = c; back = (u, s.now, s.length); reopening = true; video.hear(site); web.reload()
        }
        return true
    }
    private func carryOn() {
        guard reopening, let b = back else { return }; back = nil
        let w = web
        Task {
            let found = await video.resume(at: b.at, length: b.length)
            guard w === web, reopening else { return }; reopening = false
            for _ in 0..<20 where found && video.state == nil { try? await Task.sleep(for: .milliseconds(100)) }
            if found, video.state != nil, player == nil { openPlayer(); player?.autoplay = true } else if player == nil { message = "The page is ready. Play the video, then tap Video player to hear it translated." }
        }
    }
    func closePlayer() {
        guard let p = player else { return }
        p.close(); player = nil
        if let i = inset { web.scrollView.contentInsetAdjustmentBehavior = i.0; web.scrollView.contentInset = i.1; web.underPageBackgroundColor = nil; web.setMinimumViewportInset(i.3, maximumViewportInset: i.4) }
        inset = nil; web.scrollView.isScrollEnabled = true
        web.isOpaque = true; web.backgroundColor = nil; web.scrollView.backgroundColor = nil
        web.allowsBackForwardNavigationGestures = true
    }
    private static func fresh() -> WKWebView {
        let c = WKWebViewConfiguration(); c.websiteDataStore = .nonPersistent(); c.writingToolsBehavior = .none; c.upgradeKnownHostsToHTTPS = true
        c.preferences.isFraudulentWebsiteWarningEnabled = true; c.preferences.javaScriptCanOpenWindowsAutomatically = false; c.allowsAirPlayForMediaPlayback = false; c.dataDetectorTypes = []
        // Videos play in the page, and the site's full-screen button opens the player's own. Nothing plays until it's tapped.
        // No picture in picture: a floating video would stay on screen after the vault locks.
        c.allowsInlineMediaPlayback = true; c.mediaTypesRequiringUserActionForPlayback = .all; c.allowsPictureInPictureMediaPlayback = false; c.preferences.isElementFullscreenEnabled = true
        return WKWebView(frame: .zero, configuration: c)
    }
    private func attach() {
        web.navigationDelegate = self; web.uiDelegate = self; web.allowsBackForwardNavigationGestures = true; web.allowsLinkPreview = false; shielded = false; if guarded { video.attach(web) }
        touch.hit = { [weak self] in self?.touched() }; touch.join(web)
        // Many sites change page without loading one, which only shows here.
        let look: @Sendable () -> Void = { [weak self] in Task { @MainActor in self?.sync() } }
        watching = [web.observe(\.url) { _, _ in look() }, web.observe(\.canGoBack) { _, _ in look() }, web.observe(\.canGoForward) { _, _ in look() }, web.observe(\.isLoading) { _, _ in look() }]
    }
    /// The person tapped the page.
    func touched() { refused = false }
    /// Tells a real tap from one a page makes up, without getting in its way.
    private final class Touch: NSObject, UIGestureRecognizerDelegate {
        var hit: () -> Void = {}
        func join(_ v: UIView) { let g = UITapGestureRecognizer(target: self, action: #selector(tapped)); g.cancelsTouchesInView = false; g.delaysTouchesEnded = false; g.delegate = self; v.addGestureRecognizer(g) }
        @objc private func tapped() { hit() }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool { true }
    }
    #if DEBUG
    func show(test page: String) { started = true; web.loadHTMLString(page, baseURL: URL(string: "https://www.example.com/")) }
    #endif
    /// Throws away this visit: cookies, history, open page, unfinished downloads and anything sites stored.
    func forget() {
        settle(); stopDownloads(); watching = []; heading = nil; committed = nil; arrived = false; opening = nil; hushed = []; refused = false; looking = false
        closePlayer(); video.detach(); asking = nil; back = nil; reopening = false
        web.stopLoading(); web.navigationDelegate = nil; web.uiDelegate = nil; web.loadHTMLString("", baseURL: nil)
        web = Self.fresh(); attach(); address = ""; typing = false; started = false; loading = false; canBack = false; canForward = false; stopped = nil; unencrypted = nil; asked = nil; cleaned = nil; trusted = []; plain = []; strict = true
    }
    /// Answers no to whatever is being asked, so neither the page nor a download is left waiting.
    func settle() { decide(false); answer(nil) }
    private func stopDownloads() { for d in Array(active.values) { d.delegate = nil; stop(d) } }
    isolated deinit { stopDownloads() }
    @discardableResult private func load(_ r: URLRequest) -> WKNavigation? { heading = web.load(r); return heading }
    func stepBack() { heading = web.goBack() }
    func stepForward() { heading = web.goForward() }
    /// Blocking has to be in place before the first page loads, or not at all.
    private func open(_ u: URL) {
        started = true; stopped = nil; unencrypted = nil; let w = web
        Task {
            if !shielded { do { let l = try await WebShield.load(); guard w === web else { return }; w.configuration.userContentController.add(l); shielded = true } catch { guard w === web else { return }; opening = nil; message = "Tracker blocking couldn’t start, so nothing was opened."; return } }
            guard w === web else { return }; load(URLRequest(url: u))
        }
    }
    func go() {
        let t = address.trimmingCharacters(in: .whitespaces); guard !t.isEmpty else { return }
        var u: URL?
        if !t.contains(" "), t.contains(".") { u = URL(string: t.contains("://") ? t : "https://\(t)") }
        if u == nil || !["http", "https"].contains(u!.scheme?.lowercased() ?? "") { var c = URLComponents(string: "https://duckduckgo.com/")!; c.queryItems = [.init(name: "q", value: t)]; u = c.url }
        if let u { refused = false; hushed = []; opening = LinkCheck.shownLetters((u.host() ?? "").lowercased()); open(u) }
    }
    func openAnyway() { if let s = stopped { trusted.insert(s.url.host() ?? ""); open(s.url) } else if let u = unencrypted { plain.insert(u.host() ?? ""); open(u) } }
    func turnBack() { stopped = nil; unencrypted = nil; if committed == nil { forget() } else { sync() } }
    /// A photo or video on the open page that can be saved.
    struct Found: Identifiable, Hashable, Sendable { var id: URL { url }; let url: URL; let video: Bool; let poster: URL?; let seconds: Double; var height = 0
        /// Smaller copies of the same photo, tried in turn when a larger one turns out not to be a picture.
        var others: [URL] = [] }
    /// Large pictures, and videos that are plain files. Streams cut into pieces, as most video sites use, can't be saved.
    /// A page still loading is given time, so nothing is called missing that just hasn't arrived.
    func media(within seconds: Double = 20) async -> [Found] {
        let w = web, end = Date.now + seconds; var last = -1
        while true {
            let f = Self.found(in: (try? await w.evaluateJavaScript(Self.mediaScript)) as? [[Any]] ?? [])
            guard w === web, !Task.isCancelled else { return [] }
            if !w.isLoading || (!f.isEmpty && f.count == last) || Date.now > end { return f }
            last = f.count; try? await Task.sleep(for: .milliseconds(700))
        }
    }
    /// Run in the page. Kept apart so tests can run it on a page of their own.
    static let mediaScript = """
        (() => { const ok = x => typeof x === "string" && /^https?:/i.test(x), seen = new Set(), out = [];
          // A page shows a copy sized for the screen. Look for the largest it offers: every size listed, the "zoom" or "full" copy galleries keep, or a picture the photo links to.
          const abs = x => { try { return new URL(x.trim(), location.href).href; } catch { return null; } };
          const sizes = (set, base) => (set || "").split(/,\\s+(?=\\S)/).filter(c => c.trim()).map(c => { const [u, d] = c.trim().split(/\\s+/); const n = parseFloat(d) || 1; return [abs(u), /w$/i.test(d || "") ? n : n * base]; }).filter(c => ok(c[0]));
          const big = /[.](jpe?g|png|webp|avif|heic|heif|gif)([?#]|$)/i;
          for (const i of document.images) {
            const shown = i.currentSrc || i.src, c = [], own = i.naturalWidth || i.width || 0;
            for (const set of [i.srcset, i.dataset.srcset, ...[...(i.closest("picture")?.querySelectorAll("source") ?? [])].flatMap(s => [s.srcset, s.dataset.srcset])]) c.push(...sizes(set, own || 300));
            for (const k of ["zoomImage", "zoomSrc", "large", "largeSrc", "full", "fullSrc", "original", "hiRes", "hires", "highres", "src", "lazySrc"]) { const u = i.dataset[k] && abs(i.dataset[k]); if (ok(u)) c.push([u, /src|lazy/i.test(k) ? 1500 : 5000]); }
            const a = i.closest("a[href]"); if (a && big.test(a.href) && ok(a.href) && !/:|%3a/i.test(new URL(a.href).pathname)) c.push([a.href, 6000]); // "File:Falls.jpg" is a page about the photo
            if (ok(shown)) c.push([shown, Math.max(i.naturalWidth, 1)]);
            const plain = i.getAttribute("src") && abs(i.getAttribute("src")); if (ok(plain) && plain !== shown) c.push([plain, Math.max(own, 1) - 0.5]);
            // Some pages say how big the original is. Wikipedia's thumbnails can be asked for in larger standard sizes, up to that.
            const full = parseInt(i.dataset.fileWidth || i.dataset.origWidth || i.dataset.fullWidth || 0) || 0;
            const t = /^(.*\\/thumb\\/.+\\/)\\d+px-([^\\/?#]+)/.exec(plain || shown || "");
            if (t && full) { const b = [1920, 1280, 960, 500].find(x => x <= full); if (b) c.push([t[1] + b + "px-" + t[2], b]); }
            if (!c.length) continue;
            c.sort((x, y) => y[1] - x[1]); const best = c[0][0], wide = Math.max(i.naturalWidth, c[0][1]), rest = [...new Set(c.slice(1).map(x => x[0]))].slice(0, 4);
            // Icons and buttons stay out, even when a sharper copy of them exists.
            const tiny = own && own < 200 && c[0][1] < 400 && full < 400;
            if (!tiny && wide >= 200 && !seen.has(best)) { seen.add(best); out.push([best, 0, "", 0, 0, rest]); }
          }
          // Pages that load photos as you scroll keep them in placeholders until then, like Wikipedia's.
          for (const p of document.querySelectorAll("[data-src]:not(img), [data-srcset]:not(img)")) {
            const w = parseInt(p.dataset.width || p.getAttribute("width") || 0) || 0, c = sizes(p.dataset.srcset, w || 300);
            const u = p.dataset.src && abs(p.dataset.src); if (ok(u) && big.test(u)) c.push([u, w || 300]);
            if (!c.length || (w && w < 200)) continue;
            c.sort((x, y) => y[1] - x[1]); const best = c[0][0];
            if (!seen.has(best)) { seen.add(best); out.push([best, 0, "", 0, 0, [...new Set(c.slice(1).map(x => x[0]))].slice(0, 4)]); }
          }
          for (const v of document.querySelectorAll("video")) { const q = s => Math.max(...[s.getAttribute("size"), s.getAttribute("res"), s.dataset.res, s.dataset.quality, s.getAttribute("label"), s.getAttribute("title")].map(x => parseInt(/(\\d{3,4})/.exec(x || "")?.[1] || 0)), parseInt(/(\\d{3,4})p/i.exec(s.src)?.[1] || 0)); const srcs = [...v.querySelectorAll("source")].filter(s => ok(s.src)).sort((a, b) => q(b) - q(a)).map(s => s.src); const u = [...srcs.slice(0, 1).filter(() => srcs.length > 1), v.currentSrc, v.src, ...srcs, v.dataset.src && abs(v.dataset.src)].find(x => ok(x) && !/[.]m3u8|[.]mpd/i.test(x)); if (u && !seen.has(u)) { seen.add(u); const h = v.videoHeight || Math.max(0, ...[...v.querySelectorAll("source")].filter(s => s.src === u).map(q)); out.push([u, 1, ok(v.poster) ? v.poster : "", isFinite(v.duration) ? v.duration : 0, h]); } }
          return out.slice(0, 120); })()
        """
    static func found(in rows: [[Any]]) -> [Found] {
        return rows.compactMap { r in guard r.count >= 4, let s = r[0] as? String, let u = URL(string: s) else { return nil }; return Found(url: u, video: (r[1] as? Int ?? 0) == 1, poster: (r[2] as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) }, seconds: r[3] as? Double ?? 0, height: r.count > 4 ? (r[4] as? Int ?? 0) : 0, others: r.count > 5 ? ((r[5] as? [String]) ?? []).compactMap(URL.init(string:)).filter { $0 != u } : []) }
    }
    /// Fetches through this page's own private connection, into a folder only Foldlatch can open while the phone is unlocked.
    /// Anything larger than `limit` is refused before it downloads. The caller deletes the folder. Stops when its task is cancelled.
    func grab(_ u: URL, limit: Int64) async -> (URL, String)? {
        guard !Task.isCancelled else { return nil }
        let w = web, ticket = Ticket()
        let got = await withTaskCancellationHandler {
            await withCheckedContinuation { (k: CheckedContinuation<(URL, String)?, Never>) in
                w.startDownload(using: URLRequest(url: u)) { [weak self] d in
                    guard let self, w === self.web, !ticket.over else { d.cancel { _ in }; k.resume(returning: nil); return }
                    ticket.d = d; self.take(d); self.waiting[ObjectIdentifier(d)] = (limit, k)
                }
            }
        } onCancel: { Task { @MainActor [weak self] in ticket.over = true; if let d = ticket.d { self?.stop(d) } } }
        if Task.isCancelled, let got { try? FileManager.default.removeItem(at: got.0.deletingLastPathComponent()); return nil }
        return got
    }
    @MainActor private final class Ticket { var d: WKDownload?, over = false; nonisolated init() {} }
    private func take(_ d: WKDownload) { d.delegate = self; active[ObjectIdentifier(d)] = d }
    private static func sameSite(_ a: URL, _ b: URL) -> Bool { a.scheme == b.scheme && a.host() == b.host() && a.port == b.port }
    private func sync() {
        loading = web.isLoading; canBack = web.canGoBack; canForward = web.canGoForward
        // Until a page is on screen WebKit may already give the next one's address. Only a move within the same site is taken from here.
        if let u = web.url, let c = committed, Self.sameSite(u, c), u != c { committed = u }
        showAddress()
    }
    private func showAddress() { if !typing, let c = committed, address != c.absoluteString { address = c.absoluteString } }
    /// `n` came to nothing.
    private func gone(_ n: WKNavigation?) { if heading == nil || heading === n { heading = nil; opening = nil }; sync() }
    func webView(_ w: WKWebView, didStartProvisionalNavigation n: WKNavigation!) { sync() }
    func webView(_ w: WKWebView, didCommit n: WKNavigation!) {
        closePlayer(); video.lost(); arrived = true
        // With a later load already asked for, WebKit gives that one's address, so the history says which page this is.
        if heading == nil || heading === n { committed = w.url; heading = nil; opening = nil } else { committed = w.backForwardList.currentItem?.url; if committed == nil, !typing { address = "" } }
        sync()
    }
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) { sync(); carryOn() }
    func webViewWebContentProcessDidTerminate(_ w: WKWebView) { settle(); closePlayer(); video.lost(); sync() }
    func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { gone(n) }
    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) {
        reopening = false; back = nil; gone(n); let e = e as NSError; guard e.code != NSURLErrorCancelled, stopped == nil else { return }
        // Asked for an unencrypted page: WebKit tried the encrypted one first, and it wasn't there.
        if let u = asked, u.scheme?.lowercased() == "http", !plain.contains(u.host() ?? ""), e.code != NSURLErrorNotConnectedToInternet { asked = nil; unencrypted = u; return }
        if e.domain == NSURLErrorDomain { message = [NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasBadDate, NSURLErrorServerCertificateHasUnknownRoot, NSURLErrorServerCertificateNotYetValid, NSURLErrorSecureConnectionFailed].contains(e.code) ? "This site couldn’t prove who it is, so the page was not opened. Someone may be interfering with the connection." : e.localizedDescription }
    }
    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, preferences p: WKWebpagePreferences) async -> (WKNavigationActionPolicy, WKWebpagePreferences) {
        let u = a.request.url, host = u?.host() ?? "", site = ["http", "https"].contains(u?.scheme?.lowercased() ?? "")
        // Only ever switched on. Setting it to false, even when it's already off, makes iOS stop the app unless Apple has approved it as a browser.
        // It also leaves Lockdown Mode alone for people who turned that on for their whole phone.
        if strict && guarded { p.isLockdownModeEnabled = true; if #available(iOS 26.4, *) { p.securityRestrictionMode = .lockdown } }
        else if #available(iOS 26.4, *), !p.isLockdownModeEnabled { p.securityRestrictionMode = .maximizeCompatibility }
        p.preferredHTTPSNavigationPolicy = plain.contains(host) ? .keepAsRequested : .errorOnFailure
        if #available(iOS 27.0, *) { p.globalPrivacyControlEnabled = true }
        if a.targetFrame?.isMainFrame == true, site, let u, !a.shouldPerformDownload {
            asked = u
            // Any other site goes back to having nothing added.
            if let h = video.hearing, LinkCheck.site(host.lowercased()) != h { video.hear(nil); asking = nil; back = nil; reopening = false }
            if guarded, !trusted.contains(host) { let why = LinkCheck.findings(u).filter { $0.level == .danger }; if !why.isEmpty { heading = nil; opening = nil; stopped = (u, why); return (.cancel, p) } }
            if a.request.httpMethod ?? "GET" == "GET", a.navigationType == .linkActivated || a.navigationType == .other {
                if let c = WebShield.cleaned(u), c != cleaned { cleaned = c; load(URLRequest(url: c)); return (.cancel, p) }
                // iOS may hand a tapped link to an installed app, which would remember it. A page loaded by us never leaves.
                if a.navigationType == .linkActivated, host != committed?.host() { load(URLRequest(url: u)); return (.cancel, p) }
            }
        }
        if a.shouldPerformDownload { return (.download, p) }
        return (site || ["about", "blob", "data"].contains(u?.scheme?.lowercased() ?? "") ? .allow : .cancel, p)
    }
    /// Pages never get the camera, microphone or motion sensors, and aren't even able to ask.
    func webView(_ w: WKWebView, requestMediaCapturePermissionFor o: WKSecurityOrigin, initiatedByFrame f: WKFrameInfo, type: WKMediaCaptureType, decisionHandler d: @escaping @MainActor (WKPermissionDecision) -> Void) { d(.deny) }
    func webView(_ w: WKWebView, requestDeviceOrientationAndMotionPermissionFor o: WKSecurityOrigin, initiatedByFrame f: WKFrameInfo, decisionHandler d: @escaping @MainActor (WKPermissionDecision) -> Void) { d(.deny) }
    func webView(_ w: WKWebView, decidePolicyFor r: WKNavigationResponse) async -> WKNavigationResponsePolicy { r.canShowMIMEType ? .allow : .download }
    func webView(_ w: WKWebView, navigationAction a: WKNavigationAction, didBecome d: WKDownload) { take(d) }
    func webView(_ w: WKWebView, navigationResponse r: WKNavigationResponse, didBecome d: WKDownload) { take(d) }
    func webView(_ w: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures f: WKWindowFeatures) -> WKWebView? {
        // An empty pop-up, to be filled in later, would only wipe the page it came from.
        if a.targetFrame == nil, let u = a.request.url, ["http", "https", "blob"].contains(u.scheme?.lowercased() ?? "") { load(a.request) }; return nil
    }
    func webView(_ w: WKWebView, runJavaScriptAlertPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo) async { _ = await say(.tell, m, from: f) }
    func webView(_ w: WKWebView, runJavaScriptConfirmPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo) async -> Bool { await say(.ask, m, from: f) != nil }
    func webView(_ w: WKWebView, runJavaScriptTextInputPanelWithPrompt m: String, defaultText t: String?, initiatedByFrame f: WKFrameInfo) async -> String? { await say(.type, m, from: f, filled: t ?? "") }
    private func say(_ k: Dialog.Kind, _ text: String, from f: WKFrameInfo, filled: String = "") async -> String? {
        let page = committed?.host() ?? "", w = web, host = f.securityOrigin.host
        await rest()
        guard guarded, w === web, free, !hushed.contains(page) else { return nil }
        let lines = text.prefix(2000).split(whereSeparator: \.isNewline).prefix(8).map { String($0).plain(200) }.filter { !$0.isEmpty }
        reply = filled.plain(500)
        return await withCheckedContinuation { answered = $0; dialog = .init(kind: k, site: LinkCheck.shownLetters(host.isEmpty ? page : host).plain(80), text: String(lines.joined(separator: "\n").prefix(600))) }
    }
    /// Nil is Cancel. `quiet` stops this page's site from asking again during the visit.
    func answer(_ x: String?, quiet: Bool = false) {
        if quiet { hushed.insert(committed?.host() ?? "") }
        guard let k = answered else { return }; answered = nil; dialog = nil; reply = ""; calm = .now + 0.7; k.resume(returning: x)
    }
    /// Nothing else is being asked or told, and a question would be seen.
    private var free: Bool { onScreen && offer == nil && dialog == nil && message == nil && player == nil && !reopening && stopped == nil && unencrypted == nil }
    private func rest() async { let s = calm.timeIntervalSinceNow; if s > 0 { try? await Task.sleep(for: .seconds(s)) } }
    /// One file at a time, and only with a yes.
    private func wants(_ name: String, _ size: Int64?, from u: URL?) async -> Bool {
        let w = web; await rest()
        guard guarded, w === web, free, !refused else { return false }
        return await withCheckedContinuation { offered = $0; offer = .init(name: name, size: size, site: LinkCheck.shownLetters(committed?.host() ?? u?.host() ?? "this page")) }
    }
    func decide(_ yes: Bool) {
        guard let k = offered else { return }; offered = nil; offer = nil; calm = .now + 0.7; if !yes { refused = true }; k.resume(returning: yes)
    }
    func download(_ d: WKDownload, decideDestinationUsing r: URLResponse, suggestedFilename name: String) async -> URL? {
        let id = ObjectIdentifier(d), size = r.expectedContentLength > 0 ? r.expectedContentLength : nil
        var n = (name as NSString).lastPathComponent.plain(200); if n.isEmpty || n == "." || n == ".." { n = "Download" }
        if (n as NSString).pathExtension.isEmpty, let m = r.mimeType, let e = UTType(mimeType: m)?.preferredFilenameExtension { n += ".\(e)" }
        if let w = waiting[id] { if let size, size > w.limit { waiting[id] = nil; active[id] = nil; w.done.resume(returning: nil); return nil } }
        else if let size, size > Self.most { active[id] = nil; tooBig(); return nil }
        else {
            // `active` lets go of it when the visit is forgotten while the question is up.
            guard await wants(n, size, from: r.url), active[id] != nil else { active[id] = nil; return nil }
            fetching = n
        }
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        do { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete]) } catch { stop(d); return nil }
        let u = dir.appending(path: n); targets[id] = (u, n)
        let limit = waiting[id]?.limit ?? Self.most
        counting[id] = d.progress.observe(\.completedUnitCount) { [weak self, weak d] p, _ in guard p.completedUnitCount > limit else { return }; Task { @MainActor in guard let self, let d, self.active[id] === d else { return }; let asked = self.waiting[id] == nil; self.stop(d); if asked { self.tooBig() } } }
        return u
    }
    private func tooBig() { if free, !refused { refused = true; message = "That file is larger than 300 MB, so it wasn’t saved." } }
    /// Not wanted any more, or too big: the partial file goes, and whoever waited hears there's nothing.
    private func stop(_ d: WKDownload) {
        let id = ObjectIdentifier(d); counting[id] = nil; active[id] = nil; d.cancel { _ in }
        if let (u, _) = targets.removeValue(forKey: id) { try? FileManager.default.removeItem(at: u.deletingLastPathComponent()) }
        if let w = waiting.removeValue(forKey: id) { w.done.resume(returning: nil) } else { showFetching() }
    }
    private func showFetching() { fetching = targets.first { waiting[$0.key] == nil }?.value.1 }
    func downloadDidFinish(_ d: WKDownload) {
        let id = ObjectIdentifier(d); counting[id] = nil; active[id] = nil
        guard let (u, n) = targets.removeValue(forKey: id) else { return }
        if let w = waiting.removeValue(forKey: id) { w.done.resume(returning: (u, n)); return }
        let save = save
        Task { [weak self] in
            defer { try? FileManager.default.removeItem(at: u.deletingLastPathComponent()); self?.showFetching() }
            do { guard let save else { return }; try await save(u, n); self?.saved += 1; Haptic.crease() } catch { self?.message = error.localizedDescription }
        }
    }
    func download(_ d: WKDownload, didFailWithError e: Error, resumeData: Data?) {
        let id = ObjectIdentifier(d); counting[id] = nil; active[id] = nil
        let begun = targets.removeValue(forKey: id); if let begun { try? FileManager.default.removeItem(at: begun.0.deletingLastPathComponent()) }
        if let w = waiting.removeValue(forKey: id) { w.done.resume(returning: nil) } else if begun != nil { showFetching(); message = "The download didn’t finish." }
    }
}
struct Web: UIViewRepresentable { let web: WKWebView; func makeUIView(context: Context) -> WKWebView { web }; func updateUIView(_ v: WKWebView, context: Context) {} }

struct BrowserView: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.scenePhase) private var scene
    @Environment(\.isPresented) private var presented
    @FocusState private var typing: Bool
    var start: URL?
    @State private var b = Browser()
    @State private var found: Found?
    @State private var shield = false
    /// Next to the tabs on iPad, iOS hides these buttons in a menu, so there they sit by the address.
    private let wide = UIDevice.current.userInterfaceIdiom == .pad
    private var back: some View { Button("Back", systemImage: "chevron.left") { b.stepBack() }.disabled(!b.canBack) }
    private var forward: some View { Button("Forward", systemImage: "chevron.right") { b.stepForward() }.disabled(!b.canForward) }
    private var forget: some View { Button("Forget this visit", systemImage: "flame") { withAnimation { b.forget() }; Haptic.crease() }.disabled(!b.started) }
    private var keep: some View {
        Button("Save photos and videos", systemImage: "photo.badge.arrow.down") {
            b.looking = true
            Task { let w = b.web, p = await b.media(); guard w === b.web, b.looking else { return }; b.looking = false; if p.isEmpty { b.message = "There are no large photos or saveable videos on this page." } else { found = Found(all: p) } }
        }.disabled(!b.started || b.looking).accessibilityIdentifier("browser-save-media")
    }
    private var address: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack { Button("Protection", systemImage: b.strict ? "shield.lefthalf.filled" : "shield") { shield = true }.labelStyle(.iconOnly).foregroundStyle(b.strict ? Color.coral : Color.inkSoft).frame(minWidth: 32, minHeight: 32); TextField("Search or enter an address", text: $b.address).keyboardType(.webSearch).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.go).focused($typing).onSubmit(b.go); if b.loading { ProgressView().accessibilityLabel("Page loading") } }
            if let o = b.opening { Text("Opening \(o)").font(.caption).foregroundStyle(Color.inkSoft).lineLimit(1).truncationMode(.head).padding(.leading, 40).accessibilityIdentifier("browser-opening") }
        }.padding(12).background(Color.sheet, in: .rect(cornerRadius: 14)).onChange(of: typing) { _, t in b.typing = t }
    }
    /// What is under way, or just done, above the tab bar.
    @ViewBuilder private var pill: some View {
        if let n = b.fetching { HStack(spacing: 10) { ProgressView(); Text("Saving \(n)").lineLimit(1).truncationMode(.middle) }.font(.subheadline.weight(.semibold)).padding(12).glassEffect().padding().accessibilityElement(children: .combine).accessibilityIdentifier("browser-fetching") }
        else if b.looking { HStack(spacing: 10) { ProgressView(); Text("Looking for photos and videos") }.font(.subheadline.weight(.semibold)).padding(12).glassEffect().padding().accessibilityElement(children: .combine) }
        else if b.saved > 0 { Label("\(b.saved) saved to your vault", systemImage: "checkmark").font(.subheadline.weight(.semibold)).padding(12).glassEffect().padding().task(id: b.saved) { AccessibilityNotification.Announcement("\(b.saved) saved to your vault").post(); try? await Task.sleep(for: .seconds(4)); if !Task.isCancelled { b.saved = 0 } } }
    }
    private var seen: Bool { found == nil && !shield && scene != .background }
    var body: some View {
        VStack(spacing: 0) {
            if b.player == nil { HStack(spacing: 14) { if wide { back; forward }; address; if wide { forget; keep } }.labelStyle(.iconOnly).padding(.horizontal).padding(.vertical, 8) }
            if let s = b.stopped { BrowserStop(title: "Don’t open this", why: s.why.map(\.text), back: b.turnBack, on: b.openAnyway) } else if let u = b.unencrypted { BrowserStop(title: "This page isn’t encrypted", why: ["\(u.host() ?? "This site") only offers a page that others on the network could read or change.", "Foldlatch’s browser opens encrypted pages only, so what you see and type can’t be watched on the way."], back: b.turnBack, on: nil) } else if b.started {
                Web(web: b.web).id(ObjectIdentifier(b.web)).opacity(b.arrived ? 1 : 0).allowsHitTesting(b.player == nil && b.arrived).accessibilityHidden(b.player != nil || !b.arrived)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .ignoresSafeArea(edges: b.player == nil ? [] : .all)
            } else { ScrollView { EmptyFold(title: "Browse without a trace here", message: "Nothing is kept, trackers and scam pages are blocked, and downloads go straight into your vault. Websites and your network can still see your visit.").padding(.top, 50) } }
        }.background(b.player == nil ? Color.paper : Color.black).navigationTitle("Browser").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !wide, b.player == nil { ToolbarItemGroup(placement: .topBarLeading) { back; forward }; ToolbarItemGroup(placement: .topBarTrailing) { forget; keep } }
        }
        .toolbar(b.player == nil ? .automatic : .hidden, for: .navigationBar)
        .toolbar(b.player == nil ? .automatic : .hidden, for: .tabBar)
        .persistentSystemOverlays(b.player == nil ? .automatic : .hidden)
        .overlay(alignment: .bottomTrailing) {
            if b.player == nil, !b.reopening, b.started, b.stopped == nil, b.unencrypted == nil, b.video.state != nil {
                Button { b.openPlayer() } label: { Label("Video player", systemImage: "play.rectangle.fill").font(.subheadline.weight(.semibold)).foregroundStyle(.white).padding(.horizontal, 16).frame(height: 46) }
                    .buttonStyle(.plain).glassEffect(.regular.tint(Color.coralFill).interactive(), in: .capsule).padding(16).accessibilityIdentifier("browser-video")
            }
        }
        .overlay { if b.reopening { ProgressView("Opening the page again to hear the video").font(.subheadline.weight(.medium)).multilineTextAlignment(.center).padding(24).glassEffect(in: .rect(cornerRadius: 24)).padding(32).accessibilityIdentifier("browser-reopening") } }
        .overlay { if let p = b.player { BrowserPlayerView(p: p) { b.closePlayer() } } }
        .statusBarHidden(b.player != nil)
        .onChange(of: b.video.wantsPlayer) { _, w in if w { b.openPlayer() } }
        .onChange(of: b.stopped != nil || b.unencrypted != nil) { _, halt in if halt { b.closePlayer() } }
        .onChange(of: b.video.state == nil) { _, gone in if gone, b.player?.inPage == true { b.closePlayer() } }
        .onChange(of: scene) { _, s in if s == .background { b.player?.pause(); b.video.silence() } }
        .onChange(of: b.player?.loading) { _, l in if l == false, b.video.state == nil, b.player?.inPage == true { b.closePlayer() } }
        // Another tab keeps the page for later. Locking, or going back to Tools, throws it away.
        .onDisappear { b.onScreen = false; b.settle(); b.closePlayer(); b.video.silence(); if store.isClosing || store.isClosed || !presented { b.forget() } }
        .onChange(of: store.isClosing) { _, shut in if shut { found = nil; b.forget() } }
        .onChange(of: seen) { _, s in b.onScreen = s; if !s { b.settle() } }
        .sheet(isPresented: $shield) { BrowserShield(b: b) }
        .onAppear {
            #if DEBUG
            if TestSupport.wantsBrowserFilm, !b.started {
                if let live = TestSupport.liveSite { b.address = live; b.go() }
                else { Task { if let html = await TestSupport.browserPage() { b.show(test: html) } } }
            }
            #endif
            b.onScreen = seen
            b.save = { [weak store = store] u, n in guard let store else { throw VaultError.closed }; _ = try await store.add(.init(file: u, name: n), to: try store.webAlbum()) }
            if let start, !b.started { b.address = start.absoluteString; b.go() }
        }
        .overlay(alignment: .bottom) { pill }
        .sheet(item: $found) { f in PagePicker(b: b, found: f.all) }
        .alert("Browser", isPresented: .init(get: { b.message != nil }, set: { if !$0 { b.message = nil } })) { Button("OK") {} } message: { Text(b.message ?? "") }
        .modifier(BrowserAsks(b: b))
    }
}

private struct Found: Identifiable { let id = UUID(); let all: [Browser.Found] }

/// What a page wants from the person: to hand over a file, or an answer. Always one at a time, and always under the site's own name.
private struct BrowserAsks: ViewModifier {
    @Bindable var b: Browser
    private static func about(_ o: Browser.Offer) -> String {
        "\(o.name)\n\(o.size.map { $0.formatted(.byteCount(style: .file)) } ?? "Size unknown"), from \(o.site)"
    }
    func body(content: Content) -> some View {
        content
        .alert("Save this file to your vault?", isPresented: .init(get: { b.offer != nil }, set: { on in let o = b.offer?.id; if !on, o != nil { Task { if b.offer?.id == o { b.decide(false) } } } }), presenting: b.offer) { _ in
            Button("Save") { b.decide(true) }; Button("Don’t save", role: .cancel) { b.decide(false) }
        } message: { Text(Self.about($0)) }
        .alert("\(b.dialog?.site ?? "This page") says", isPresented: .init(get: { b.dialog != nil }, set: { on in let d = b.dialog?.id; if !on, d != nil { Task { if b.dialog?.id == d { b.answer(nil) } } } }), presenting: b.dialog) { d in
            if d.kind == .type { TextField("Answer", text: $b.reply) }
            Button("OK") { b.answer(b.reply) }
            if d.kind != .tell { Button("Cancel", role: .cancel) { b.answer(nil) } }
            Button("Stop messages from this page") { b.answer(nil, quiet: true) }
        } message: { Text($0.text) }
    }
}

/// Shown in place of a page that looks like a trap.
private struct BrowserStop: View {
    let title: String, why: [String], back: () -> Void, on: (() -> Void)?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Image(systemName: "hand.raised.fill").font(.largeTitle).foregroundStyle(Color.coral)
                Text(title).font(.display(.title)); ForEach(why, id: \.self) { Label($0, systemImage: "exclamationmark.triangle").foregroundStyle(Color.ink) }
                Button("Go back", action: back).buttonStyle(PrimaryButton()).padding(.top, 8)
                if let on { Button("Open it anyway", action: on).font(.subheadline).foregroundStyle(Color.inkSoft).frame(maxWidth: .infinity, minHeight: 44) }
            }.padding(24).frame(maxWidth: 520).frame(maxWidth: .infinity)
        }
    }
}
private struct BrowserShield: View {
    @Bindable var b: Browser
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            PaperForm {
                Section { Toggle("Strongest protection", isOn: $b.strict) } footer: { Text("Switches off the parts of web pages that attacks use most, as iOS Lockdown Mode does. Turn it off for a moment if a site looks broken.") }
                Section("Always on") {
                    ForEach([("Nothing kept on this phone", "externaldrive.badge.xmark"), ("Trackers and their cookies blocked", "eye.slash"), ("Encrypted connections only", "lock"), ("Look-alike and scam addresses stopped", "hand.raised"), ("No camera, microphone or motion sensors", "video.slash"), ("Tracking labels removed from links", "scissors"), ("Your own network kept out of reach", "wifi.exclamationmark")], id: \.0) { Label($0.0, systemImage: $0.1) }
                }
                Section("Good to know") { Text("On iOS 26 and later, connections use post-quantum keys whenever the website supports them. That part is up to each site.\n\nWebsites still see your internet address, and your network can see which sites you visit. Hiding that takes a VPN you trust. No browser can stop every attack, and a site you sign in to knows it’s you.").font(.subheadline).foregroundStyle(Color.inkSoft) }
            }.paperBackground().navigationTitle("Protection").navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }.presentationDetents([.medium, .large])
    }
}
