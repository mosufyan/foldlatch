import Photos
import XCTest
@testable import Foldlatch

@MainActor final class LivePhotoTests: XCTestCase {
    var root: URL!
    override func setUp() async throws { root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString); try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }
    func manager(_ n: String = "m") -> KeyManager { KeyManager(root: root.appending(path: n), iterations: 1000) }
    func vault(_ m: KeyManager) throws -> (VaultStore, RecoveryKey) { let id = try Identity(), (s, k) = try m.create(pin: "135790", inboxPublicKey: id.agreement().publicKey.rawRepresentation); return (try VaultStore(root: m.root, session: s, identity: id), k) }
    func folder(_ n: String) throws -> URL { let u = root.appending(path: n); try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true); return u }
    /// Whether iOS itself accepts the two files as one Live Photo.
    func joins(_ a: URL, _ b: URL) async -> Bool {
        await withCheckedContinuation { c in var done = false; PHLivePhoto.request(withResourceFileURLs: [a, b], placeholderImage: nil, targetSize: .zero, contentMode: .aspectFit) { p, info in guard !done, (info[PHLivePhotoInfoIsDegradedKey] as? Bool) != true else { return }; done = true; c.resume(returning: p != nil) } }
    }
    func testBothHalvesComeBackWholeAndNothingIsLeftBehind() async throws {
        let m = manager(), (v, _) = try vault(m), made = try await TestSupport.livePhoto(), a = try Data(contentsOf: made.still), b = try Data(contentsOf: made.film); let real = await joins(made.still, made.film); XCTAssertTrue(real, "the test's own pair must be a real Live Photo")
        let i = try await v.add(.init(url: made.still, name: "IMG_0042.jpg", type: .jpeg, motion: made.film)); XCTAssertEqual(i.motion?.size, b.count); XCTAssertFalse(FileManager.default.fileExists(atPath: made.still.path)); XCTAssertFalse(FileManager.default.fileExists(atPath: made.film.path))
        let sealed = try Data(contentsOf: v.files.url(i.motion!.id)); XCTAssertNil(sealed.range(of: Data("ftyp".utf8))); XCTAssertNil(sealed.range(of: b.dropFirst(200).prefix(64)))
        let out = try folder("out"), r = try await v.export([i], to: out, moving: true); XCTAssertEqual(try Data(contentsOf: r.urls[0]), a); XCTAssertEqual(try Data(contentsOf: r.films[0]), b); XCTAssertEqual(r.films[0].lastPathComponent, "IMG_0042.mov"); let again = await joins(r.urls[0], r.films[0]); XCTAssertTrue(again)
        let plain = try await v.export([i], to: folder("plain")); XCTAssertTrue(plain.films.isEmpty)
        // The housekeeping at opening must know the film, and deleting must take it too.
        _ = try VaultStore(root: m.root, session: v.session); XCTAssertTrue(FileManager.default.fileExists(atPath: v.files.url(i.motion!.id).path)); try v.moveToTrash([i.id]); try v.deleteForever([i.id]); XCTAssertFalse(FileManager.default.fileExists(atPath: v.files.url(i.motion!.id).path)); XCTAssertFalse(FileManager.default.fileExists(atPath: v.files.url(i.blobID).path))
    }
    func testMotionNeverTravelsWithAPhoto() async throws {
        let (v, _) = try vault(manager()), made = try await TestSupport.livePhoto(), i = try await v.add(.init(url: made.still, name: "a.jpg", type: .jpeg, motion: made.film)); XCTAssertNil(i.forSharing().motion); XCTAssertNil(VaultItem.received(i, blobID: UUID(), digest: Data(), size: 1, expiresAt: nil).motion)
        let raw = try await v.data(i), copy = try await v.add(picture: raw, name: "edit.jpg", type: .jpeg, from: i, replacing: true); XCTAssertNil(copy.motion, "an edited copy could show in its motion what the edit hid")
        let film = i.motion!.id; try v.dropMotion(i.id); XCTAssertNil(v.item(i.id)?.motion); XCTAssertFalse(FileManager.default.fileExists(atPath: v.files.url(film).path)); let still = try await v.data(v.item(i.id)!); XCTAssertEqual(still, raw)
        // An index written before Live Photos existed still opens.
        var o = try JSONSerialization.jsonObject(with: JSONEncoder().encode(copy)) as! [String: Any]; o["motion"] = nil; XCTAssertEqual(try JSONDecoder().decode(VaultItem.self, from: JSONSerialization.data(withJSONObject: o)), copy)
    }
    func testBackupBringsTheMotionBackOrSaysSo() async throws {
        let m = manager(), (v, key) = try vault(m), made = try await TestSupport.livePhoto(), b = try Data(contentsOf: made.film), i = try await v.add(.init(url: made.still, name: "a.jpg", type: .jpeg, motion: made.film)), place = try folder("bk")
        try await BackupService.choose(place, for: v); try await BackupService.run(v, envelope: m.header().recovery); let film = place.appending(path: "\(BackupService.folderName(v.index.backupID))/blobs/\(i.motion!.id.uuidString)"); XCTAssertTrue(FileManager.default.fileExists(atPath: film.path)); let ok = try await BackupService.rehearse(v, key: key); XCTAssertEqual(ok.good, 2)
        let one = try BackupService.restore(from: place, key: key, pin: "111222", manager: manager("r1")); XCTAssertEqual(one.skipped, 0); let s = try VaultStore(root: manager("r1").root, session: one.session), back = s.index.items[0]; XCTAssertEqual(try s.files.reader(back.motion!.id).readAll(), b)
        var d = try Data(contentsOf: film); d[d.count - 1] ^= 1; try d.write(to: film)
        XCTAssertThrowsError(try BackupService.restore(from: place, key: key, pin: "111222", manager: manager("r2"))) { XCTAssertEqual($0 as? VaultError, .restoreIncomplete(1, of: 1)) }
        let two = try BackupService.restore(from: place, key: key, pin: "111222", manager: manager("r2"), allowMissing: true), left = try VaultStore(root: manager("r2").root, session: two.session).index.items; XCTAssertEqual(two.skipped, 1); XCTAssertEqual(left.count, 1); XCTAssertNil(left[0].motion)
        let fixed = try await BackupService.rehearse(v, key: key); XCTAssertEqual(fixed.repaired, 1); XCTAssertEqual(fixed.good, 1); XCTAssertEqual(try BackupService.restore(from: place, key: key, pin: "111222", manager: manager("r3")).skipped, 0)
    }
}
