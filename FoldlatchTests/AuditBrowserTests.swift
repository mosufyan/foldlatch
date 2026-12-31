import AVFoundation
import SwiftUI
import WebKit
import XCTest
@testable import Foldlatch

/// The December audit of the private browser, its player and the safety checks: each defect it found, and the behaviour that must stay.
/// Nothing here needs the internet.
@MainActor final class AuditBrowserTests: XCTestCase {
    private func until(_ s: Double = 20, _ what: () async -> Bool) async -> Bool {
        let end = Date.now + s; while Date.now < end { if await what() { return true }; try? await Task.sleep(for: .milliseconds(50)) }; return await what()
    }
    private func page(_ body: String = "", guarded: Bool = true) async throws -> Browser {
        let b = Browser(guarded: guarded); b.strict = false; b.onScreen = true; b.web.frame = CGRect(x: 0, y: 0, width: 390, height: 700)
        b.web.loadHTMLString("<title>t</title>" + body, baseURL: URL(string: "https://www.example.com/start"))
        let up = await until { b.web.title == "t" && !b.web.isLoading && b.committed != nil }; XCTAssertTrue(up); return b
    }
    private func js(_ b: Browser, _ s: String) async -> Any? { try? await b.web.evaluateJavaScript(s) }
    /// A page's own download, as a site would start it.
    private static let give = "function give(n, size) { const a = document.createElement('a'); a.href = URL.createObjectURL(new Blob([new Uint8Array(size || 1000)], { type: 'application/zip' })); a.download = n; document.body.append(a); a.click(); }"

    // MARK: Address

    func testTheAddressIsThePageOnScreen() async throws {
        let b = try await page(); XCTAssertEqual(b.address, "https://www.example.com/start"); XCTAssertEqual(b.committed?.host(), "www.example.com")
        // Asked for by the page, and never answered: port 9 on this phone.
        _ = await js(b, "location.href = 'https://127.0.0.1:9/login'; 1")
        for _ in 0..<20 { XCTAssertEqual(URL(string: b.address)?.host(), "www.example.com"); try await Task.sleep(for: .milliseconds(50)) }
        b.forget(); XCTAssertEqual(b.address, ""); XCTAssertNil(b.committed); XCTAssertNil(b.opening)
    }
    func testTheEmptyWhitePageStaysOutOfSight() async throws {
        let n = Browser(); n.address = "https://127.0.0.1:9/"; n.go(); XCTAssertTrue(n.started); XCTAssertFalse(n.arrived, "nothing has come yet")
        let failed = await until { n.opening == nil }; XCTAssertTrue(failed); XCTAssertFalse(n.arrived, "a page that never came isn’t shown"); n.forget()
        let b = try await page(); XCTAssertTrue(b.arrived); b.address = "https://127.0.0.1:9/"; b.go(); XCTAssertTrue(b.arrived, "the page on screen stays while the next one loads")
        b.forget(); XCTAssertFalse(b.arrived)
    }
    func testWhatSomeoneTypedIsSaidToBeOpening() async throws {
        let b = try await page(); b.typing = true; b.address = "https://127.0.0.1:9/"; b.go(); XCTAssertEqual(b.opening, "127.0.0.1"); b.typing = false
        XCTAssertEqual(b.address, "https://www.example.com/start", "the old page is still the one showing")
        let over = await until { b.opening == nil }; XCTAssertTrue(over); b.forget()
    }
    func testAPageThatMovesWithoutLoadingKeepsTheAddressAndBackRight() async throws {
        let b = try await page(); _ = await js(b, "history.pushState({}, '', '/watch?v=2'); 1"); let moved = await until { b.address == "https://www.example.com/watch?v=2" }; XCTAssertTrue(moved, b.address)
        b.typing = true; b.address = "half a wo"; _ = await js(b, "history.pushState({}, '', '/3'); 1"); try await Task.sleep(for: .milliseconds(500)); XCTAssertEqual(b.address, "half a wo", "typing isn’t overwritten"); b.forget()
    }
    func testBackAndForwardFollowMovesWithinAPage() async throws {
        let b = Browser(); b.web.load(URLRequest(url: URL(string: "data:text/html,<title>t</title>")!)); let up = await until { b.web.title == "t" && !b.web.isLoading && b.committed != nil }; XCTAssertTrue(up); XCTAssertFalse(b.canBack)
        _ = await js(b, "location.hash = 'two'; 1"); let moved = await until { b.address.hasSuffix("#two") && b.canBack }; XCTAssertTrue(moved, "\(b.address) \(b.canBack)")
        b.stepBack(); let back = await until { !b.address.hasSuffix("#two") && b.canForward }; XCTAssertTrue(back, b.address); b.forget(); XCTAssertFalse(b.canForward)
    }
    func testEmptyPopUpsDontWipeThePage() async throws {
        let b = try await page("<p id=x>still here</p>"); _ = await js(b, "document.addEventListener('click', () => { window.open(''); window.open('about:blank'); window.open('data:text/html,<title>bad</title>'); window.open('javascript:1') }); x.click(); 1")
        try await Task.sleep(for: .seconds(1)); let t = await js(b, "document.body.innerText") as? String; XCTAssertEqual(t?.contains("still here"), true); XCTAssertEqual(b.committed?.host(), "www.example.com"); b.forget()
    }

    // MARK: Downloads

    func testADownloadIsSavedOnlyAfterAYes() async throws {
        let b = try await page("<script>\(Self.give)</script>"); var got: [(String, Int)] = []; b.save = { u, n in got.append((n, (try? Data(contentsOf: u).count) ?? 0)) }
        _ = await js(b, "give('report.zip', 5000); 1"); let asked = await until { b.offer != nil }; XCTAssertTrue(asked)
        XCTAssertEqual(b.offer?.name, "report.zip"); XCTAssertEqual(b.offer?.site, "www.example.com"); XCTAssertTrue(got.isEmpty); b.decide(true)
        let saved = await until { b.saved == 1 }; XCTAssertTrue(saved); XCTAssertEqual(got.first?.0, "report.zip"); XCTAssertEqual(got.first?.1, 5000); XCTAssertNil(b.fetching); b.forget()
    }
    func testAPageCannotPileUpDownloadsOrAskAgainAfterANo() async throws {
        let b = try await page("<script>\(Self.give)</script>"); var got = 0; b.save = { _, _ in got += 1 }
        _ = await js(b, "for (let i = 0; i < 6; i++) give('a' + i + '.zip'); 1"); let asked = await until { b.offer != nil }; XCTAssertTrue(asked)
        b.decide(false); XCTAssertNil(b.offer); try await Task.sleep(for: .seconds(1.5)); XCTAssertNil(b.offer, "one question, not six")
        _ = await js(b, "give('again.zip'); 1"); try await Task.sleep(for: .seconds(1.5)); XCTAssertNil(b.offer, "it has to wait for a tap")
        b.touched(); _ = await js(b, "give('wanted.zip'); 1"); let again = await until { b.offer?.name == "wanted.zip" }; XCTAssertTrue(again); b.decide(false); XCTAssertEqual(got, 0); XCTAssertEqual(b.saved, 0); b.forget()
    }
    func testForgettingEndsADownloadThatIsWaiting() async throws {
        let b = try await page("<script>\(Self.give)</script>"); var got = 0; b.save = { _, _ in got += 1 }
        _ = await js(b, "give('a.zip'); 1"); let asked = await until { b.offer != nil }; XCTAssertTrue(asked); b.forget(); XCTAssertNil(b.offer); XCTAssertNil(b.fetching)
        try await Task.sleep(for: .seconds(1)); XCTAssertEqual(got, 0)
        // Off screen nothing is asked, and nothing is taken either.
        let c = try await page("<script>\(Self.give)</script>"); c.onScreen = false; _ = await js(c, "give('a.zip'); 1"); try await Task.sleep(for: .seconds(1)); XCTAssertNil(c.offer); XCTAssertEqual(c.saved, 0); c.forget()
    }
    func testTheQuickCoverShowsNothingOfOurs() async throws {
        let b = try await page("<script>\(Self.give)</script>", guarded: false); _ = await js(b, "give('a.zip'); 1"); let no = await js(b, "confirm('Sure?')") as? Bool
        XCTAssertEqual(no, false); XCTAssertNil(b.offer); XCTAssertNil(b.dialog); XCTAssertNil(b.message); b.forget()
    }
    func testAStoppedPickerFetchesNothing() async throws {
        let b = try await page(); let t = Task { await b.grab(URL(string: "https://127.0.0.1:9/a.jpg")!, limit: 10) }; t.cancel(); let got = await t.value; XCTAssertNil(got); b.forget()
    }
    /// One odd link used to hide every photo and video on the page.
    func testAnOddLinkDoesntHideThePagesPhotos() async throws {
        let b = try await page("<a href='https://www.example.com/100%.jpg'><img src='https://www.example.com/a.jpg' data-large='https://www.example.com/large.jpg' width=400 height=300></a><video data-src='https://www.example.com/v.mp4'></video><video data-src='https://['></video>")
        let f = await b.media(within: 3); XCTAssertEqual(f.filter(\.video).count, 1); XCTAssertEqual(f.filter { !$0.video }.count, 1); b.forget()
        let e = try await page("<p>words</p>"), none = await e.media(within: 3); XCTAssertTrue(none.isEmpty); e.forget()
    }

    // MARK: A page's questions

    func testAPagesQuestionsAreAnswered() async throws {
        let b = try await page(); let w = b.web
        let yes = Task { try? await w.evaluateJavaScript("confirm('Delete it?')") as? Bool }; var up = await until { b.dialog != nil }; XCTAssertTrue(up)
        XCTAssertEqual(b.dialog?.site, "www.example.com"); XCTAssertEqual(b.dialog?.text, "Delete it?"); b.answer(""); let y = await yes.value; XCTAssertEqual(y, true)
        let no = Task { try? await w.evaluateJavaScript("confirm('Again?')") as? Bool }; up = await until { b.dialog != nil }; XCTAssertTrue(up); b.answer(nil); let n = await no.value; XCTAssertEqual(n, false)
        let name = Task { try? await w.evaluateJavaScript("prompt('Name?', 'Ana')") as? String }; up = await until { b.dialog?.kind == .type }; XCTAssertTrue(up); XCTAssertEqual(b.reply, "Ana"); b.answer("Mia"); let s = await name.value; XCTAssertEqual(s, "Mia")
        let last = Task { try? await w.evaluateJavaScript("confirm('Stop me')") as? Bool }; up = await until { b.dialog != nil }; XCTAssertTrue(up); b.answer(nil, quiet: true); let l = await last.value; XCTAssertEqual(l, false)
        let quiet = await js(b, "alert('x'); confirm('more?')") as? Bool; XCTAssertEqual(quiet, false); XCTAssertNil(b.dialog); b.forget()
    }
    func testForgettingAnswersAWaitingPage() async throws {
        let b = try await page(); let w = b.web, t = Task { try? await w.evaluateJavaScript("confirm('Well?')") as? Bool }; let up = await until { b.dialog != nil }; XCTAssertTrue(up)
        b.forget(); XCTAssertNil(b.dialog); let r = await t.value; XCTAssertNotEqual(r, true)
    }

    // MARK: Nothing outlives the browser

    #if os(iOS)
    func testTheBrowserAndTheVaultAreLetGo() async throws {
        let root = URL.cachesDirectory.appending(path: "t-\(UUID().uuidString)"); try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: root) }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        for lock in [false, true] {
            weak var store: VaultStore?; weak var browser: Browser?; weak var web: WKWebView?; let w = UIWindow(windowScene: scene)
            do {
                let id = try Identity(), m = KeyManager(root: root.appending(path: "\(lock)"), iterations: 1000), (s, _) = try m.create(pin: "135790", inboxPublicKey: id.agreement().publicKey.rawRepresentation), v = try VaultStore(root: m.root, session: s, identity: id)
                store = v; w.rootViewController = UIHostingController(rootView: NavigationStack { BrowserView() }.environment(v)); w.isHidden = false
                let up = await until { Browser.latest?.save != nil }; XCTAssertTrue(up); let b = try XCTUnwrap(Browser.latest); browser = b; b.show(test: "<title>t</title>")
                let on = await until { b.committed != nil }; XCTAssertTrue(on); web = b.web
                if lock { v.close() }; w.rootViewController = nil; w.isHidden = true
            }
            let gone = await until { store == nil && browser == nil && web == nil }
            XCTAssertTrue(gone, "locked \(lock): vault kept \(store != nil), browser kept \(browser != nil), page kept \(web != nil)")
        }
    }
    #endif

    // MARK: The sound of streams

    private func stream(_ seconds: Int) async throws -> (StreamSound, () -> Void) {
        let (head, parts) = try await Fragments.make(seconds: seconds), s = StreamSound(); let feed = { s.feed(head, track: 1); for p in parts { s.feed(p, track: 1) } }; feed(); return (s, feed)
    }
    func testAVoiceAddedToSubtitlesKeepsTheMusic() async throws {
        let (s, _) = try await stream(12); await s.decode(around: 0); XCTAssertTrue(s.background(from: 1, seconds: 2).left.isEmpty); XCTAssertGreaterThan(s.reach(from: 0), 10)
        await s.decode(around: 1, apart: true); for t in [1.0, 5, 9] { XCTAssertEqual(s.background(from: t, seconds: 2).left.count, 96_000, "from \(t)") }
    }
    func testGoingBackFindsItsSoundAgain() async throws {
        let (s, feed) = try await stream(50); await s.decode(around: 40, apart: true); XCTAssertEqual(s.reach(from: 2), 2)
        await s.decode(around: 2, apart: true); XCTAssertGreaterThan(s.reach(from: 2), 30); XCTAssertEqual(s.background(from: 2, seconds: 5).left.count, 240_000)
        feed(); XCTAssertGreaterThan(s.reach(from: 2), 30, "the same sound again changes nothing")
        s.clear(); XCTAssertFalse(s.waiting); await s.decode(around: 2); XCTAssertEqual(s.reach(from: 2), 2, "nothing is kept")
        // Told that the picture moved, it stops at once.
        feed(); await s.decode(around: 2, moved: { _ in true }); XCTAssertEqual(s.reach(from: 2), 2)
    }
    /// Jumping about starts a new decoder while the old one may still be inside. That used to crash.
    func testDecodersThatOverlapDontCollide() async throws {
        let (s, feed) = try await stream(12); var all: [Task<Void, Never>] = []
        for k in 0..<25 { all.last?.cancel(); s.clear(); feed(); all.append(Task.detached { await s.decode(around: 0, apart: true) }); try await Task.sleep(for: .milliseconds(15 + k * 7 % 40)) }
        for t in all { await t.value }; XCTAssertEqual(s.background(from: 1, seconds: 5).left.count, 240_000)
    }
    func testOnlyAPassingProblemCanBeTriedAgain() { XCTAssertTrue(Listener.Problem.unreached.passes); XCTAssertTrue(Listener.Problem.broken.passes); XCTAssertFalse(Listener.Problem.unheard.passes); XCTAssertNotEqual(Listener.Problem.unreached.localizedDescription, Listener.Problem.unheard.localizedDescription) }

    // MARK: Links, codes and messages

    private func danger(_ s: String) -> Bool { LinkCheck.address(s).map { LinkCheck.findings($0, raw: s).contains { $0.level == .danger } } ?? false }
    func testBackslashLinksAreReadAsBrowsersReadThem() {
        XCTAssertEqual(LinkCheck.address(#"https://evil.example\@paypal.com/"#)?.host(), "evil.example"); XCTAssertEqual(LinkCheck.address(#"https:\\evil.example\login"#)?.host(), "evil.example")
        XCTAssertEqual(LinkCheck.tidy(#"https://a.org/x?q=c:\dir#\b"#), #"https://a.org/x?q=c:\dir#\b"#); XCTAssertFalse(LinkCheck.isBent(#"https://a.org/x?q=c:\dir"#)); XCTAssertFalse(LinkCheck.isBent("https://a.org/x")); XCTAssertTrue(LinkCheck.isBent(#"https://evil.example\@paypal.com"#))
        XCTAssertTrue(MessageCheck.findings(#"Pay here https://evil.example\@paypal.com/ now"#).contains { $0.level == .danger }); XCTAssertEqual(MessageCheck.links(#"see https://evil.example\@paypal.com/ now"#).first?.host(), "evil.example")
    }
    func testMoreLookAlikeLettersAndTrailingDotsAreSeen() {
        for h in ["pɑypal.com", "ɢoogle.com"] { let u = LinkCheck.address("https://\(h)/"); XCTAssertNotNil(u); if let u { XCTAssertTrue(LinkCheck.findings(u).contains { $0.level == .danger }, h) } }
        func texts(_ s: String) -> [String] { LinkCheck.findings(URL(string: s)!).map(\.text) }
        XCTAssertEqual(texts("https://1.1.1.1./").count, texts("https://1.1.1.1/").count); XCTAssertEqual(texts("https://bit.ly./x").count, texts("https://bit.ly/x").count); XCTAssertFalse(texts("https://bit.ly/x").isEmpty)
        XCTAssertTrue(LinkCheck.findings(URL(string: "https://www.example.com/")!).filter { $0.level == .danger }.isEmpty)
    }
    func testCodesThatOpenAppsSaySo() {
        XCTAssertEqual(CodeCheck("someapp:pay?to=x").title, "May open an app"); XCTAssertEqual(CodeCheck("bitcoincash:qpm2qsznhks23z7629mms6s4cwef74vcwvy22gdx6a").title, "Crypto payment"); XCTAssertEqual(CodeCheck("telprompt:+15550100").title, CodeCheck("tel:+15550100").title)
        for s in ["Note: buy milk", "at 10:30", "hello", ":", "a:"] { XCTAssertEqual(CodeCheck(s).title, "Plain text", s) }
    }
    func testLineBreaksDontHideAScam() {
        let one = "Your account will be suspended. Verify your account now", plain = MessageCheck.findings(one).count
        for gap in ["\r\n", "\n", "\u{2028}", "\t", "  ", "\u{00A0}", "\u{200B} "] { XCTAssertEqual(MessageCheck.findings(one.replacingOccurrences(of: " ", with: gap)).count, plain, gap.debugDescription) }
        XCTAssertGreaterThan(plain, 0); XCTAssertTrue(MessageCheck.findings("See you\r\nat eight").isEmpty)
    }
    func testAPageThatSendsPeopleOnIsFollowed() {
        let here = URL(string: "https://a.org/x")!; func on(_ s: String) -> String? { LinkCheck.onward(s, from: here)?.absoluteString }
        XCTAssertEqual(on("<meta http-equiv=\"refresh\" content=\"0; url=https://b.org/y?a=1&amp;b=2\">"), "https://b.org/y?a=1&b=2"); XCTAssertEqual(on("<META content='1;URL=/next' HTTP-EQUIV=Refresh>"), "https://a.org/next"); XCTAssertEqual(on("<meta http-equiv=refresh content=\"0;url='https://b.org/'\">"), "https://b.org/")
        XCTAssertNil(on("<meta http-equiv=refresh content=30>")); XCTAssertNil(on("<meta name=description content='0;url=https://b.org'>")); XCTAssertNil(on("<noscript><meta http-equiv=refresh content='0;url=/plain'></noscript>")); XCTAssertNil(on("<p>url=https://b.org</p>"))
    }
}

/// A few seconds of tone as the fragmented MP4 sound streams are made of.
private final class Fragments: NSObject, AVAssetWriterDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var head: Data?, parts: [Data] = []
    func assetWriter(_ w: AVAssetWriter, didOutputSegmentData d: Data, segmentType t: AVAssetSegmentType) { lock.withLock { if t == .initialization { head = d } else { parts.append(d) } } }
    static func make(seconds: Int = 4) async throws -> (Data, [Data]) {
        let f = Fragments(), w = AVAssetWriter(contentType: .mpeg4Movie)
        w.outputFileTypeProfile = .mpeg4CMAFCompliant; w.preferredOutputSegmentInterval = CMTime(seconds: 1, preferredTimescale: 1); w.initialSegmentStartTime = .zero; w.delegate = f
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1])
        input.expectsMediaDataInRealTime = true; w.add(input); w.startWriting(); w.startSession(atSourceTime: .zero)
        let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 44_100, channels: 1, interleaved: false)!
        for k in 0..<(seconds * 10) {
            let b = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 4410)!; b.frameLength = 4410
            for i in 0..<4410 { b.floatChannelData![0][i] = Float(sin(Double(i + k * 4410) * 0.06) * 0.4) }
            var sb: CMSampleBuffer?
            var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 44_100), presentationTimeStamp: CMTime(value: CMTimeValue(k * 4410), timescale: 44_100), decodeTimeStamp: .invalid)
            CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil, formatDescription: fmt.formatDescription, sampleCount: 4410, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sb)
            CMSampleBufferSetDataBufferFromAudioBufferList(sb!, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, bufferList: b.audioBufferList)
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            input.append(sb!)
        }
        input.markAsFinished(); await w.finishWriting()
        return f.lock.withLock { (f.head ?? Data(), f.parts) }
    }
}
