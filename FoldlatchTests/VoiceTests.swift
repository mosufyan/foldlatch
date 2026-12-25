import XCTest
import UniformTypeIdentifiers
@testable import Foldlatch

/// Voice notes: their shape, and where they are filed.
final class VoiceTests: XCTestCase {
    private func item(_ type: UTType, _ kind: ItemKind = .document) -> VaultItem { VaultItem(kind: kind, filename: "x", type: type.identifier, byteCount: 1, createdAt: .now, blobID: UUID(), digest: Data()) }

    func testVoiceNotesAreFiledApartFromDocuments() {
        let voice = item(.mpeg4Audio), paper = item(.pdf), film = item(.mpeg4Movie, .video)
        XCTAssertTrue(voice.isVoice); XCTAssertFalse(paper.isVoice); XCTAssertFalse(film.isVoice, "a video has sound but is not a voice note")
        XCTAssertTrue(Place.voice.holds(voice)); XCTAssertFalse(Place.documents.holds(voice), "voice notes don't sit under Documents")
        XCTAssertTrue(Place.documents.holds(paper)); XCTAssertFalse(Place.voice.holds(paper)); XCTAssertFalse(Place.voice.holds(film))
    }

    func testShapeKeepsTheLoudestMomentOfEachStretch() {
        XCTAssertEqual(VoiceNoteView.shape([]), [], "nothing heard, nothing drawn")
        XCTAssertEqual(VoiceNoteView.shape([0, 1, 0.5]), [0, 255, 127], "a short note keeps every reading")
        var heard = [Double](repeating: 0, count: 720); heard[5] = 1
        let s = VoiceNoteView.shape(heard); XCTAssertEqual(s.count, 72); XCTAssertEqual(s[0], 255, "one loud word still shows"); XCTAssertEqual(s[1], 0)
        XCTAssertEqual(VoiceNoteView.shape([2, -1]), [255, 0], "readings outside the range are held to it")
    }

    func testANoteWithNoShapeIsDrawnEvenNotInvented() {
        let old = item(.mpeg4Audio); XCTAssertEqual(Set(AudioStage.levels(old)), [0.3]); XCTAssertEqual(AudioStage.levels(old, steps: 22).count, 22)
        var new = item(.mpeg4Audio); new.wave = [0, 255]; let l = AudioStage.levels(new, steps: 4)
        XCTAssertEqual(l, [0.08, 0.08, 1, 1], "quiet stretches still show a mark")
    }
}

/// What a widget, Siri or a shortcut may ask the app to do.
final class CommandTests: XCTestCase {
    func testEveryWidgetLinkNamesARealAction() {
        for host in ["import", "camera", "scan", "voice", "search", "chats", "lock", "open"] { XCTAssertNotNil(VaultAction(rawValue: host), host) }
    }
    func testUnknownOrDangerousLinksDoNothing() {
        for host in ["", "erase", "export", "unlock", "Voice", "voice/../erase", "settings"] { XCTAssertNil(VaultAction(rawValue: host), host) }
    }
    @MainActor func testACommandSentBeforeTheAppIsReadyWaits() {
        let old = VaultCommands.handler; defer { VaultCommands.handler = old; VaultCommands.pending = nil }
        VaultCommands.handler = nil; VaultCommands.send(.voice); XCTAssertEqual(VaultCommands.pending, .voice)
        var got: VaultAction?; VaultCommands.handler = { got = $0 }; VaultCommands.send(.chats); XCTAssertEqual(got, .chats)
    }
}

/// The Guide's films follow their steps, and odd timings never push a step out of range.
final class GuideFilmTests: XCTestCase {
    func testAMomentBelongsToItsStep() {
        XCTAssertEqual(GuideFilm.step(at: 0, of: 9, steps: 3), 0); XCTAssertEqual(GuideFilm.step(at: 2.9, of: 9, steps: 3), 0)
        XCTAssertEqual(GuideFilm.step(at: 3, of: 9, steps: 3), 1); XCTAssertEqual(GuideFilm.step(at: 8.99, of: 9, steps: 3), 2)
        XCTAssertEqual(GuideFilm.start(of: 0, length: 9, steps: 3), 0); XCTAssertEqual(GuideFilm.start(of: 2, length: 9, steps: 3), 6)
    }
    func testOddTimingsStayInRange() {
        XCTAssertEqual(GuideFilm.step(at: 9, of: 9, steps: 3), 2, "the very end is still the last step"); XCTAssertEqual(GuideFilm.step(at: 400, of: 9, steps: 3), 2)
        XCTAssertEqual(GuideFilm.step(at: -1, of: 9, steps: 3), 0); XCTAssertEqual(GuideFilm.step(at: .nan, of: 9, steps: 3), 0); XCTAssertEqual(GuideFilm.step(at: 1, of: .nan, steps: 3), 0)
        XCTAssertEqual(GuideFilm.step(at: 1, of: 0, steps: 3), 0); XCTAssertEqual(GuideFilm.step(at: 1, of: 9, steps: 0), 0); XCTAssertEqual(GuideFilm.step(at: .infinity, of: 9, steps: 3), 0)
        XCTAssertEqual(GuideFilm.start(of: 9, length: 9, steps: 3), 6); XCTAssertEqual(GuideFilm.start(of: -4, length: 9, steps: 3), 0); XCTAssertEqual(GuideFilm.start(of: 1, length: .nan, steps: 3), 0); XCTAssertEqual(GuideFilm.start(of: 1, length: 9, steps: 0), 0)
    }
    func testMarksMoveTheStepsAndBadMarksAreIgnored() {
        let m = [0.5, 0.8]
        XCTAssertEqual(GuideFilm.step(at: 4, of: 10, steps: 3, marks: m), 0); XCTAssertEqual(GuideFilm.step(at: 5, of: 10, steps: 3, marks: m), 1); XCTAssertEqual(GuideFilm.step(at: 9, of: 10, steps: 3, marks: m), 2)
        XCTAssertEqual(GuideFilm.start(of: 1, length: 10, steps: 3, marks: m), 5); XCTAssertEqual(GuideFilm.start(of: 2, length: 10, steps: 3, marks: m), 8); XCTAssertEqual(GuideFilm.start(of: 0, length: 10, steps: 3, marks: m), 0)
        XCTAssertEqual(GuideFilm.step(at: 9, of: 10, steps: 3, marks: [0.4]), 1, "a film that never reaches its last step stays on the one before")
        XCTAssertEqual(GuideFilm.start(of: 2, length: 10, steps: 3, marks: [0.4]), 4)
        XCTAssertEqual(GuideFilm.step(at: 6, of: 10, steps: 3, marks: [0.5, 0.5]), 2, "two marks at once skip a step the film doesn't show")
        for bad in [[0.8, 0.5], [0.2, 0.4, 0.6], [-0.1, 0.5], [0.5, 1.2], [.nan, 0.5]] as [[Double]] { XCTAssertEqual(GuideFilm.usable(bad, steps: 3), [], "\(bad)"); XCTAssertEqual(GuideFilm.step(at: 5, of: 9, steps: 3, marks: bad), 1, "falls back to equal parts") }
        XCTAssertEqual(GuideFilm.marks("no-such-feature", dark: true, steps: 3), [])
    }
    /// Every Guide page but the camera's plays a recording of the real app, in light and in dark, and each step's caption has a moment to follow.
    func testEveryFeatureShipsItsFilmInLightAndDark() throws {
        let b = Bundle(for: AppModel.self)
        for f in Feature.all where f.id != "camera" {
            for dark in [false, true] {
                let u = try XCTUnwrap(b.url(forResource: "guide-\(f.id)\(dark ? "-dark" : "")", withExtension: "mp4"), "\(f.id) \(dark ? "dark" : "light")")
                XCTAssertGreaterThan(try u.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0, 20_000, f.id)
                XCTAssertEqual(GuideFilm.url(f.id, dark: dark, in: b), u)
                let noted = GuideFilm.noted["\(f.id)\(dark ? "-dark" : "")"] ?? []
                XCTAssertEqual(GuideFilm.usable(noted, steps: f.steps.count), noted, "\(f.id): its noted steps make sense")
            }
        }
        XCTAssertNil(b.url(forResource: "guide-camera", withExtension: "mp4"), "the camera page keeps its drawn demo")
    }
    func testAMissingFilmFallsBackToTheDrawnDemo() { XCTAssertNil(GuideFilm.url("no-such-feature", dark: false)); XCTAssertNil(GuideFilm.url("../../etc/passwd", dark: true)) }
}
