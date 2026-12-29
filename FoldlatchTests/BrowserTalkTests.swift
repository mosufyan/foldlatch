import AVFoundation
import WebKit
import Synchronization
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
        t.add(b, now: 12); XCTAssertNil(t.due(at: 25, in: .hindi), "too late to say"); XCTAssertEqual(t.room(for: a, at: 10), 3.5, accuracy: 0.01)
        t.clear(); XCTAssertTrue(t.lines.isEmpty)
    }
    func testLiveLinesAppearWhenTheyArrive() {
        var t = TalkTrack(); t.live = true
        t.add(TalkLine(start: 0, end: 2, spoken: .english, text: "Hi"), now: 50)
        XCTAssertEqual(t.subtitle(at: 50.5, in: .english), "Hi"); XCTAssertNotNil(t.due(at: 50, in: .english))
    }
    func testSpeechIsGatheredIntoPhrases() {
        let w = ["I", " will", " come", " tomorrow.", " Maybe", " later"].enumerated().map { (text: $0.element, at: Double($0.offset) * 0.4, length: 0.35) }
        XCTAssertEqual(TalkTrack.sentences(w, upTo: 2.6, last: true).lines.map(\.text), ["I will come tomorrow.", "Maybe later"])
        // Half a sentence waits for its other half, and is heard again from its own beginning.
        let part = TalkTrack.sentences(w, upTo: 2.4, last: false); XCTAssertEqual(part.lines.map(\.text), ["I will come tomorrow."]); XCTAssertEqual(part.used, 1.55, accuracy: 0.16)
        XCTAssertEqual(TalkTrack.sentences(Array(w[..<3]), upTo: 1.2, last: false).used, 0); XCTAssertEqual(TalkTrack.sentences(Array(w[..<3]), upTo: 1.2, last: false, force: true).lines.count, 1)
        // A full stop where the sound breaks off proves nothing.
        XCTAssertEqual(TalkTrack.sentences(Array(w[..<4]), upTo: 1.6, last: false).used, 0); XCTAssertEqual(TalkTrack.sentences(Array(w[..<4]), upTo: 2.4, last: false).lines.count, 1)
        XCTAssertTrue(TalkTrack.sentences([], upTo: 6, last: false).lines.isEmpty); XCTAssertEqual(TalkTrack.sentences([], upTo: 6, last: false).used, 5.5)
        let endless = (0..<70).map { (text: $0 == 30 ? " word," : " word", at: Double($0) * 0.3, length: 0.28) }; XCTAssertEqual(TalkTrack.sentences(endless, upTo: 21, last: true).lines.count, 2, "split at the comma")
        // Hindi takes longer to say than English, so it is spoken faster for the same time, but never too fast to follow.
        let hi = "मुझे नहीं लगा था कि हम तूफ़ान आने से पहले शीर्ष तक पहुँच पाएँगे, लेकिन किसी तरह हम पहुँच गए।"
        XCTAssertEqual(TalkTrack.pace(hi, in: .hindi, within: 7, base: 0.5), 0.5); XCTAssertEqual(TalkTrack.pace(hi, in: .hindi, within: 4.8, base: 0.5), 0.575, accuracy: 0.015); XCTAssertLessThan(TalkTrack.pace(hi, in: .hindi, within: 0.1, base: 0.5), 0.61)
        // Long subtitles come in pieces, and nothing goes missing.
        let two = TalkTrack.pieces(hi + " " + hi); XCTAssertGreaterThan(two.count, 1); XCTAssertEqual(two.joined(separator: " "), hi + " " + hi); XCTAssertTrue(two.allSatisfy { $0.count <= 82 }); XCTAssertEqual(TalkTrack.pieces("Hi"), ["Hi"])
        XCTAssertEqual(TalkTrack.likelier([.hindi: (8, 0.9), .english: (2, 0.3)], fallback: .english), .hindi)
        XCTAssertEqual(TalkTrack.likelier([:], fallback: .english), .english)
        // Never by chance: a tie goes to the first guess, and the language asked for has to win clearly.
        for _ in 0..<50 { XCTAssertEqual(TalkTrack.likelier([.hindi: (6, 1), .chinese: (6, 1), .english: (6, 1)], fallback: .english), .english) }
        XCTAssertEqual(TalkTrack.likelier([.hindi: (6, 0.9), .english: (6, 0.8)], fallback: .english, asked: .hindi), .english)
        XCTAssertEqual(TalkTrack.likelier([.hindi: (6, 0.95), .english: (6, 0.3)], fallback: .english, asked: .hindi), .hindi)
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
        for _ in 0..<600 where b.web.title != "v" { try await Task.sleep(for: .milliseconds(100)) }
        let hidden = try await b.web.evaluateJavaScript("typeof globalThis.film + typeof window.webkit?.messageHandlers?.film") as? String
        XCTAssertEqual(hidden, "undefinedundefined", "pages can't call the player")
        _ = try await b.web.evaluateJavaScript("v.dispatchEvent(new Event('play')); 1")
        for _ in 0..<300 where b.video.state == nil { try await Task.sleep(for: .milliseconds(100)) }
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
        for _ in 0..<600 where b.web.title != "o" { try await Task.sleep(for: .milliseconds(100)) }
        _ = try await b.web.evaluateJavaScript("v.dispatchEvent(new Event('play')); 1")
        for _ in 0..<300 where b.video.state == nil { try await Task.sleep(for: .milliseconds(100)) }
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
    /// A site shown in Hindi says nothing about its videos, and a video that really is in Hindi says so instead of doing nothing.
    func testASiteInHindiDoesntMakeItsVideosHindi() async throws {
        let u = try await TestSupport.film(160, 90, seconds: 4); defer { try? FileManager.default.removeItem(at: u) }
        let same = words { Listener.Heard(words: [(text: "Hello there my friend.", at: 0, length: $0)], sure: 1) }
        let t = pipeline(same, u); t.hint = "hi"; t.choice.audio = .hindi; try await until { t.status == nil && t.spoken != nil }
        XCTAssertEqual(t.spoken, .english); XCTAssertNil(t.problem); t.stop()
        var hindi = same; hindi.hear = { x, r, l in Listener.Heard(words: l == .hindi ? [(text: "यह एक हिंदी वीडियो है दोस्तों", at: 0, length: Double(x.count) / r)] : [], sure: 0.95) }
        let h = pipeline(hindi, u); h.choice.audio = .hindi; try await until { h.status == nil && h.spoken != nil }
        XCTAssertEqual(h.spoken, .hindi); XCTAssertNotNil(h.problem); XCTAssertEqual(h.choice.audio, .hindi); h.stop()
    }
    /// Picked once the video is over: nothing has gone wrong, and it begins when the video is played again.
    func testChoosingALanguageAtTheEndWaitsForAReplay() async throws {
        let u = try await TestSupport.film(160, 90, seconds: 4); defer { try? FileManager.default.removeItem(at: u) }
        for end in [3.97, 4, 9] {
            let t = pipeline(TestSupport.browserTalk, u); var at = end; t.now = { at }; t.choice.subtitles = .hindi
            try await until { t.status == nil }; XCTAssertNil(t.problem, "at \(end)"); XCTAssertEqual(t.choice.subtitles, .hindi)
            at = 0; t.jumped(); for _ in 0..<100 where t.subtitle == nil { t.tick(1, playing: true, rate: 1); try await Task.sleep(for: .milliseconds(50)) }
            XCTAssertNotNil(t.subtitle); t.stop()
        }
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
        XCTAssertEqual(TalkTrack.sentences([("こんにちは。", 0, 1), ("元気ですか", 1, 1)], upTo: 2, last: true).lines.map(\.text), ["こんにちは。", "元気ですか"])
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
    /// Music goes through all but untouched, at the right moment, so nothing drifts when the voices are taken out.
    func testMusicIsLeftAsItWasWhenVoicesAreTakenOut() throws {
        for (rate, channels) in [(48_000.0, 2), (44_100, 1)] {
            let s = try XCTUnwrap(VoiceSplit(rate: rate, channels: channels, most: 4096)), n = Int(rate * 3)
            func note(_ i: Int) -> Float { let t = Double(i) / rate, b = t.truncatingRemainder(dividingBy: 0.5); return Float([220.0, 277.2, 329.6].reduce(0) { $0 + sin(2 * .pi * $1 * t) } * exp(-b * 3) * 0.1) }
            let lanes = (0..<channels).map { _ in VoiceSplit.Lane.allocate(capacity: 4096) }; defer { lanes.forEach { $0.deallocate() } }
            var out: [Float] = [], i = 0
            // Sizes change from call to call, as they do in real playback.
            for size in (0..<600).map({ [512, 1024, 333, 4096][$0 % 4] }) where i < n { let k = min(size, n - i); for l in lanes { for j in 0..<k { l[j] = note(i + j) } }; XCTAssertTrue(s.run(lanes, k, to: lanes)); out += (0..<k).map { lanes[0][$0] }; i += k; if i >= n { break } }
            var wrong = 0.0, whole = 0.0; for j in Int(rate)..<n { let want = Double(note(j - s.lag)), got = Double(out[j]); wrong += (got - want) * (got - want); whole += want * want }
            XCTAssertLessThan(wrong / whole, 0.05, "at \(rate)")
        }
        XCTAssertNil(VoiceSplit(rate: 48_000, channels: 6, most: 4096)); XCTAssertNil(VoiceSplit(rate: 0, channels: 2, most: 4096))
    }
    /// The background of a stream is there for every moment, without a gap where one piece meets the next, however far into the video.
    func testAStreamsBackgroundIsUnbroken() async throws {
        let (head, parts) = try await Fragments.make(seconds: 5)
        for offset in [0.0, 600] {
            let s = StreamSound(); s.feed(head, track: 1, offset: offset); for p in parts { s.feed(p, track: 1, offset: offset) }
            await s.decode(around: offset, apart: true)
            let x = s.background(from: offset + 0.5, seconds: 3); XCTAssertEqual(x.left.count, Int(3 * StreamSound.full)); XCTAssertEqual(x.left.count, x.right.count)
            XCTAssertGreaterThan(s.reach(from: offset), offset + 3.5)
            // A gap would be a run of silence in a steady tone.
            var quiet = 0, longest = 0; for v in x.left { quiet = abs(v) < 0.002 ? quiet + 1 : 0; longest = max(longest, quiet) }; XCTAssertLessThan(longest, 200, "from \(offset)")
            s.clear(); XCTAssertTrue(s.background(from: offset + 0.5, seconds: 1).left.isEmpty, "nothing is kept")
        }
    }
    func testPiecesAreMovedToTheirPlace() async throws {
        let (_, parts) = try await Fragments.make(seconds: 2); let p = parts[1], n = Int(p[p.startIndex]) << 24 | Int(p[p.startIndex + 1]) << 16 | Int(p[p.startIndex + 2]) << 8 | Int(p[p.startIndex + 3])
        let moof = Data(p.prefix(n)), at = try XCTUnwrap(StreamSound.placed(moof, at: 7)); XCTAssertEqual(StreamSound.decodeTime(at), 7); XCTAssertEqual(at.count, moof.count); XCTAssertNil(StreamSound.placed(Data(count: 8), at: 0))
    }
    /// On a page where a translation was asked for, the page still can't see, hear or call the helper.
    func testTheStreamHelperStaysOutOfThePagesSight() async throws {
        let b = Browser(); b.web.frame = CGRect(x: 0, y: 0, width: 390, height: 844); XCTAssertNil(b.video.hearing); XCTAssertEqual(b.web.configuration.userContentController.userScripts.count, 1)
        // iOS only streams to a page that is on screen.
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first), w = UIWindow(windowScene: scene); w.rootViewController = UIViewController(); w.rootViewController?.view.addSubview(b.web); w.isHidden = false; defer { w.isHidden = true }
        b.video.hear("example.com"); XCTAssertEqual(b.web.configuration.userContentController.userScripts.count, 3)
        let (head, parts) = try await Fragments.make(seconds: 5), sound = (head + parts.reduce(Data(), +)).base64EncodedString()
        b.web.loadHTMLString("""
        <title>-</title><video id=v playsinline style='width:320px;height:180px'></video><script>
        window.seen = []; for (const o of [document, window, EventTarget.prototype]) { const d = o.dispatchEvent; o.dispatchEvent = function (e) { seen.push(e.type); return d.call(this, e); }; }
        const spy = window.CustomEvent; window.CustomEvent = function (t, o) { seen.push(t); return new spy(t, o); };
        (async () => { const m = new ManagedMediaSource(); v.disableRemotePlayback = true; document.title = 'opening'; v.preload = 'auto'; v.src = URL.createObjectURL(m); v.play().catch(() => {}); await new Promise(r => m.addEventListener('sourceopen', r, { once: true })); document.title = 'open';
          const sb = m.addSourceBuffer('audio/mp4; codecs="mp4a.40.2"'); sb.appendBuffer(Uint8Array.from(atob('\(sound)'), c => c.charCodeAt(0))); await new Promise(r => sb.addEventListener('updateend', r, { once: true })); seen = []; document.title = 'fed'; })().catch(e => { document.title = 'failed ' + e; });
        </script>
        """, baseURL: URL(string: "https://www.example.com/"))
        let again = await b.video.resume(at: 2, length: 5); XCTAssertTrue(again, "the video carries on")
        for _ in 0..<600 where b.web.title != "fed" { try await Task.sleep(for: .milliseconds(100)) }; XCTAssertEqual(b.web.title, "fed")
        for _ in 0..<300 where b.video.state == nil { try await Task.sleep(for: .milliseconds(100)) }
        b.video.listeningToStream = true; let kind = await b.video.call("hear") as? String; XCTAssertEqual(kind, "stream")
        for _ in 0..<100 where !b.video.stream.waiting { try await Task.sleep(for: .milliseconds(100)) }
        await b.video.stream.decode(around: 0, apart: true); XCTAssertGreaterThan(b.video.stream.background(from: 0.5, seconds: 2).left.count, 90_000, "the stream's sound arrives")
        let seen = try await b.web.evaluateJavaScript("seen.join() + Object.keys(window).filter(k => /secret|film|fold/i.test(k)).join() + (/native code/.test(Function.prototype.toString.call(ManagedMediaSource.prototype.addSourceBuffer)) ? '' : 'patched')") as? String
        XCTAssertEqual(seen, "", "the page noticed nothing")
        // Any other site goes back to nothing being added.
        b.video.hear(nil); XCTAssertEqual(b.web.configuration.userContentController.userScripts.count, 1); b.forget(); XCTAssertNil(b.video.hearing)
    }
    /// In a file played here, the tap takes hold and says so, and lets go again.
    func testVoicesAreTakenOutWhileAFilePlays() async throws {
        let u = try await TestSupport.film(160, 90, seconds: 6); defer { try? FileManager.default.removeItem(at: u) }
        let tap = VoiceTap(), item = AVPlayerItem(asset: AVURLAsset(url: u)), made = await VoiceTap.fit(tap, to: item.asset); item.audioMix = try XCTUnwrap(made)
        let p = AVPlayer(playerItem: item); try? AVAudioReady.playback(); p.play()
        for _ in 0..<100 where p.currentTime().seconds < 0.3 { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertFalse(tap.works.load(ordering: .relaxed)); tap.on.store(true, ordering: .relaxed)
        for _ in 0..<30 where !tap.works.load(ordering: .relaxed) { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertTrue(tap.works.load(ordering: .relaxed)); tap.on.store(false, ordering: .relaxed)
        for _ in 0..<30 where tap.works.load(ordering: .relaxed) { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertFalse(tap.works.load(ordering: .relaxed)); p.pause(); p.replaceCurrentItem(with: nil)
    }
    /// A site that starts its video muted, streaming a steady tone, with the translation helper in place.
    private func streaming(_ seconds: Int) async throws -> (Browser, UIWindow) {
        let b = Browser(); b.web.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first), w = UIWindow(windowScene: scene); w.rootViewController = UIViewController(); w.rootViewController?.view.addSubview(b.web); w.isHidden = false
        b.video.hear("example.com")
        let (head, parts) = try await Fragments.make(seconds: seconds), sound = (head + parts.reduce(Data(), +)).base64EncodedString()
        b.web.loadHTMLString("""
        <title>-</title><video id=v playsinline muted preload=auto style='width:320px;height:180px'></video><script>
        (async () => { const m = new ManagedMediaSource(); v.disableRemotePlayback = true; v.src = URL.createObjectURL(m); v.play().catch(() => {}); await new Promise(r => m.addEventListener('sourceopen', r, { once: true }));
          const sb = m.addSourceBuffer('audio/mp4; codecs="mp4a.40.2"'); sb.appendBuffer(Uint8Array.from(atob('\(sound)'), c => c.charCodeAt(0))); await new Promise(r => sb.addEventListener('updateend', r, { once: true })); m.endOfStream(); document.title = 'fed'; })().catch(e => { document.title = 'failed ' + e; });
        </script>
        """, baseURL: URL(string: "https://www.example.com/"))
        let found = await b.video.resume(at: 0, length: 0); XCTAssertTrue(found)
        for _ in 0..<300 where b.video.state == nil { try await Task.sleep(for: .milliseconds(100)) }
        return (b, w)
    }
    private func words(_ hear: @escaping @Sendable (Double) -> Listener.Heard) -> TalkParts {
        var p = TalkParts(); p.can = { _ in true }; p.installed = { _ in true }; p.prepare = { _ in }; p.hasVoice = { _ in true }
        p.hear = { x, rate, _ in hear(Double(x.count) / rate) }; p.translate = { _, _ in "नमस्ते मेरे दोस्त" }; return p
    }
    /// Sites start videos muted by themselves. Picking a voice means the person wants to hear it: the music must really sound, and only then may the page go quiet.
    func testPickingAVoiceOnAMutedStreamIsHeard() async throws {
        let (b, w) = try await streaming(20); defer { w.isHidden = true }
        let parts = words { Listener.Heard(words: [(text: "Hello there my friend.", at: 0, length: $0)], sure: 1) }
        let p = BrowserPlayer(b.video, try XCTUnwrap(b.video.state), parts: parts); XCTAssertTrue(p.muted)
        await p.open(in: b.web); p.talk.choice.subtitles = .hindi; XCTAssertTrue(p.muted, "subtitles leave the sound alone")
        p.talk.choice.audio = .hindi; XCTAssertFalse(p.muted); XCTAssertFalse(p.talk.hush)
        func quiet() async -> Bool { (try? await b.web.evaluateJavaScript("v.muted")) as? Bool ?? true }
        try await until({ p.talk.sounds.music }, 30); let there = (try? await b.web.evaluateJavaScript("[v.paused, v.ended, v.muted, v.currentTime, v.readyState].join()")) as? String ?? "-"
        XCTAssertTrue(p.talk.sounds.music, "problem \(p.talk.problem ?? "-"), status \(p.talk.status ?? "-"), playing \(p.playing), at \(p.now), page \(there), stream \(p.talk.backdrop != nil), heard to \(b.video.stream.reach(from: p.now)), background \(b.video.stream.background(from: p.now, seconds: 1).left.count), spoken \(p.talk.spoken?.rawValue ?? "-"), choice \(p.talk.choice)")
        let mixer = try XCTUnwrap(p.talk.backdrop?.engine.mainMixerNode), ear = Ear()
        ear.listen(to: mixer)
        try await until({ ear.loudest > 0.05 }, 10); mixer.removeTap(onBus: 0)
        XCTAssertGreaterThan(ear.loudest, 0.05, "the background can be heard")
        for _ in 0..<50 { if await quiet() { break }; try await Task.sleep(for: .milliseconds(100)) }
        let gone = await quiet(); XCTAssertTrue(gone, "the original gave way")
        try await until({ p.talk.sounds.voice }, 15); XCTAssertTrue(p.talk.sounds.voice, "the translation is spoken")
        p.talk.choice = TalkChoice(); try await Task.sleep(for: .seconds(1)); let back = await quiet(); XCTAssertFalse(back, "the original is back")
        p.close(); b.forget()
    }
    /// If nothing can stand in for the original, it stays: never just silence.
    func testTheOriginalStaysUntilSomethingReplacesIt() async throws {
        var lowered = false; let t = BrowserTalk(words { _ in Listener.Heard(words: [], sure: 1) }), page = PageVideo(); t.page = page; t.lower = { lowered = $0 }
        t.choice.audio = .hindi; for _ in 0..<30 { t.tick(1, playing: true, rate: 1); try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertFalse(lowered); t.stop()
    }
    /// What the tap lets through, sample for sample: music stays about as loud as it was.
    func testAFilesMusicIsStillThereWithTheVoicesOut() async throws {
        let (head, parts) = try await Fragments.make(seconds: 6), u = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".mp4"); try (head + parts.reduce(Data(), +)).write(to: u); defer { try? FileManager.default.removeItem(at: u) }
        func level(_ on: Bool) async throws -> Double {
            let a = AVURLAsset(url: u), tap = VoiceTap(), tracks = try await a.loadTracks(withMediaType: .audio), r = try AVAssetReader(asset: a)
            let o = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
            let mix = await VoiceTap.fit(tap, to: a); o.audioMix = try XCTUnwrap(mix); tap.on.store(on, ordering: .relaxed); r.add(o); XCTAssertTrue(r.startReading())
            var all: [Float] = [], worked = false
            while let x = o.copyNextSampleBuffer() { guard let d = CMSampleBufferGetDataBuffer(x) else { continue }; let n = CMBlockBufferGetDataLength(d) / 4; var part = [Float](repeating: 0, count: n); _ = part.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(d, atOffset: 0, dataLength: n * 4, destination: $0.baseAddress!) }; all += part; worked = worked || tap.works.load(ordering: .relaxed) }
            XCTAssertEqual(worked, on); let late = all.suffix(all.count / 2); return (late.reduce(0.0) { $0 + Double($1 * $1) } / Double(max(1, late.count))).squareRoot()
        }
        let before = try await level(false), after = try await level(true); XCTAssertGreaterThan(before, 0.05); XCTAssertGreaterThan(after, before * 0.7); XCTAssertLessThan(after, before * 1.3)
    }
    // MARK: What a hostile page could try

    private func page(_ title: String, _ body: String) async throws -> Browser {
        let b = Browser(); b.web.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        b.web.loadHTMLString("<title>\(title)</title>" + body, baseURL: URL(string: "https://www.example.com/"))
        for _ in 0..<600 where b.web.title != title { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(b.web.title, title); return b
    }
    /// A site must not be able to tell this browser from any other by looking for what the player adds.
    func testAPageFindsNoTraceOfThePlayer() async throws {
        let b = try await page("t", "<video id=v src='v.mp4' style='width:320px;height:180px'></video>"), c = b.web.configuration.userContentController
        XCTAssertEqual(c.userScripts.count, 1, "only the script the page can't see"); XCTAssertNil(b.video.hearing); XCTAssertFalse(PageVideo.script.contains("__fl"), "no fixed name a page could listen for")
        let odd = try await b.web.evaluateJavaScript("""
        (() => { const out = []; for (const C of [window.MediaSource, window.ManagedMediaSource, window.SourceBuffer, window.HTMLMediaElement, window.HTMLVideoElement, window.EventTarget]) {
            if (!C) continue; for (const k of Object.getOwnPropertyNames(C.prototype)) { const d = Object.getOwnPropertyDescriptor(C.prototype, k); for (const f of [d.value, d.get, d.set]) if (typeof f === "function" && !Function.prototype.toString.call(f).includes("[native code]")) out.push(k); } }
          return out.concat(Object.keys(window).filter(k => /film|fold|__fl/i.test(k))).join(); })()
        """) as? String
        XCTAssertEqual(odd, ""); b.forget()
    }
    /// Only a real tap on the site's full-screen button opens the player.
    func testAPageCannotOpenThePlayerByItself() async throws {
        let b = try await page("f", "<video id=v src='v.mp4' style='width:320px;height:180px'></video>")
        _ = try await b.web.evaluateJavaScript("v.dispatchEvent(new Event('play')); v.dispatchEvent(new Event('webkitbeginfullscreen')); document.dispatchEvent(new Event('fullscreenchange')); 1")
        for _ in 0..<300 where b.video.state == nil { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertNotNil(b.video.state); try await Task.sleep(for: .seconds(1)); XCTAssertFalse(b.video.wantsPlayer); XCTAssertNil(b.player); b.forget()
    }
    /// The page's copy can't play along underneath, and gets its own mute button back afterwards.
    func testThePagesCopyStaysQuietUnderThePlayer() async throws {
        let b = try await page("q", "<video id=v src='v.mp4' style='width:320px;height:180px'></video><script>window.n = 0; v.pause = function () { n++; return HTMLMediaElement.prototype.pause.call(this); }</script>")
        _ = try await b.web.evaluateJavaScript("v.dispatchEvent(new Event('play')); 1")
        for _ in 0..<300 where b.video.state == nil { try await Task.sleep(for: .milliseconds(100)) }
        await b.video.call("own"); _ = try await b.web.evaluateJavaScript("v.play().catch(() => {}); 1"); try await Task.sleep(for: .milliseconds(500))
        let stopped = try await b.web.evaluateJavaScript("v.paused") as? Bool; XCTAssertEqual(stopped, true)
        await b.video.call("open"); await b.video.call("mute", 1); await b.video.call("close")
        let muted = try await b.web.evaluateJavaScript("v.muted") as? Bool; XCTAssertEqual(muted, true); b.forget()
    }
    func testAbsurdSizesAndTimesAreRefused() {
        let huge = Int64.max, from = (huge >> 20) << 20
        XCTAssertNil(BrowserFilm.length(of: "bytes \(from)-\(huge - 1)/\(huge)", from: from, got: Int(huge - from), was: 0))
        XCTAssertNil(BrowserFilm.length(of: "bytes 0-1048575/\(BrowserFilm.most + 1)", from: 0, got: 1 << 20, was: 0))
        XCTAssertEqual(BrowserFilm.length(of: "bytes 0-1048575/\(BrowserFilm.most)", from: 0, got: 1 << 20, was: 0), BrowserFilm.most)
        XCTAssertFalse(BrowserPlayer.time(1e300).isEmpty); XCTAssertEqual(BrowserPlayer.time(.infinity), "0:00:00")
    }
    func testPreviewsComeOnlyFromYouTubesOwnServer() {
        XCTAssertTrue(Storyboard.owns("i.ytimg.com")); XCTAssertTrue(Storyboard.owns("ytimg.com"))
        for h in ["evilytimg.com", "ytimg.com.evil.example", "", nil] { XCTAssertFalse(Storyboard.owns(h)) }
    }
    /// A video opened while paused waits for a tap instead of playing out loud.
    func testAPausedVideoStaysPausedInThePlayer() async throws {
        let u = try await TestSupport.film(160, 90, seconds: 3); defer { TestSupport.browserFilm = nil; try? FileManager.default.removeItem(at: u) }
        TestSupport.browserFilm = u
        let b = try await page("p", "<video id=v src='v.mp4' style='width:320px;height:180px'></video>")
        _ = try await b.web.evaluateJavaScript("v.dispatchEvent(new Event('play')); v.dispatchEvent(new Event('pause')); 1")
        for _ in 0..<300 where b.video.state == nil { try await Task.sleep(for: .milliseconds(100)) }
        b.openPlayer(); let p = try XCTUnwrap(b.player)
        for _ in 0..<300 where p.loading { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertNotNil(p.player); try await Task.sleep(for: .seconds(1)); XCTAssertFalse(p.playing); XCTAssertEqual(p.player?.timeControlStatus, .paused)
        p.play(); XCTAssertEqual(p.player?.rate, 1); b.forget(); XCTAssertNil(b.player)
    }
}

private actor Counter { var n = 0; func next() -> Int { n += 1; return n } }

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

/// How loud something has been.
private final class Ear: @unchecked Sendable {
    private let lock = NSLock(); private var most: Float = 0
    var loudest: Float { lock.withLock { most } }
    nonisolated func listen(to n: AVAudioNode) {
        n.installTap(onBus: 0, bufferSize: 4096, format: nil) { b, _ in guard let c = b.floatChannelData else { return }; var x: Float = 0; for i in 0..<Int(b.frameLength) { x = max(x, abs(c[0][i])) }; self.lock.withLock { self.most = max(self.most, x) } }
    }
}
