import UIKit
import XCTest
@testable import Foldlatch

/// Covers for years, months and collections: painted colour by default, an automatic photo, or photos someone chose.
extension VaultTests {
    @MainActor func testCoverIsColourUntilChosen() async throws {
        let (v, _) = try vault(manager())
        let p = try await v.add(.init(url: file(png()), name: "p.png", type: .png))
        XCTAssertEqual(v.coverStyle("month:2026-8"), .colour)
        XCTAssertTrue(v.coverPhotos("month:2026-8", in: [p]).isEmpty, "colour shows no photo")
    }

    @MainActor func testAutomaticCoverPrefersFavouriteThenPhotoNeverDocument() async throws {
        let (v, _) = try vault(manager())
        let doc = try await v.add(.init(url: file(Data("receipt".utf8)), name: "r.txt", type: .plainText))
        let a = try await v.add(.init(url: file(png(0.1)), name: "a.png", type: .png))
        let b = try await v.add(.init(url: file(png(0.5)), name: "b.png", type: .png))
        try v.setCover("k", .automatic)
        XCTAssertEqual(v.coverPhotos("k", in: [doc, a, b]).map(\.id), [a.id])
        try v.setFavorite([b.id], true)
        let items = [doc, a, b].compactMap { v.item($0.id) }
        XCTAssertEqual(v.coverPhotos("k", in: items).map(\.id), [b.id], "a favourite wins")
        XCTAssertTrue(v.coverPhotos("k", in: [doc]).isEmpty, "a document is never a cover")
        XCTAssertTrue(v.coverPhotos("k", in: []).isEmpty, "nothing to cover, nothing shown")
    }

    @MainActor func testChosenPhotosKeepOrderSurviveReopenAndFallBack() async throws {
        let m = manager(), (v, _) = try vault(m)
        var ids: [UUID] = []
        for n in 0..<3 { ids.append(try await v.add(.init(url: file(png(Double(n) / 4)), name: "\(n).png", type: .png)).id) }
        let items = ids.compactMap { v.item($0) }
        try v.setCover("year:2026", .photos([ids[2], ids[0]]))
        XCTAssertEqual(v.coverPhotos("year:2026", in: items).map(\.id), [ids[2], ids[0]])
        let again = try VaultStore(root: m.root, session: v.session)
        XCTAssertEqual(again.coverStyle("year:2026"), .photos([ids[2], ids[0]]), "kept in the encrypted index")
        // Chosen photos that are no longer there: the card falls back to an automatic photo, never an empty card.
        try v.setCover("year:2026", .photos([UUID()]))
        XCTAssertEqual(v.coverPhotos("year:2026", in: items).count, 1)
        // Only covers for the items being shown count, so a stale choice can't leak a photo from elsewhere.
        try v.setCover("month:2026-9", .photos([ids[1]]))
        XCTAssertFalse(v.coverPhotos("month:2026-9", in: [items[0]]).contains { $0.id == ids[1] })
    }

    @MainActor func testColourClearsTheChoiceAndOldIndexesStillOpen() async throws {
        let (v, _) = try vault(manager())
        try v.setCover("k", .automatic)
        try v.setCover("k", .colour)
        XCTAssertNil(v.index.covers, "choosing colour again leaves nothing behind")
        let old = #"{"items":[],"albums":[]}"#
        if let decoded = try? JSONDecoder().decode(VaultIndex.self, from: Data(old.utf8)) { XCTAssertNil(decoded.covers) }
        let style = try JSONDecoder().decode(CoverStyle.self, from: JSONEncoder().encode(CoverStyle.photos([UUID(), UUID()])))
        if case .photos(let p) = style { XCTAssertEqual(p.count, 2) } else { XCTFail("photos round trip") }
    }
}
