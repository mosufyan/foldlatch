import CryptoKit
import UIKit
import XCTest
@testable import Foldlatch

final class VaultTests: XCTestCase {
    var root: URL!
    override func setUpWithError() throws {
        root = URL.cachesDirectory.appending(path: "t-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }
    func manager(_ name: String = "a") -> KeyManager { KeyManager(root: root.appending(path: name), iterations: 1000) }
    func file(_ data: Data, _ name: String = "f.txt") throws -> URL { let u = root.appending(path: UUID().uuidString + name); try data.write(to: u); return u }
    func png(_ seed: CGFloat = 0, size: Int = 600) -> Data {
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true
        return UIGraphicsImageRenderer(size: .init(width: size, height: size), format: f).pngData { c in
            UIColor.gray.setFill(); c.fill(CGRect(x: 0, y: 0, width: size, height: size))
            for i in 0..<12 { UIColor(hue: (CGFloat(i * 5 % 12) / 12 + seed).truncatingRemainder(dividingBy: 1), saturation: 1, brightness: i % 2 == 0 ? 1 : 0.3, alpha: 1).setFill(); c.fill(CGRect(x: i * size / 12, y: (i * 37) % (size / 2), width: size / 6, height: size)) }
        }
    }
    @MainActor func vault(_ m: KeyManager) throws -> (VaultStore, RecoveryKey) {
        let id = try Identity(), (s, k) = try m.create(pin: "135790", inboxPublicKey: id.agreement().publicKey.rawRepresentation)
        return (try VaultStore(root: m.root, session: s, identity: id), k)
    }

    // MARK: Files
    func testBlobRoundTripAndRandomAccess() throws {
        let key = SymmetricKey(size: .bits256)
        for n in [0, 1, BlobCipher.chunkSize - 1, BlobCipher.chunkSize, BlobCipher.chunkSize * 2 + 77] {
            let d = Data.random(n), id = UUID(), u = root.appending(path: "b\(n)")
            XCTAssertEqual(try BlobCipher.encrypt(from: file(d), to: u, id: id, key: key), Data(SHA256.hash(data: d)))
            let r = try BlobReader(url: u, id: id, key: key)
            XCTAssertEqual(try r.readAll(), d)
            if n > BlobCipher.chunkSize + 50 { XCTAssertEqual(try r.read(offset: BlobCipher.chunkSize - 20, count: 60), d[(BlobCipher.chunkSize - 20)..<(BlobCipher.chunkSize + 40)]) }
        }
    }
    func testTamperingIsDetected() throws {
        let key = SymmetricKey(size: .bits256), id = UUID(), u = root.appending(path: "b"), d = Data.random(BlobCipher.chunkSize * 2)
        try BlobCipher.encrypt(d, to: u, id: id, key: key); let good = try Data(contentsOf: u)
        func bad(_ x: Data) throws { try x.write(to: u); XCTAssertThrowsError(try BlobReader(url: u, id: id, key: key).readAll()) }
        var x = good; x[x.count - 40] ^= 1; try bad(x)
        x = good; x[31] ^= 1; try bad(x)
        try bad(good.dropLast(BlobCipher.chunkSize + 16)); try bad(good.prefix(20))
        let p = BlobCipher.prefixSize, c = BlobCipher.chunkSize + 16
        try bad(good[0..<p] + good[(p + c)..<(p + 2 * c)] + good[p..<(p + c)]) // chunks swapped
        try good.write(to: u)
        XCTAssertThrowsError(try BlobReader(url: u, id: UUID(), key: key)); XCTAssertThrowsError(try BlobReader(url: u, id: id, key: SymmetricKey(size: .bits256)))
    }

    // MARK: Keys
    func testPINDecoyAndRecovery() throws {
        let m = manager(), (s, k) = try m.create(pin: "135790", inboxPublicKey: Data())
        XCTAssertEqual(try m.unlock(pin: "135790").vaultID, s.vaultID)
        XCTAssertThrowsError(try m.unlock(pin: "135791")) { XCTAssertEqual($0 as? VaultError, .wrongPIN) }
        XCTAssertThrowsError(try m.createDecoy(pin: "135790")); XCTAssertThrowsError(try m.createDecoy(pin: "123"))
        XCTAssertEqual(try m.header().slots.map(\.count), [109, 109, 109])
        let d = try m.createDecoy(pin: "246802")
        XCTAssertEqual(try m.header().slots.map(\.count), [109, 109, 109])
        let opened = try m.unlock(pin: "246802")
        XCTAssertFalse(opened.isPrimary); XCTAssertEqual(opened.vaultID, d.vaultID); XCTAssertNotEqual(opened.masterKey, s.masterKey)
        XCTAssertThrowsError(try m.changePIN(for: opened, to: "135790"))
        try m.changePIN(for: s, to: "999111")
        XCTAssertThrowsError(try m.unlock(pin: "135790")); XCTAssertTrue(try m.unlock(pin: "999111").isPrimary); XCTAssertFalse(try m.unlock(pin: "246802").isPrimary)
        XCTAssertEqual(try m.unlock(recovery: RecoveryKey(text: k.text.lowercased())).masterKey, s.masterKey)
        let k2 = RecoveryKey(); try m.setRecoveryKey(RecoveryKey(), for: opened); XCTAssertNoThrow(try m.unlock(recovery: k)); try m.setRecoveryKey(k2, for: s)
        XCTAssertThrowsError(try m.unlock(recovery: k)); XCTAssertNoThrow(try m.unlock(recovery: k2))
        try m.rebind(s, pin: "777000"); XCTAssertEqual(try m.unlock(pin: "777000").vaultID, s.vaultID)
        try m.removeDecoy(); XCTAssertThrowsError(try m.unlock(pin: "246802"))
    }
    func testRecoveryKeyText() throws {
        for _ in 0..<50 { let k = RecoveryKey(); XCTAssertEqual(k.text.count, 69); XCTAssertEqual(try RecoveryKey(text: k.text), k) }
        var t = Array(RecoveryKey().text); t[0] = t[0] == "7" ? "8" : "7"
        XCTAssertThrowsError(try RecoveryKey(text: String(t))); XCTAssertThrowsError(try RecoveryKey(text: ""))
    }
    func testRecoverySheetsNeedAnyTwo() throws {
        let k = RecoveryKey(), s = RecoverySheets.split(k)
        for (a, b) in [(0, 1), (0, 2), (1, 2), (2, 0)] { XCTAssertEqual(try RecoverySheets.combine(s[a], s[b]), k) }
        XCTAssertThrowsError(try RecoverySheets.combine(s[0], s[0])); XCTAssertThrowsError(try RecoverySheets.combine(s[0], "nonsense"))
        let other = RecoverySheets.split(RecoveryKey()); XCTAssertThrowsError(try RecoverySheets.combine(s[0], other[1]))
        XCTAssertThrowsError(try RecoverySheets.combine("A-\(s[0].dropFirst(2))", "B-\(s[0].dropFirst(2))"))
    }
    func testLockoutIgnoresClockAndRestarts() {
        var l = Lockout(); for _ in 0..<4 { l.fail(at: 100) }; XCTAssertEqual(l.remaining(at: 100), 0)
        l.fail(at: 100); XCTAssertEqual(l.remaining(at: 110), 20); XCTAssertEqual(l.remaining(at: 5), 30); XCTAssertEqual(l.remaining(at: 36), 0)
        var saved = Lockout(failures: 5, stamp: 2_000_000); saved.rebase(at: 10); XCTAssertEqual(saved.stamp, 10); XCTAssertEqual(saved.remaining(at: 41), 0)
    }

    // MARK: Store
    @MainActor func testImportReloadSearchTrash() async throws {
        let m = manager(), (v, _) = try vault(m)
        let a = try v.createAlbum("Trips")
        let i = try await v.add(.init(url: file(Data("passport number 4471".utf8)), name: "id.txt", type: .plainText), to: a.id)
        let p = try await v.add(.init(url: file(png()), name: "p.png", type: .png))
        XCTAssertEqual(p.width, 600); XCTAssertNotNil(p.thumbID)
        let raw = try FileManager.default.subpathsOfDirectory(atPath: m.root.path).compactMap { try? Data(contentsOf: m.root.appending(path: $0)) }
        for needle in ["passport", "Trips", "id.txt"] { XCTAssertFalse(raw.contains { $0.range(of: Data(needle.utf8)) != nil }) }
        let again = try VaultStore(root: m.root, session: m.unlock(pin: "135790"))
        XCTAssertEqual(again.index.items.count, 2); XCTAssertEqual(again.search("passport").map(\.id), [i.id])
        let text = try await again.data(i); XCTAssertEqual(text, Data("passport number 4471".utf8))
        try again.moveToTrash([i.id]); XCTAssertTrue(again.search("passport").isEmpty)
        again.purge(now: .now.addingTimeInterval(29 * 86_400)); XCTAssertEqual(again.trash.count, 1)
        again.purge(now: .now.addingTimeInterval(31 * 86_400)); XCTAssertEqual(again.trash.count, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: again.files.url(i.blobID).path))
    }
    @MainActor func testDamagedIndexNeverLooksEmpty() async throws {
        let m = manager(), (v, _) = try vault(m)
        for n in 0..<3 { try await v.add(.init(url: file(Data([UInt8(n)])), name: "\(n)", type: .data)) }
        let idx = v.files.directory.appending(path: "index.bin"); try Data.random(200).write(to: idx)
        let back = try VaultStore(root: m.root, session: v.session)
        XCTAssertTrue(back.openedFromPrevious); XCTAssertEqual(back.index.items.count, 2); XCTAssertEqual(back.files.storedIDs().count, 3)
        try back.createAlbum("after"); XCTAssertNoThrow(try back.files.openIndex(Data(contentsOf: v.files.directory.appending(path: "index.previous"))))
        let found = try await back.rescue(); XCTAssertEqual(found, 1); XCTAssertEqual(try VaultStore(root: m.root, session: v.session).index.items.count, 3)
        try Data().write(to: idx); try Data().write(to: v.files.directory.appending(path: "index.previous"))
        XCTAssertThrowsError(try VaultStore(root: m.root, session: v.session))
        try FileManager.default.removeItem(at: idx); try FileManager.default.removeItem(at: v.files.directory.appending(path: "index.previous"))
        XCTAssertThrowsError(try VaultStore(root: m.root, session: v.session))
    }
    @MainActor func testClosedVaultRefusesWrites() async throws {
        let (v, _) = try vault(manager()); v.close()
        do { try await v.add(.init(url: file(Data([1])), name: "x", type: .data)); XCTFail() } catch { XCTAssertEqual(error as? VaultError, .closed) }
        XCTAssertThrowsError(try v.createAlbum("x"))
    }
    @MainActor func testLockedAlbumHidesItems() async throws {
        Keychain.delete(Lockout.albums); defer { Keychain.delete(Lockout.albums) }
        let m = manager(), (v, k) = try vault(m), a = try v.createAlbum("Quiet"); try v.setUpTravel(k, manager: m)
        let i = try await v.add(.init(url: file(Data("secretword".utf8)), name: "s.txt", type: .plainText), to: a.id)
        try await v.lockAlbum(a.id, pin: "1212")
        XCTAssertTrue(v.visible.isEmpty); XCTAssertTrue(v.search("secretword").isEmpty)
        do { try await v.openAlbum(a.id, pin: "0000"); XCTFail() } catch {}
        do { try await v.unlockAlbum(a.id); XCTFail() } catch {}
        try await v.openAlbum(a.id, pin: "1212"); XCTAssertEqual(v.visible.map(\.id), [i.id])
    }
    /// Wrong album PINs are remembered outside the vault, so locking and reopening it gives no fresh tries.
    @MainActor func testAlbumGuessesSurviveReopening() async throws {
        Keychain.delete(Lockout.albums); defer { Keychain.delete(Lockout.albums) }
        let m = manager(), (v, k) = try vault(m), a = try v.createAlbum("Quiet"); try v.setUpTravel(k, manager: m); try await v.lockAlbum(a.id, pin: "121212")
        for _ in 0..<5 { do { try await v.openAlbum(a.id, pin: "000000"); XCTFail() } catch { XCTAssertEqual(error as? VaultError, .wrongPIN) } }
        do { try await v.openAlbum(a.id, pin: "121212"); XCTFail("even the right PIN waits") } catch { XCTAssertEqual(error as? VaultError, .lockedOut) }
        XCTAssertEqual(Lockout.load(Lockout.albums)?.failures, 5, "kept in the Keychain, not in the open vault")
        XCTAssertTrue(Data([1, 2, 3]).sameBytes(as: Data([1, 2, 3]))); XCTAssertFalse(Data([1, 2, 3]).sameBytes(as: Data([1, 2, 4]))); XCTAssertFalse(Data([1]).sameBytes(as: Data([1, 1])))
    }
    @MainActor func testDuplicatesAndExportNames() async throws {
        let (v, _) = try vault(manager())
        let a = try await v.add(.init(url: file(png()), name: "a.png", type: .png))
        let jpg = UIImage(data: png())!.jpegData(compressionQuality: 0.7)!
        let b = try await v.add(.init(url: file(jpg), name: "a.png", type: .jpeg))
        try await v.add(.init(url: file(Data("other".utf8)), name: "../a.png", type: .plainText))
        XCTAssertEqual(v.duplicates().map { Set($0.map(\.id)) }, [[a.id, b.id]])
        let out = root.appending(path: "out"); try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let urls = try await v.export(v.visible, to: out).urls
        XCTAssertEqual(Set(urls.map(\.lastPathComponent)).count, 3)
        XCTAssertTrue(urls.allSatisfy { $0.deletingLastPathComponent().resolvingSymlinksInPath().path == out.resolvingSymlinksInPath().path })
    }

    @MainActor func testRecordsAndSelfDelete() async throws {
        let m = manager(), (v, _) = try vault(m); var r = PrivateRecord.blank(.login); r.title = "Bank"; r.set("Password", "hunter-two")
        try v.save(r); try v.save(r)
        let i = try await v.add(.init(url: file(Data([1])), name: "t", type: .data)); try v.setExpiry([i.id], .now.addingTimeInterval(60))
        XCTAssertFalse(v.item(i.id)!.isRestricted)
        let again = try VaultStore(root: m.root, session: v.session)
        XCTAssertEqual(again.index.records.count, 1); XCTAssertEqual(again.index.records[0].fields[2].value, "hunter-two")
        again.purge(now: .now.addingTimeInterval(61)); XCTAssertTrue(again.index.items.isEmpty)
    }

    // MARK: Sharing
    @MainActor func testShareReachesOnlyItsRecipient() async throws {
        let (a, _) = try vault(manager("a")), (b, _) = try vault(manager("b")), (c, _) = try vault(manager("c"))
        try await a.add(.init(url: file(png()), name: "gift.png", type: .png)); try a.setNote(a.visible[0].id, "private note")
        let bCard = try b.index.identity.card(name: "B"), aCard = try a.index.identity.card(name: "A")
        XCTAssertEqual(try ContactCard.decode(JSONEncoder().encode(bCard)), bCard)
        let url = try await a.share(a.visible, to: bCard, expiresAt: .now.addingTimeInterval(60))
        do { _ = try await c.receive(url); XCTFail() } catch { XCTAssertEqual(error as? VaultError, .notForYou) }
        let r1 = try await b.receive(url); XCTAssertFalse(r1.known)
        try b.update { $0.contacts.append(aCard) }
        let r2 = try await b.receive(url); XCTAssertTrue(r2.known); XCTAssertEqual(b.visible.count, 2)
        XCTAssertNil(b.visible[0].note); XCTAssertTrue(b.visible[0].isRestricted)
        let got = try await b.data(b.visible[0]), sent = try await a.data(a.visible[0]); XCTAssertEqual(got, sent)
        b.purge(now: .now.addingTimeInterval(61)); XCTAssertTrue(b.visible.isEmpty)
        var d = try Data(contentsOf: url); d[d.count - 5] ^= 1; try d.write(to: url)
        do { _ = try await b.receive(url); XCTFail() } catch { XCTAssertEqual(error as? VaultError, .damaged) }
        let old = try await a.share(a.visible, to: bCard, expiresAt: .now.addingTimeInterval(-1))
        do { _ = try await b.receive(old); XCTFail() } catch { XCTAssertEqual(error as? VaultError, .expired) }
    }

    @MainActor func testHostileShareValuesAreCleaned() throws {
        var i = VaultItem(kind: .video, filename: "../../x\n.mov", type: "public.movie", byteCount: 1, duration: 1e300, createdAt: Date(timeIntervalSince1970: 1e15), blobID: UUID(), digest: Data())
        i.favorite = true; i.albumID = UUID(); let r = VaultItem.received(i, blobID: UUID(), digest: Data(), size: 5, expiresAt: Date(timeIntervalSince1970: 1e18))
        XCTAssertNil(r.duration); XCTAssertLessThanOrEqual(r.createdAt, .now); XCTAssertEqual(r.filename, "x.mov"); XCTAssertNil(r.albumID); XCTAssertFalse(r.favorite); XCTAssertTrue(r.isRestricted); _ = r.expiresAt!.formatted()
        let key = SymmetricKey(size: .bits256), id = UUID(), u = root.appending(path: "huge")
        for n in [UInt64.max, UInt64(Int64.max), 1 << 40] { // correctly sealed by a sender who knows the key
            var h = BlobCipher.magic; h.append(id.data); h.appendInt(UInt32(BlobCipher.chunkSize)); h.appendInt(n)
            try (h + Seal.seal(Data.random(32), key, aad: h)).write(to: u); XCTAssertThrowsError(try BlobReader(url: u, id: id, key: key))
        }
    }
    /// A screen full of thumbnails once occupied every shared worker and froze the app, so nobody could unlock.
    @MainActor func testManyThumbnailsDoNotStarveOtherWork() async throws {
        let m = manager(), (v, _) = try vault(m); try await v.add(.init(url: file(png(), "t.png"), name: "t.png", type: .png))
        let item = v.visible[0]; XCTAssertNotNil(item.thumbID)
        for _ in 0..<5 {
            let fresh = try VaultStore(root: m.root, session: v.session), all = expectation(description: "thumbnails"), other = expectation(description: "other work"); all.expectedFulfillmentCount = 80
            for _ in 0..<80 { Task { let i = await fresh.thumbnail(item); XCTAssertNotNil(i); all.fulfill() } }
            Task.detached(priority: .userInitiated) { _ = try? KeyDerivation.pbkdf2("1", salt: Data(count: 16), iterations: 1000); other.fulfill() }
            await fulfillment(of: [other, all], timeout: 30)
        }
    }
    @MainActor func testLockWaitsForWorkInProgress() async throws {
        let m = manager(), (v, _) = try vault(m); let u = try file(png(), "cap.png")
        let t = Task { try await v.add(.init(url: u, name: "cap.png", type: .png)) }; await Task.yield()
        v.finishAndClose(); XCTAssertFalse(v.isClosed); _ = try await t.value; XCTAssertTrue(v.isClosed)
        XCTAssertEqual(try VaultStore(root: m.root, session: v.session).index.items.map(\.filename), ["cap.png"])
    }
    @MainActor func testOwnDateCanBeUndoneAndReceivedCannot() async throws {
        let (v, _) = try vault(manager()); let i = try await v.add(.init(url: file(Data([1])), name: "a", type: .data)); try v.update { $0.items[0].sharedBy = "B" }
        try v.setExpiry([i.id], .now.addingTimeInterval(99)); XCTAssertFalse(v.item(i.id)!.isRestricted); try v.setExpiry([i.id], nil); XCTAssertNil(v.item(i.id)!.expiresAt)
        try v.update { $0.items[0].restricted = true }; try v.setExpiry([i.id], .now); XCTAssertNil(v.item(i.id)!.expiresAt)
    }

    // MARK: Backup and break-ins
    /// A vault with one slimmed photo, its backup folder, and the original bytes.
    @MainActor func slimmed(_ m: KeyManager) async throws -> (VaultStore, RecoveryKey, URL, Data) {
        let (v, key) = try vault(m), folder = root.appending(path: "s-\(UUID().uuidString)"), big = png(0.3, size: 3000) + Data(count: 900_000)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try await v.add(.init(url: file(big, "big.png"), name: "big.png", type: .png)); try await BackupService.choose(folder, for: v); try await BackupService.run(v, envelope: m.header().recovery)
        let saved = try await BackupService.slim(v.visible[0], in: v); XCTAssertGreaterThan(saved, 0); return (v, key, folder, big)
    }
    @MainActor func testLosingTheOldFolderIsNotADeadEnd() async throws {
        let m = manager(), (v, _, folder, big) = try await slimmed(m), i = v.visible[0], next = root.appending(path: "next"), moved = root.appending(path: "moved")
        try FileManager.default.createDirectory(at: next, withIntermediateDirectories: true)
        // A half-copied original from an interrupted attempt must not be trusted.
        let partial = next.appending(path: "\(BackupService.folderName(v.index.backupID))/blobs/\(i.originalBlobID!.uuidString)")
        try FileManager.default.createDirectory(at: partial.deletingLastPathComponent(), withIntermediateDirectories: true); try Data([1, 2, 3]).write(to: partial)
        try await BackupService.choose(next, for: v); XCTAssertEqual(try v.files.reader(i.originalBlobID!, at: partial).readAll(), big)
        // The bookmark is dead, but the folder picked holds the originals.
        try FileManager.default.copyItem(at: next, to: moved); try FileManager.default.removeItem(at: next); try FileManager.default.removeItem(at: folder); try v.update { $0.backupBookmark = nil }
        try await BackupService.choose(moved, for: v); XCTAssertNotNil(v.visible[0].originalBlobID)
        // Nothing left anywhere: say so, change nothing, and go on only if told to.
        let empty = root.appending(path: "empty"); try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true); try FileManager.default.removeItem(at: moved)
        do { try await BackupService.choose(empty, for: v); XCTFail() } catch { XCTAssertEqual(error as? VaultError, .originalsMissing(1)) }; XCTAssertNotNil(v.visible[0].originalBlobID)
        try await BackupService.choose(empty, for: v, givingUp: true); try await BackupService.run(v, envelope: m.header().recovery)
        XCTAssertNil(v.visible[0].originalBlobID); XCTAssertEqual(v.visible[0].filename, "big.heic"); XCTAssertEqual(try v.files.reader(v.visible[0].blobID).digest(), v.visible[0].digest)
    }
    @MainActor func testUnreachableBackupStopsInsteadOfSkipping() async throws {
        let m = manager(), (v, key) = try vault(m), folder = root.appending(path: "c"); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let a = try await v.add(.init(url: file(Data("one".utf8)), name: "one", type: .data)); try await BackupService.choose(folder, for: v); try await BackupService.run(v, envelope: m.header().recovery)
        let blobs = folder.appending(path: "\(BackupService.folderName(v.index.backupID))/blobs"), blob = blobs.appending(path: a.blobID.uuidString), kept = try Data(contentsOf: blob)
        // Still in iCloud: only a placeholder is here.
        try FileManager.default.removeItem(at: blob); let waiting = blobs.appending(path: ".\(a.blobID.uuidString).icloud"); try Data().write(to: waiting)
        XCTAssertThrowsError(try BackupService.restore(from: folder, key: key, pin: "111222", manager: manager("o"), allowMissing: true)); XCTAssertFalse(manager("o").exists)
        // Refused.
        try FileManager.default.removeItem(at: waiting); try kept.write(to: blob); try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: blob.path)
        XCTAssertThrowsError(try BackupService.restore(from: folder, key: key, pin: "111222", manager: manager("o"), allowMissing: true)); XCTAssertFalse(manager("o").exists)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: blob.path)
        XCTAssertEqual(try BackupService.restore(from: folder, key: key, pin: "111222", manager: manager("o")).skipped, 0)
    }
    @MainActor func testExportSaysWhenOnlyTheSmallerCopyIsLeft() async throws {
        let (v, _, folder, _) = try await slimmed(manager()); try FileManager.default.removeItem(at: folder); try v.update { x in var i = x.items[0]; i.id = UUID(); i.filename = "big.jpg"; x.items.append(i) }
        let out = root.appending(path: "out"); try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let r = try await v.export(v.visible, to: out); XCTAssertEqual(r.smaller, 2); XCTAssertEqual(Set(r.urls.map(\.lastPathComponent)).count, 2); XCTAssertTrue(r.urls.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
    }
    @MainActor func testLeftoverPartialNeverReplacesAGoodOriginal() async throws {
        let m = manager(), (v, key, _, big) = try await slimmed(m), o = v.visible[0].originalBlobID!
        try Data([9]).write(to: v.files.url(o)); try await BackupService.run(v, envelope: m.header().recovery)
        let r = try await BackupService.rehearse(v, key: key); XCTAssertEqual(r.good, 1)
        try await BackupService.bringBack(v.visible[0], in: v); let d = try await v.data(v.visible[0]); XCTAssertEqual(d, big)
    }
    @MainActor func testRescueKeepsSmallPicturesAndNeverSweepsUnreadableFiles() async throws {
        let m = manager(), (v, _) = try vault(m); try v.createAlbum("a"); try v.createAlbum("b")
        let small = try await v.add(.init(url: file(png(size: 200), "small.png"), name: "small.png", type: .png)), odd = v.files.url(UUID()); try Data([1, 2, 3]).write(to: odd)
        try Data([0]).write(to: v.files.directory.appending(path: "index.bin"))
        let back = try VaultStore(root: m.root, session: v.session); XCTAssertTrue(back.openedFromPrevious)
        _ = try await back.rescue(); XCTAssertTrue(back.index.items.contains { $0.blobID == small.blobID }); XCTAssertEqual(back.index.needsRescue, true)
        let again = try VaultStore(root: m.root, session: v.session); XCTAssertTrue(FileManager.default.fileExists(atPath: odd.path)); let n = try await again.rescue(); XCTAssertEqual(n, 0)
    }

    // MARK: The app's own state
    @MainActor func testLockingStopsBackupsAndKeepsVaultsApart() async throws {
        let before = Lockout.load(); defer { try? before?.save() }; try Lockout().save()
        let m = manager(), (seed, _) = try vault(m), folder = root.appending(path: "bk"); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for n in 0..<3 { try await seed.add(.init(url: file(Data([UInt8(n)])), name: "\(n)", type: .data)) }; try await BackupService.choose(folder, for: seed); let decoy = try m.createDecoy(pin: "864209"); seed.close()
        let app = AppModel(m); try await app.unlock(pin: "135790"); let main = try XCTUnwrap(app.store); main.beginWork()
        let backup = Task { try await BackupService.run(main, envelope: m.header().recovery) }; await Task.yield(); app.lock()
        do { try await backup.value; XCTFail("a backup must stop when the vault locks") } catch { XCTAssertEqual(error as? VaultError, .closed) }
        app.tell("about the main vault", about: main.session.vaultID)
        // The decoy opens straight away even though the main vault is still saving, and shows nothing about it.
        try await app.unlock(pin: "864209"); XCTAssertEqual(app.store?.session.vaultID, decoy.vaultID); XCTAssertFalse(app.notices.contains { $0.vault == decoy.vaultID })
        // Four wrong PINs, the decoy PIN, and one more wrong PIN: the wait must still begin.
        app.lock(); for _ in 0..<4 { do { try await app.unlock(pin: "975310"); XCTFail() } catch {} }; try await app.unlock(pin: "864209"); app.lock(); XCTAssertEqual(app.lockout.failures, 4)
        // Coming back before the save ends carries on with the same copy.
        try await app.unlock(pin: "135790"); XCTAssertTrue(app.store === main); XCTAssertFalse(main.isClosing); app.lock(); XCTAssertFalse(main.isClosed); main.endWork(); XCTAssertTrue(main.isClosed)
        try await app.unlock(pin: "135790"); XCTAssertFalse(app.store === main); app.lock(); XCTAssertNil(app.store)
        for _ in 0..<5 { try? await app.unlock(pin: "975310") }; XCTAssertGreaterThan(app.lockedFor, 25)
        do { try await app.unlock(pin: "135790"); XCTFail("the wait applies to the right PIN too") } catch { XCTAssertEqual(error as? VaultError, .lockedOut) }
        XCTAssertGreaterThan(AppModel(m).lockedFor, 25)
    }
    /// "Choose a different PIN" confirms a guess, so trying main PINs from the decoy must run into the same wait.
    @MainActor func testDecoyCannotGuessTheMainPIN() async throws {
        let before = Lockout.load(); defer { try? before?.save() }; try Lockout().save()
        let m = manager(), (seed, _) = try vault(m); _ = try m.createDecoy(pin: "864209"); seed.close()
        let app = AppModel(m); try await app.unlock(pin: "864209"); let s = try XCTUnwrap(app.store).session; var pin = "864209", stopped = false
        for n in 0..<8 { let next = "70\(n)813"; do { try await app.changePIN(from: pin, to: next, for: s); pin = next } catch { XCTAssertEqual(error as? VaultError, .lockedOut); stopped = true; break } }
        XCTAssertTrue(stopped); app.lock()
    }
    @MainActor func testAlbumPINGuessesAreLimited() async throws {
        let m = manager(), (v, k) = try vault(m); try v.setUpTravel(k, manager: m); try v.createAlbum("x"); let id = v.index.albums[0].id; try await v.lockAlbum(id, pin: "1212")
        for _ in 0..<5 { do { try await v.openAlbum(id, pin: "0000"); XCTFail() } catch {} }
        do { try await v.openAlbum(id, pin: "1212"); XCTFail() } catch { XCTAssertEqual(error as? VaultError, .lockedOut) }
    }
    @MainActor func testBackupSurvivesDamageAndPicksNewest() async throws {
        let m = manager(), (v, key) = try vault(m), folder = root.appending(path: "c1"); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let a = try await v.add(.init(url: file(Data("one".utf8)), name: "one", type: .data)); try await BackupService.choose(folder, for: v); try await BackupService.run(v, envelope: m.header().recovery)
        try v.update { $0.backupID = UUID() }; let b = try await v.add(.init(url: file(Data("two".utf8)), name: "two", type: .data)); try await BackupService.run(v, envelope: m.header().recovery)
        let newest = folder.appending(path: BackupService.folderName(v.index.backupID)), blob = newest.appending(path: "blobs/\(a.blobID.uuidString)")
        var d = try Data(contentsOf: blob); d[d.count - 1] ^= 1; try d.write(to: blob)
        XCTAssertThrowsError(try BackupService.restore(from: folder, key: key, pin: "111222", manager: manager("r1"))) { XCTAssertEqual($0 as? VaultError, .restoreIncomplete(1, of: 2)) }; XCTAssertFalse(manager("r1").exists)
        let r = try BackupService.restore(from: folder, key: key, pin: "111222", manager: manager("r1"), allowMissing: true); XCTAssertEqual(r.skipped, 1)
        XCTAssertEqual(try VaultStore(root: manager("r1").root, session: r.session).index.items.map(\.id), [b.id])
        let fixed = try await BackupService.rehearse(v, key: key); XCTAssertEqual(fixed.repaired, 1); XCTAssertEqual(fixed.good, 1)
        XCTAssertEqual(try BackupService.restore(from: folder, key: key, pin: "111222", manager: manager("r2")).skipped, 0)
        try FileManager.default.removeItem(at: blob); v.files.remove(a.blobID)
        do { try await BackupService.run(v, envelope: m.header().recovery); XCTFail("must not claim success") } catch { XCTAssertEqual(error as? VaultError, .incompleteBackup(1)) }
    }
    @MainActor func testBackupRestoreAndSpaceSaver() async throws {
        let m = manager(), (v, key) = try vault(m), folder = root.appending(path: "cloud")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // A smooth scene with sensor-like grain, as in a real photo: large as PNG, small as HEIC.
        let side = 2400, ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let px = ctx.data!.assumingMemoryBound(to: UInt8.self); var g = SystemRandomNumberGenerator(), r0 = g.next()
        for n in 0..<(side * side * 4) { if n % 16 == 0 { r0 = g.next() }; px[n] = UInt8(40 + (n / (side * 4)) * 150 / side) + UInt8(truncatingIfNeeded: r0 >> UInt64((n % 16) * 4)) % 8 }
        let big = UIImage(cgImage: ctx.makeImage()!).pngData()!
        let i = try await v.add(.init(url: file(big), name: "big.png", type: .png))
        try await BackupService.choose(folder, for: v)
        do { _ = try await BackupService.slim(i, in: v); XCTFail("must not slim before backup") } catch { XCTAssertEqual(error as? VaultError, .backupUnavailable) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: v.files.url(i.blobID).path))
        try await BackupService.run(v, envelope: m.header().recovery)
        let saved = try await BackupService.slim(i, in: v); XCTAssertGreaterThan(saved, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: v.files.url(i.blobID).path))
        try await BackupService.run(v, envelope: m.header().recovery) // must keep the original in the backup
        let checked = try await BackupService.rehearse(v, key: key); XCTAssertEqual(checked.good, 1)
        XCTAssertThrowsError(try BackupService.restore(from: folder, key: RecoveryKey(), pin: "111222", manager: manager("x")))
        let n = manager("n"), s = try BackupService.restore(from: folder, key: key, pin: "111222", manager: n).session
        let r = try VaultStore(root: n.root, session: s), got = try await r.data(r.visible[0])
        XCTAssertEqual(got, big); XCTAssertEqual(try n.unlock(pin: "111222").vaultID, s.vaultID); XCTAssertNotEqual(r.index.backupID, v.index.backupID)
        try await BackupService.bringBack(v.visible[0], in: v); let orig = try await v.data(v.visible[0]); XCTAssertEqual(orig, big)
        _ = try await BackupService.slim(v.visible[0], in: v); let second = root.appending(path: "cloud2"), out = root.appending(path: "exp")
        for d in [second, out] { try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
        let full = try await v.export(v.visible, to: out); XCTAssertEqual(try Data(contentsOf: full.urls[0]), big)
        try await BackupService.choose(second, for: v); try FileManager.default.removeItem(at: folder); try await BackupService.run(v, envelope: m.header().recovery)
        let q = manager("q"), z = try BackupService.restore(from: second, key: key, pin: "111222", manager: q); XCTAssertEqual(z.skipped, 0)
        let moved = try VaultStore(root: q.root, session: z.session), whole = try await moved.data(moved.visible[0]); XCTAssertEqual(whole, big)
    }
    /// What is made from a locked album stays behind its PIN, and goes when the first of its parts would.
    @MainActor func testWhatIsMadeFromALockedAlbumStaysThere() async throws {
        Keychain.delete(Lockout.albums); defer { Keychain.delete(Lockout.albums) }
        let m = manager(), (v, k) = try vault(m); try v.setUpTravel(k, manager: m); try v.createAlbum("Shut"); let album = v.index.albums[0].id
        func photo(_ to: UUID?) async throws -> VaultItem { try await v.add(picture: XCTUnwrap(UIGraphicsImageRenderer(size: .init(width: 40, height: 40)).image { c in UIColor(hue: .random(in: 0...1), saturation: 1, brightness: 1, alpha: 1).setFill(); c.fill(.init(x: 0, y: 0, width: 40, height: 40)) }.pngData()), name: "a.png", type: .png, to: to) }
        let free = try await photo(nil), inside = try await photo(album), soon = Date.now.addingTimeInterval(3600), later = Date.now.addingTimeInterval(9000)
        try v.setExpiry([free.id], later); try v.setExpiry([inside.id], soon); try await v.lockAlbum(album, pin: "1212"); try await v.openAlbum(album, pin: "1212")
        let made = try await photo(nil); try v.shelter(made, for: [free, inside]); v.closeAllAlbums()
        XCTAssertEqual(v.item(made.id)?.albumID, album); XCTAssertEqual(v.item(made.id)?.expiresAt, soon); XCTAssertFalse(v.visible.contains { $0.id == made.id })
        let plain = try await photo(nil), more = try await photo(nil); try v.shelter(more, for: [plain]); XCTAssertNil(v.item(more.id)?.albumID); XCTAssertNil(v.item(more.id)?.expiresAt)
    }
    func testBreakInLogNeedsVaultKey() throws {
        let id = try Identity(), log = BreakInLog(root: root)
        for n in 0..<55 { try log.record(photo: Data([UInt8(n)]), publicKey: id.agreement().publicKey.rawRepresentation, date: Date(timeIntervalSince1970: Double(n))) }
        XCTAssertEqual(log.read(id).count, 50); XCTAssertEqual(log.read(id).first?.photo, Data([54])); XCTAssertTrue(log.read(try Identity()).isEmpty)
    }
}
