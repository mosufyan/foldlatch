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
    func testTheQuickCoverHasNoPlayer() {
        let b = Browser(guarded: false); b.openPlayer()
        XCTAssertNil(b.player); XCTAssertTrue(b.web.configuration.userContentController.userScripts.isEmpty)
    }
}
