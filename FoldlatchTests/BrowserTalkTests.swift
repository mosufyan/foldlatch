import AVFoundation
import WebKit
import XCTest
@testable import Foldlatch

@MainActor final class BrowserTalkTests: XCTestCase {
    func testAudioAndSubtitlesStartOffAndAreChosenApart() {
        var c = TalkChoice()
        XCTAssertFalse(c.on); XCTAssertNil(c.audio); XCTAssertNil(c.subtitles)
        c.audio = .hindi; c.subtitles = .english
        XCTAssertEqual(c.targets, [.hindi, .english])
        XCTAssertTrue(c.dubs(.english)); XCTAssertFalse(c.dubs(.hindi), "the original sound stays when it is already Hindi")
    }
    func testPageLanguagesAreRead() {
        XCTAssertEqual(TalkLanguage.from("en-GB"), .english); XCTAssertEqual(TalkLanguage.from("hi_IN"), .hindi); XCTAssertNil(TalkLanguage.from("fr")); XCTAssertNil(TalkLanguage.from(""))
    }
    func testLinesFollowThePictureAndLateOnesAreLetGo() {
        var t = TalkTrack()
        var a = TalkLine(start: 10, end: 12, spoken: .english, text: "Hello"); a.into[.hindi] = "नमस्ते"
        t.add(a, now: 5)
        XCTAssertNil(t.due(at: 9, in: .hindi))
        XCTAssertEqual(t.subtitle(at: 10.5, in: .hindi), "नमस्ते"); XCTAssertEqual(t.subtitle(at: 10.5, in: .english), "Hello")
        XCTAssertEqual(t.due(at: 10, in: .hindi)?.id, a.id); XCTAssertNil(t.due(at: 10.2, in: .hindi), "said once")
        var b = TalkLine(start: 20, end: 22, spoken: .english, text: "Bye"); b.into[.hindi] = "अलविदा"
        t.add(b, now: 12); XCTAssertNil(t.due(at: 25, in: .hindi), "too late to say")
        t.clear(); XCTAssertTrue(t.lines.isEmpty)
    }
    func testLiveLinesAppearWhenTheyArrive() {
        var t = TalkTrack(); t.live = true
        t.add(TalkLine(start: 0, end: 2, spoken: .english, text: "Hi"), now: 50)
        XCTAssertEqual(t.subtitle(at: 50.5, in: .english), "Hi"); XCTAssertNotNil(t.due(at: 50, in: .english))
    }
    func testSpeechIsGatheredIntoPhrases() {
        let w = ["I", " will", " come", " tomorrow.", " Maybe", " later"].enumerated().map { (text: $0.element, at: Double($0.offset) * 0.4, length: 0.35) }
        XCTAssertEqual(TalkTrack.phrases(w).map(\.text), ["I will come tomorrow.", "Maybe later"])
        XCTAssertGreaterThan(TalkTrack.pace(String(repeating: "a", count: 80), within: 2, base: 0.5), 0.5)
        XCTAssertEqual(TalkTrack.likelier([.hindi: (8, 0.9), .english: (2, 0.3)], fallback: .english), .hindi)
        XCTAssertEqual(TalkTrack.likelier([:], fallback: .english), .english)
    }
    func testSoundIsCutAtAQuietMoment() {
        var s = [Float](repeating: 0.5, count: 16_000 * 4); for i in 48_000..<52_000 { s[i] = 0 }
        let c = TalkTrack.cut(s, rate: 16_000, after: 2); XCTAssertTrue((48_000...52_000).contains(c))
    }
    func testSoundIsShapedForListening() throws {
        let f = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true))
        let b = try XCTUnwrap(Listener.buffer([Float](repeating: 0.5, count: 32_000), rate: 32_000, into: f))
        XCTAssertEqual(b.frameLength, 16_000)
        XCTAssertEqual(PageVideo.samples(Data([0, 0x40, 0, 0xC0])), [0.5, -0.5])
    }
    func testSoundIsReadAheadFromAFile() async throws {
        let u = try await TestSupport.film(160, 90, seconds: 2); defer { try? FileManager.default.removeItem(at: u) }
        let s = try await SoundAhead(AVURLAsset(url: u), from: 0.5); defer { s.stop() }
        let x = s.next(1); XCTAssertGreaterThan(x.count, 10_000); XCTAssertTrue(x.contains { abs($0) > 0.05 })
    }
    func testOnlyPublicPlainVideoFilesLeaveThePage() {
        XCTAssertNotNil(BrowserFilm.usable("https://cdn.example.org/a.mp4"))
        for s in ["http://cdn.example.org/a.mp4", "blob:https://a.org/x", "https://a.org/live.m3u8", "https://192.168.1.1/a.mp4", "https://router.local/a.mp4", "https://me@a.org/a.mp4", "https://ad.doubleclick.net/a.mp4"] { XCTAssertNil(BrowserFilm.usable(s), s) }
    }
    func testPlayerClock() {
        XCTAssertEqual(BrowserPlayer.time(201), "0:03:21"); XCTAssertEqual(BrowserPlayer.time(-3), "0:00:00"); XCTAssertEqual(BrowserPlayer.time(.nan), "0:00:00")
    }
    func testThePagesVideoIsControlledOutOfThePagesReach() async throws {
        let b = Browser()
        b.web.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        b.web.loadHTMLString("<title>v</title><video id=v src='v.mp4' style='width:320px;height:180px'></video>", baseURL: URL(string: "https://www.example.com/"))
        for _ in 0..<100 where b.web.title != "v" { try await Task.sleep(for: .milliseconds(100)) }
        let hidden = try await b.web.evaluateJavaScript("typeof globalThis.film + typeof window.webkit?.messageHandlers?.film") as? String
        XCTAssertEqual(hidden, "undefinedundefined", "pages can't call the player")
        _ = try await b.web.evaluateJavaScript("v.dispatchEvent(new Event('play')); 1")
        for _ in 0..<50 where b.video.state == nil { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(b.video.state?.src, "https://www.example.com/v.mp4")
        await b.video.call("open"); await b.video.call("rate", 1.5)
        let inside = try await b.web.evaluateJavaScript("getComputedStyle(v).position + ' ' + v.playbackRate") as? String
        XCTAssertEqual(inside, "fixed 1.5")
        await b.video.call("close")
        let after = try await b.web.evaluateJavaScript("v.getAttribute('style')") as? String
        XCTAssertEqual(after, "width:320px;height:180px")
        b.forget(); XCTAssertNil(b.video.state)
    }
    func testCommandsReachThePageInOrder() async throws {
        let b = Browser()
        b.web.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        b.web.loadHTMLString("<title>o</title><div style='opacity:.9'><video id=v src='v.mp4' style='width:320px;height:180px'></video></div>", baseURL: URL(string: "https://www.example.com/"))
        for _ in 0..<100 where b.web.title != "o" { try await Task.sleep(for: .milliseconds(100)) }
        _ = try await b.web.evaluateJavaScript("v.dispatchEvent(new Event('play')); 1")
        for _ in 0..<50 where b.video.state == nil { try await Task.sleep(for: .milliseconds(100)) }
        b.video.send("open")
        for r in [0.5, 1.25, 2, 0.75, 1.5] { b.video.send("rate", r) }
        b.video.send("mute", 1); b.video.send("level", 1)
        await b.video.settled()
        let now = try await b.web.evaluateJavaScript("v.playbackRate + ' ' + v.muted") as? String
        XCTAssertEqual(now, "1.5 true", "turning the sound back up keeps it muted")
        _ = try await b.web.evaluateJavaScript("v.parentElement.style.color = 'red'; 1")
        b.video.send("close"); await b.video.settled()
        let after = try await b.web.evaluateJavaScript("v.parentElement.style.color + ' ' + v.parentElement.style.opacity") as? String
        XCTAssertEqual(after, "red 0.9", "the page keeps what it changed meanwhile")
        b.forget()
    }
    func testOnlyPublicAddressesAreReached() {
        for a: [UInt8] in [[10, 0, 0, 1], [192, 168, 1, 1], [172, 20, 0, 1], [127, 0, 0, 1], [169, 254, 1, 1], [100, 64, 0, 1], [0, 0, 0, 0], [224, 0, 0, 1]] { XCTAssertFalse(BrowserFilm.isPublic(a), "\(a)") }
        XCTAssertTrue(BrowserFilm.isPublic([93, 184, 216, 34]))
        let v6 = { (b: [UInt8]) in b + [UInt8](repeating: 0, count: 16 - b.count) }
        XCTAssertTrue(BrowserFilm.isPublic(v6([0x26, 0x06, 0x47, 0x00])))
        XCTAssertFalse(BrowserFilm.isPublic(v6([0xfd, 0x00]))); XCTAssertFalse(BrowserFilm.isPublic(v6([0xfe, 0x80]))); XCTAssertFalse(BrowserFilm.isPublic(v6([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 255, 255, 10, 0, 0, 1])))
        XCTAssertFalse(BrowserFilm.isPublic(v6([])))
        XCTAssertFalse(BrowserFilm.resolvesPublic("localhost"))
    }
    func testOnlyThePieceAskedForIsTaken() {
        let m: Int64 = 1 << 20
        XCTAssertEqual(BrowserFilm.length(of: "bytes 0-\(m - 1)/5000000", from: 0, got: Int(m), was: 0), 5_000_000)
        XCTAssertEqual(BrowserFilm.length(of: "bytes 0-99/100", from: 0, got: 100, was: 100), 100)
        XCTAssertNil(BrowserFilm.length(of: "bytes 5-104/200", from: 0, got: 100, was: 0), "the wrong place")
        XCTAssertNil(BrowserFilm.length(of: "bytes 0-49/100", from: 0, got: 50, was: 0), "cut short")
        XCTAssertNil(BrowserFilm.length(of: "bytes 0-99/100", from: 0, got: 100, was: 200), "a different file")
        XCTAssertNil(BrowserFilm.length(of: "bytes 0-99/*", from: 0, got: 100, was: 0))
        XCTAssertNil(BrowserFilm.length(of: "nonsense", from: 0, got: 100, was: 0))
    }
    func testCookiesOnlyGoWhereTheyBelong() throws {
        func c(_ d: String, _ p: String) throws -> HTTPCookie { try XCTUnwrap(HTTPCookie(properties: [.domain: d, .path: p, .name: "a", .value: "b"])) }
        func u(_ path: String) -> URL { URL(string: "https://cdn.example.org" + path)! }
        XCTAssertTrue(try BrowserFilm.matches(c(".example.org", "/"), u("/v.mp4")))
        XCTAssertFalse(try BrowserFilm.matches(c("example.org", "/"), u("/v.mp4")), "a host's own cookie stays with that host")
        XCTAssertTrue(try BrowserFilm.matches(c("cdn.example.org", "/films"), u("/films/a.mp4")))
        XCTAssertFalse(try BrowserFilm.matches(c("cdn.example.org", "/film"), u("/films/a.mp4")))
    }
    func testPageStateIsKeptInBounds() {
        let s = PageVideo.State(["src": "x", "t": 1e300, "d": Double.infinity, "r": 99, "a": "A\r\nCookie: b"])
        XCTAssertEqual(s?.now, 1_000_000); XCTAssertEqual(s?.length, 0); XCTAssertEqual(s?.rate, 4); XCTAssertEqual(s?.agent, "ACookie: b")
        XCTAssertNil(PageVideo.State(["t": 1]))
        XCTAssertEqual(TalkTrack.plainCaption("<i>Hello</i>\n  there"), "Hello there")
    }

    private func pipeline(_ parts: TalkParts, _ u: URL) -> BrowserTalk {
        let t = BrowserTalk(parts); t.film = { AVURLAsset(url: u) }; return t
    }
    private func until(_ what: () -> Bool, _ s: Double = 15) async throws {
        let end = Date.now + s
        while !what(), Date.now < end { try await Task.sleep(for: .milliseconds(50)) }
    }
    func testSoundBecomesSubtitlesInTheChosenLanguage() async throws {
        let u = try await TestSupport.film(160, 90, seconds: 8); defer { try? FileManager.default.removeItem(at: u) }
        let t = pipeline(TestSupport.browserTalk, u); t.hint = "en"
        var lowered = false; t.lower = { lowered = $0 }
        t.choice.subtitles = .hindi
        try await until { t.status == nil && t.spoken != nil }
        XCTAssertEqual(t.spoken, .english)
        for _ in 0..<100 where t.subtitle == nil { t.tick(1, playing: true, rate: 1); try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(t.subtitle, "फोल्डलैच में आपका स्वागत है।")
        XCTAssertFalse(lowered, "subtitles leave the sound alone")
        t.choice.audio = .hindi
        try await until { lowered }
        XCTAssertTrue(lowered)
        t.choice = TalkChoice()
        XCTAssertNil(t.subtitle); XCTAssertNil(t.spoken); XCTAssertFalse(lowered)
    }
    func testAFailureGoesBackToTheOriginalAndCanBeRetried() async throws {
        let u = try await TestSupport.film(160, 90, seconds: 4); defer { try? FileManager.default.removeItem(at: u) }
        var parts = TestSupport.browserTalk
        let tries = Counter()
        parts.prepare = { _ in if await tries.next() == 1 { throw URLError(.notConnectedToInternet) } }
        let t = pipeline(parts, u)
        t.choice.audio = .hindi
        try await until { t.problem != nil }
        XCTAssertFalse(t.choice.on, "the original sound is what plays"); XCTAssertTrue(t.canRetry)
        t.retry()
        XCTAssertEqual(t.choice.audio, .hindi); XCTAssertNil(t.problem)
        try await until { t.status == nil && t.spoken != nil }
        XCTAssertNil(t.problem)
        t.choice = TalkChoice()
    }
    func testALanguageTheIPhoneCantHearIsReported() async throws {
        let u = try await TestSupport.film(160, 90, seconds: 4); defer { try? FileManager.default.removeItem(at: u) }
        var parts = TestSupport.browserTalk; parts.can = { $0 == .english }
        let t = pipeline(parts, u)
        await t.lookUp(); XCTAssertEqual(t.hearable, [.english])
        t.choice = TalkChoice(audio: .english, subtitles: nil, spoken: .hindi)
        try await until { t.problem != nil }
        XCTAssertEqual(t.problem, Listener.Problem.unsupported(.hindi).localizedDescription); XCTAssertFalse(t.canRetry)
        t.dismiss(); XCTAssertNil(t.problem)
    }
    func testAMissingVoiceStopsOnlyTheSpokenSide() async throws {
        let u = try await TestSupport.film(160, 90, seconds: 4); defer { try? FileManager.default.removeItem(at: u) }
        var parts = TestSupport.browserTalk; parts.hasVoice = { _ in false }
        let t = pipeline(parts, u)
        t.choice.subtitles = .hindi
        try await until { t.status == nil && t.spoken != nil }
        XCTAssertNil(t.problem)
        t.choice.audio = .hindi
        try await until { t.problem != nil }
        XCTAssertEqual(t.problem, Listener.Problem.noVoice(.hindi).localizedDescription)
    }
    func testChineseAndJapaneseCanBeHeard() {
        XCTAssertEqual(TalkLanguage.from("zh-CN"), .chinese); XCTAssertEqual(TalkLanguage.from("ja"), .japanese)
        XCTAssertEqual(TalkLanguage.outputs, [.hindi, .english])
        XCTAssertEqual(TalkTrack.phrases([("こんにちは。", 0, 1), ("元気ですか", 1, 1)]).map(\.text), ["こんにちは。", "元気ですか"])
    }
    func testStreamSoundIsReadFromBrokenUpPieces() async throws {
        let (head, parts) = try await Fragments.make()
        let s = StreamSound(), all = parts.reduce(head, +)
        var i = 0; while i < all.count { s.feed(all.subdata(in: i..<min(all.count, i + 1000)), track: 1); i += 1000 }
        await s.decode(around: 0)
        XCTAssertGreaterThan(s.reach(from: 0), 1.5)
        XCTAssertGreaterThan(s.take(from: 0.5, seconds: 1).filter { abs($0) > 0.01 }.count, 1000)
        s.forgetDecoded(); XCTAssertEqual(s.reach(from: 0), 0)
    }
    func testStreamSoundIgnoresRubbishAndProtectedSound() async {
        let s = StreamSound(); s.feed(Data([0, 0, 0, 1, 1, 2, 3, 4, 5]), track: 1); await s.decode(around: 0)
        XCTAssertEqual(s.reach(from: 0), 0); XCTAssertTrue(s.take(from: 0, seconds: 1).isEmpty)
        XCTAssertTrue(StreamSound.locked(Data("xxxxencaxxx".utf8))); XCTAssertFalse(StreamSound.locked(Data("mp4a".utf8)))
        XCTAssertNil(StreamSound.decodeTime(Data(count: 8)))
    }
    func testStoryboardStillsAreFound() throws {
        let b = try XCTUnwrap(Storyboard("https://i.ytimg.com/sb/abc/storyboard3_L$L/$N.jpg?sqp=x|48#27#100#10#10#0#default#k0|160#90#50#5#5#5000#M$M#k1"))
        XCTAssertEqual(b.level, 1)
        let p = b.place(130); XCTAssertEqual(p.sheet, 1); XCTAssertEqual(p.x, 160); XCTAssertEqual(p.y, 0)
        XCTAssertEqual(b.sheet(1)?.absoluteString, "https://i.ytimg.com/sb/abc/storyboard3_L1/M1.jpg?sqp=x&sigh=k1")
        XCTAssertNil(Storyboard("https://evil.example/$N|160#90#50#5#5#5000#M$M#k1")); XCTAssertNil(Storyboard(""))
    }
    func testPreviewsComeFromTheVideo() async throws {
        let u = try await TestSupport.film(160, 90, seconds: 3); defer { try? FileManager.default.removeItem(at: u) }
        let f = FilmPreview(); f.use(AVURLAsset(url: u))
        let i = await f.still(at: 1); XCTAssertNotNil(i); f.close()
    }
    func testListeningRefusesImpossibleSound() async {
        do { _ = try await Listener.hear([0], rate: .nan, in: .english); XCTFail() } catch { XCTAssertTrue(error is Listener.Problem) }
    }
    func testTheQuickCoverHasNoPlayer() {
        let b = Browser(guarded: false); b.openPlayer()
        XCTAssertNil(b.player); XCTAssertTrue(b.web.configuration.userContentController.userScripts.isEmpty)
    }
}

private actor Counter { var n = 0; func next() -> Int { n += 1; return n } }

/// A few seconds of tone as the fragmented MP4 sound streams are made of.
private final class Fragments: NSObject, AVAssetWriterDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var head: Data?, parts: [Data] = []
    func assetWriter(_ w: AVAssetWriter, didOutputSegmentData d: Data, segmentType t: AVAssetSegmentType) { lock.withLock { if t == .initialization { head = d } else { parts.append(d) } } }
    static func make() async throws -> (Data, [Data]) {
        let f = Fragments(), w = AVAssetWriter(contentType: .mpeg4Movie)
        w.outputFileTypeProfile = .mpeg4CMAFCompliant; w.preferredOutputSegmentInterval = CMTime(seconds: 1, preferredTimescale: 1); w.initialSegmentStartTime = .zero; w.delegate = f
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1])
        input.expectsMediaDataInRealTime = true; w.add(input); w.startWriting(); w.startSession(atSourceTime: .zero)
        let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 44_100, channels: 1, interleaved: false)!
        for k in 0..<40 {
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
