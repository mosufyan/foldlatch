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
    var address = ""
    var loading = false
    var canBack = false
    var canForward = false
    var started = false
    var message: String?
    @ObservationIgnored var save: ((URL, String) -> Void)?
    @ObservationIgnored private var targets: [ObjectIdentifier: (URL, String)] = [:]
    @ObservationIgnored private var waiting: [ObjectIdentifier: (limit: Int64, done: CheckedContinuation<(URL, String)?, Never>)] = [:]
    /// A page can leave the size out, or lie about it, so what actually arrives is counted too.
    @ObservationIgnored private var counting: [ObjectIdentifier: NSKeyValueObservation] = [:]
    let video = PageVideo()
    var player: BrowserPlayer?
    init(guarded: Bool = true) { self.guarded = guarded; web = Self.fresh(); super.init(); attach() }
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
        guard guarded, let u = web.url, let h = u.host(), let s = video.state else { return false }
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
    private func attach() { web.navigationDelegate = self; web.uiDelegate = self; web.allowsBackForwardNavigationGestures = true; web.allowsLinkPreview = false; shielded = false; if guarded { video.attach(web) } }
    /// Throws away this visit: cookies, history, open page and anything sites stored.
    #if DEBUG
    func show(test page: String) { started = true; web.loadHTMLString(page, baseURL: URL(string: "https://www.example.com/")) }
    #endif
    func forget() {
        closePlayer(); video.detach(); asking = nil; back = nil; reopening = false
        web.stopLoading(); web.navigationDelegate = nil; web.uiDelegate = nil; web.loadHTMLString("", baseURL: nil)
        web = Self.fresh(); attach(); address = ""; started = false; loading = false; canBack = false; canForward = false; stopped = nil; unencrypted = nil; asked = nil; cleaned = nil; trusted = []; plain = []; strict = true
    }
    /// Blocking has to be in place before the first page loads, or not at all.
    private func open(_ u: URL) {
        started = true; stopped = nil; unencrypted = nil; let w = web
        Task {
            if !shielded { do { let l = try await WebShield.load(); guard w === web else { return }; w.configuration.userContentController.add(l); shielded = true } catch { message = "Tracker blocking couldn’t start, so nothing was opened."; return } }
            w.load(URLRequest(url: u))
        }
    }
    func go() {
        let t = address.trimmingCharacters(in: .whitespaces); guard !t.isEmpty else { return }
        var u: URL?
        if !t.contains(" "), t.contains(".") { u = URL(string: t.contains("://") ? t : "https://\(t)") }
        if u == nil || !["http", "https"].contains(u!.scheme?.lowercased() ?? "") { var c = URLComponents(string: "https://duckduckgo.com/")!; c.queryItems = [.init(name: "q", value: t)]; u = c.url }
        if let u { open(u) }
    }
    func openAnyway() { if let s = stopped { trusted.insert(s.url.host() ?? ""); open(s.url) } else if let u = unencrypted { plain.insert(u.host() ?? ""); open(u) } }
    func turnBack() { stopped = nil; unencrypted = nil; if web.url == nil { forget() } else { sync() } }
    /// A photo or video on the open page that can be saved.
    struct Found: Identifiable, Hashable, Sendable { var id: URL { url }; let url: URL; let video: Bool; let poster: URL?; let seconds: Double; var height = 0
        /// Smaller copies of the same photo, tried in turn when a larger one turns out not to be a picture.
        var others: [URL] = [] }
    /// Large pictures, and videos that are plain files. Streams cut into pieces, as most video sites use, can't be saved.
    func media() async -> [Found] { Self.found(in: (try? await web.evaluateJavaScript(Self.mediaScript)) as? [[Any]] ?? []) }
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
            const a = i.closest("a[href]"); if (a && big.test(a.href) && ok(a.href) && !/:/.test(decodeURIComponent(new URL(a.href).pathname))) c.push([a.href, 6000]); // "File:Falls.jpg" is a page about the photo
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
          for (const v of document.querySelectorAll("video")) { const q = s => Math.max(...[s.getAttribute("size"), s.getAttribute("res"), s.dataset.res, s.dataset.quality, s.getAttribute("label"), s.getAttribute("title")].map(x => parseInt(/(\\d{3,4})/.exec(x || "")?.[1] || 0)), parseInt(/(\\d{3,4})p/i.exec(s.src)?.[1] || 0)); const srcs = [...v.querySelectorAll("source")].filter(s => ok(s.src)).sort((a, b) => q(b) - q(a)).map(s => s.src); const u = [...srcs.slice(0, 1).filter(() => srcs.length > 1), v.currentSrc, v.src, ...srcs, v.dataset.src && new URL(v.dataset.src, location.href).href].find(x => ok(x) && !/[.]m3u8|[.]mpd/i.test(x)); if (u && !seen.has(u)) { seen.add(u); const h = v.videoHeight || Math.max(0, ...[...v.querySelectorAll("source")].filter(s => s.src === u).map(q)); out.push([u, 1, ok(v.poster) ? v.poster : "", isFinite(v.duration) ? v.duration : 0, h]); } }
          return out.slice(0, 120); })()
        """
    static func found(in rows: [[Any]]) -> [Found] {
        return rows.compactMap { r in guard r.count >= 4, let s = r[0] as? String, let u = URL(string: s) else { return nil }; return Found(url: u, video: (r[1] as? Int ?? 0) == 1, poster: (r[2] as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) }, seconds: r[3] as? Double ?? 0, height: r.count > 4 ? (r[4] as? Int ?? 0) : 0, others: r.count > 5 ? ((r[5] as? [String]) ?? []).compactMap(URL.init(string:)).filter { $0 != u } : []) }
    }
    func fetch(_ u: URL) { web.startDownload(using: URLRequest(url: u)) { d in d.delegate = self } }
    /// Fetches through this page's own private connection, into a folder only Foldlatch can open while the phone is unlocked.
    /// Anything larger than `limit` is refused before it downloads. The caller deletes the folder.
    func grab(_ u: URL, limit: Int64) async -> (URL, String)? {
        await withCheckedContinuation { (k: CheckedContinuation<(URL, String)?, Never>) in
            web.startDownload(using: URLRequest(url: u)) { [weak self] d in guard let self else { k.resume(returning: nil); return }; d.delegate = self; self.waiting[ObjectIdentifier(d)] = (limit, k) }
        }
    }
    private func sync() { loading = web.isLoading; canBack = web.canGoBack; canForward = web.canGoForward; if let u = web.url { address = u.absoluteString } }
    func webView(_ w: WKWebView, didStartProvisionalNavigation n: WKNavigation!) { sync() }
    func webView(_ w: WKWebView, didCommit n: WKNavigation!) { closePlayer(); video.lost(); sync() }
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) { sync(); carryOn() }
    func webViewWebContentProcessDidTerminate(_ w: WKWebView) { closePlayer(); video.lost(); sync() }
    func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { sync() }
    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) {
        reopening = false; back = nil; sync(); let e = e as NSError; guard e.code != NSURLErrorCancelled, stopped == nil else { return }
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
            if guarded, !trusted.contains(host) { let why = LinkCheck.findings(u).filter { $0.level == .danger }; if !why.isEmpty { stopped = (u, why); return (.cancel, p) } }
            if a.request.httpMethod ?? "GET" == "GET", a.navigationType == .linkActivated || a.navigationType == .other {
                if let c = WebShield.cleaned(u), c != cleaned { cleaned = c; w.load(URLRequest(url: c)); return (.cancel, p) }
                // iOS may hand a tapped link to an installed app, which would remember it. A page loaded by us never leaves.
                if a.navigationType == .linkActivated, host != w.url?.host() { w.load(URLRequest(url: u)); return (.cancel, p) }
            }
        }
        if a.shouldPerformDownload { return (.download, p) }
        return (site || ["about", "blob", "data"].contains(u?.scheme?.lowercased() ?? "") ? .allow : .cancel, p)
    }
    /// Pages never get the camera, microphone or motion sensors, and aren't even able to ask.
    func webView(_ w: WKWebView, requestMediaCapturePermissionFor o: WKSecurityOrigin, initiatedByFrame f: WKFrameInfo, type: WKMediaCaptureType, decisionHandler d: @escaping @MainActor (WKPermissionDecision) -> Void) { d(.deny) }
    func webView(_ w: WKWebView, requestDeviceOrientationAndMotionPermissionFor o: WKSecurityOrigin, initiatedByFrame f: WKFrameInfo, decisionHandler d: @escaping @MainActor (WKPermissionDecision) -> Void) { d(.deny) }
    func webView(_ w: WKWebView, decidePolicyFor r: WKNavigationResponse) async -> WKNavigationResponsePolicy { r.canShowMIMEType ? .allow : .download }
    func webView(_ w: WKWebView, navigationAction a: WKNavigationAction, didBecome d: WKDownload) { d.delegate = self }
    func webView(_ w: WKWebView, navigationResponse r: WKNavigationResponse, didBecome d: WKDownload) { d.delegate = self }
    func webView(_ w: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures f: WKWindowFeatures) -> WKWebView? { if a.targetFrame == nil { w.load(a.request) }; return nil }
    func download(_ d: WKDownload, decideDestinationUsing r: URLResponse, suggestedFilename name: String) async -> URL? {
        if let w = waiting[ObjectIdentifier(d)], r.expectedContentLength > w.limit { waiting[ObjectIdentifier(d)] = nil; w.done.resume(returning: nil); return nil }
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString); try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
        var n = (name as NSString).lastPathComponent
        if (n as NSString).pathExtension.isEmpty, let m = r.mimeType, let e = UTType(mimeType: m)?.preferredFilenameExtension { n += ".\(e)" }
        let u = dir.appending(path: n), id = ObjectIdentifier(d); targets[id] = (u, n)
        if let limit = waiting[id]?.limit { counting[id] = d.progress.observe(\.completedUnitCount) { [weak self, weak d] p, _ in guard p.completedUnitCount > limit else { return }; Task { @MainActor in guard let self, let d else { return }; self.stop(d) } } }
        return u
    }
    /// Too big: the partial file goes, and whoever waited hears there's nothing.
    private func stop(_ d: WKDownload) {
        let id = ObjectIdentifier(d); counting[id] = nil; d.cancel { _ in }
        if let (u, _) = targets.removeValue(forKey: id) { try? FileManager.default.removeItem(at: u.deletingLastPathComponent()) }
        waiting.removeValue(forKey: id)?.done.resume(returning: nil)
    }
    func downloadDidFinish(_ d: WKDownload) { counting[ObjectIdentifier(d)] = nil; guard let (u, n) = targets.removeValue(forKey: ObjectIdentifier(d)) else { return }; if let w = waiting.removeValue(forKey: ObjectIdentifier(d)) { w.done.resume(returning: (u, n)) } else { save?(u, n) } }
    func download(_ d: WKDownload, didFailWithError e: Error, resumeData: Data?) { counting[ObjectIdentifier(d)] = nil; if let (u, _) = targets.removeValue(forKey: ObjectIdentifier(d)) { try? FileManager.default.removeItem(at: u.deletingLastPathComponent()) }; if let w = waiting.removeValue(forKey: ObjectIdentifier(d)) { w.done.resume(returning: nil) } else { message = "The download didn’t finish." } }
}
struct Web: UIViewRepresentable { let web: WKWebView; func makeUIView(context: Context) -> WKWebView { web }; func updateUIView(_ v: WKWebView, context: Context) {} }

struct BrowserView: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.scenePhase) private var scene
    var start: URL?
    @State private var b = Browser()
    @State private var found: Found?
    @State private var saved = 0
    @State private var shield = false
    /// Next to the tabs on iPad, iOS hides these buttons in a menu, so there they sit by the address.
    private let wide = UIDevice.current.userInterfaceIdiom == .pad
    private var back: some View { Button("Back", systemImage: "chevron.left") { b.web.goBack() }.disabled(!b.canBack) }
    private var forward: some View { Button("Forward", systemImage: "chevron.right") { b.web.goForward() }.disabled(!b.canForward) }
    private var forget: some View { Button("Forget this visit", systemImage: "flame") { withAnimation { b.forget() }; Haptic.crease() }.disabled(!b.started) }
    private var keep: some View {
        Button("Save photos and videos", systemImage: "photo.badge.arrow.down") { Task { let p = await b.media(); if p.isEmpty { b.message = "There are no large photos or saveable videos on this page." } else { found = Found(all: p) } } }.disabled(!b.started).accessibilityIdentifier("browser-save-media")
    }
    private var address: some View {
        HStack { Button("Protection", systemImage: b.strict ? "shield.lefthalf.filled" : "shield") { shield = true }.labelStyle(.iconOnly).foregroundStyle(b.strict ? Color.coral : Color.inkSoft).frame(minWidth: 32, minHeight: 32); TextField("Search or enter an address", text: $b.address).keyboardType(.webSearch).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.go).onSubmit(b.go); if b.loading { ProgressView() } }.padding(12).background(Color.sheet, in: .rect(cornerRadius: 14))
    }
    var body: some View {
        VStack(spacing: 0) {
            if b.player == nil { HStack(spacing: 14) { if wide { back; forward }; address; if wide { forget; keep } }.labelStyle(.iconOnly).padding(.horizontal).padding(.vertical, 8) }
            if let s = b.stopped { BrowserStop(title: "Don’t open this", why: s.why.map(\.text), back: b.turnBack, on: b.openAnyway) } else if let u = b.unencrypted { BrowserStop(title: "This page isn’t encrypted", why: ["\(u.host() ?? "This site") only offers a page that others on the network could read or change.", "Foldlatch’s browser opens encrypted pages only, so what you see and type can’t be watched on the way."], back: b.turnBack, on: nil) } else if b.started {
                Web(web: b.web).id(ObjectIdentifier(b.web)).allowsHitTesting(b.player == nil).accessibilityHidden(b.player != nil)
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
        .onDisappear { b.closePlayer(); b.video.silence() }
        .sheet(isPresented: $shield) { BrowserShield(b: b) }
        .onAppear {
            #if DEBUG
            if TestSupport.wantsBrowserFilm, !b.started {
                if let live = TestSupport.liveSite { b.address = live; b.go() }
                else { Task { if let html = await TestSupport.browserPage() { b.show(test: html) } } }
            }
            #endif
            if let start, !b.started { b.address = start.absoluteString; b.go() }; b.save = { u, n in Task { defer { try? FileManager.default.removeItem(at: u.deletingLastPathComponent()) }; do { try await store.add(.init(file: u, name: n), to: try store.webAlbum()); saved += 1; Haptic.crease() } catch { b.message = error.localizedDescription } } } }
        .overlay(alignment: .bottom) { if saved > 0 { Label("\(saved) saved to your vault", systemImage: "checkmark").font(.subheadline.weight(.semibold)).padding(12).glassEffect().padding().task(id: saved) { try? await Task.sleep(for: .seconds(2.5)); if !Task.isCancelled { saved = 0 } } } }
        .sheet(item: $found) { f in PagePicker(b: b, found: f.all) { n in saved += n } }
        .alert("Browser", isPresented: .init(get: { b.message != nil }, set: { if !$0 { b.message = nil } })) { Button("OK") {} } message: { Text(b.message ?? "") }
    }
}

/// Shown in place of a page that looks like a trap.
private struct Found: Identifiable { let id = UUID(); let all: [Browser.Found] }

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
