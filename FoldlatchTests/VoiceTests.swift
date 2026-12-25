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
