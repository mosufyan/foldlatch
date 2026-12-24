import CryptoKit
import UIKit
import XCTest
@testable import Foldlatch

/// Travel mode: what's left behind can't be opened from the phone, survives a restart and a sweep, and comes back whole with the recovery key only.
final class TravelTests: XCTestCase {
    var root: URL!
    override func setUpWithError() throws { root = URL.cachesDirectory.appending(path: "t-\(UUID().uuidString)"); try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    @MainActor func testWhatIsLeftBehindIsUnreachableUntilTheRecoveryKey() async throws {
        let m = KeyManager(root: root.appending(path: "a"), iterations: 1000), id = try Identity()
        let (s, key) = try m.create(pin: "135790", inboxPublicKey: id.agreement().publicKey.rawRepresentation)
        let v = try VaultStore(root: m.root, session: s, identity: id)
        try v.createAlbum("Trips"); try v.createAlbum("Work"); let trips = v.index.albums[0].id, work = v.index.albums[1].id
        func photo(_ to: UUID?, _ hue: CGFloat) async throws -> VaultItem {
            try await v.add(picture: XCTUnwrap(UIGraphicsImageRenderer(size: .init(width: 40, height: 40)).image { c in UIColor(hue: hue, saturation: 1, brightness: 1, alpha: 1).setFill(); c.fill(.init(x: 0, y: 0, width: 40, height: 40)) }.pngData()), name: "a.png", type: .png, to: to)
        }
        let a = try await photo(trips, 0.1), b = try await photo(trips, 0.5), stays = try await photo(work, 0.8)
        let before = try await v.data(a)
        var mine = PrivateRecord.blank(.login); mine.title = "Bank"; mine.set("Password", "river-lantern-42"); try v.save(mine)
        var shared = PrivateRecord.blank(.wifi); shared.title = "Home"; shared.vault = UUID(); try v.save(shared)

        // Set up only with this vault's own key.
        XCTAssertThrowsError(try v.setUpTravel(RecoveryKey(), manager: m)) { XCTAssertEqual($0 as? VaultError, .wrongRecoveryKey) }
        try v.setUpTravel(key, manager: m); XCTAssertNotNil(v.index.travelKey)

        try await v.leave(albums: [trips], records: true)
        let t = try XCTUnwrap(v.index.travel)
        XCTAssertEqual([t.albums, t.items, t.records], [1, 2, 1])
        XCTAssertEqual(v.index.items.map(\.id), [stays.id]); XCTAssertEqual(v.index.albums.map(\.name), ["Work"]); XCTAssertEqual(v.index.records.map(\.title), ["Home"], "shared records stay")
        // Nothing the phone holds opens the files, and no copy of the index lists them.
        for f in a.files + b.files { XCTAssertThrowsError(try v.files.reader(f)) }
        let dir = VaultFiles.directory(root: m.root, id: s.vaultID)
        for name in ["index.bin", "index.previous"] {
            let x = try v.files.openIndex(Data(contentsOf: dir.appending(path: name))); XCTAssertFalse(x.items.contains { $0.id == a.id }); XCTAssertFalse(x.records.contains { $0.title == "Bank" })
        }
        XCTAssertNil(try Data(contentsOf: dir.appending(path: "blobs/\(t.pack)")).range(of: Data("river-lantern-42".utf8)))
        XCTAssertNil(try Data(contentsOf: dir.appending(path: "index.bin")).range(of: Data("Trips".utf8)))

        // A restart (which sweeps unknown files) keeps them.
        let again = try VaultStore(root: m.root, session: try m.unlock(pin: "135790"))
        for f in a.files + b.files + [t.pack] { XCTAssertTrue(FileManager.default.fileExists(atPath: again.files.url(f).path)) }

        // Only the recovery key brings them back, and a wrong one changes nothing.
        do { try await again.bringBack(RecoveryKey()); XCTFail("a wrong key must not open it") } catch { XCTAssertEqual(error as? VaultError, .wrongRecoveryKey) }
        XCTAssertNotNil(again.index.travel)
        // Even if leaving was cut short and one file is already back under the vault's key.
        _ = try? again.files.rewrap(b.blobID, from: SymmetricKeyFromPack(again, key), to: nil)
        try await again.bringBack(key)
        XCTAssertNil(again.index.travel); XCTAssertEqual(Set(again.index.items.map(\.id)), [a.id, b.id, stays.id]); XCTAssertEqual(again.index.albums.map(\.name), ["Trips", "Work"], "back in their old places")
        XCTAssertEqual(again.index.records.first { $0.title == "Bank" }?.value("Password"), "river-lantern-42")
        let back = try await again.data(try XCTUnwrap(again.item(a.id))); XCTAssertEqual(back, before)
        XCTAssertFalse(FileManager.default.fileExists(atPath: again.files.url(t.pack).path))
    }

    /// The key that sealed the files, read from the pack the way bringing back does.
    @MainActor private func SymmetricKeyFromPack(_ v: VaultStore, _ key: RecoveryKey) throws -> SymmetricKey {
        let t = try XCTUnwrap(v.index.travel); return SymmetricKey(data: try Travel.open(Data(contentsOf: v.files.url(t.pack)), key).fileKey)
    }

    func testThePackOpensOnlyWithItsRecoveryKey() throws {
        let k = RecoveryKey(), pub = try Travel.key(k).publicKey.rawRepresentation
        XCTAssertEqual(try Travel.key(k).publicKey.rawRepresentation, pub, "the same key every time")
        let box = try Travel.seal(.init(items: [], albums: [], records: [], fileKey: .random(32), webAlbum: nil), to: pub)
        XCTAssertNoThrow(try Travel.open(box, k)); XCTAssertThrowsError(try Travel.open(box, RecoveryKey()))
        var bent = box; bent[bent.count - 3] ^= 1; XCTAssertThrowsError(try Travel.open(bent, k))
    }
}
