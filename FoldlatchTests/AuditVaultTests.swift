import AVFoundation
import CryptoKit
import ImageIO
import PDFKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import Foldlatch

/// The December audit of the vault, travel mode, backups and locking: each defect it found, and the behaviour that must stay.
final class AuditVaultTests: XCTestCase {
    var root: URL!
    var lockout: Lockout?
    var settings: [String: Any]?
    let pin = "135790", wrong = "975310"
    override func setUpWithError() throws {
        root = URL.cachesDirectory.appending(path: "t-\(UUID().uuidString)"); try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        Keychain.delete(Lockout.albums); lockout = Lockout.load(); try Lockout().save(); settings = Bundle.main.bundleIdentifier.flatMap(UserDefaults.standard.persistentDomain)
    }
    override func tearDown() {
        try? FileManager.default.removeItem(at: root); Keychain.delete(Lockout.albums); try? (lockout ?? Lockout()).save()
        if let id = Bundle.main.bundleIdentifier { UserDefaults.standard.setPersistentDomain(settings ?? [:], forName: id) }
    }
    func startOver() throws { tearDown(); try setUpWithError() }
    func manager(_ name: String = "a") -> KeyManager { KeyManager(root: root.appending(path: name), iterations: 1000) }
    func folder(_ name: String = "cloud") throws -> URL { let u = root.appending(path: name); try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true); return u }
    func file(_ d: Data, _ name: String = "f.bin") throws -> URL { let u = root.appending(path: UUID().uuidString + name); try d.write(to: u); return u }
    func big() -> Data {
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true
        return UIGraphicsImageRenderer(size: .init(width: 3000, height: 3000), format: f).pngData { c in for i in 0..<12 { UIColor(hue: CGFloat(i) / 12, saturation: 1, brightness: 1, alpha: 1).setFill(); c.fill(.init(x: i * 250, y: 0, width: 250, height: 3000)) } } + Data(count: 900_000)
    }
    @MainActor func vault(_ m: KeyManager) throws -> (VaultStore, RecoveryKey) {
        let id = try Identity(), (s, k) = try m.create(pin: pin, inboxPublicKey: id.agreement().publicKey.rawRepresentation), v = try VaultStore(root: m.root, session: s, identity: id)
        try v.setUpTravel(k, manager: m); return (v, k)
    }
    @MainActor @discardableResult func put(_ v: VaultStore, _ text: String, _ name: String = "a.bin", in album: UUID? = nil) async throws -> VaultItem { try await v.add(.init(url: file(Data(text.utf8)), name: name, type: .data), to: album) }
    @MainActor func backUp(_ v: VaultStore, _ m: KeyManager) async throws { try await BackupService.run(v, envelope: m.header().recovery) }
    @MainActor func copy(_ id: UUID, _ v: VaultStore, _ f: URL) -> URL { f.appending(path: "\(BackupService.folderName(v.index.backupID))/blobs/\(id.uuidString)") }
    @MainActor func own(_ v: VaultStore, _ id: UUID, _ u: URL) -> Bool { (try? v.files.ownReader(id, at: u)) != nil }
    @MainActor func restore(_ f: URL, _ k: RecoveryKey, missing: Bool = false) throws -> (v: VaultStore, skipped: Int, m: KeyManager) {
        let n = manager("r-\(UUID().uuidString)"), r = try BackupService.restore(from: f, key: k, pin: "118822", manager: n, allowMissing: missing); return (try VaultStore(root: n.root, session: r.session), r.skipped, n)
    }
    @MainActor func expect(_ want: VaultError, _ why: String = "", file: StaticString = #filePath, line: UInt = #line, _ work: () async throws -> Void) async {
        do { try await work(); XCTFail("expected \(want) \(why)", file: file, line: line) } catch { XCTAssertEqual(error as? VaultError, want, why, file: file, line: line) }
    }

    // MARK: 1. Travel mode and the backup

    @MainActor func testWhatWasFirstBackedUpWhileAwayRestoresAfterComingHome() async throws {
        let m = manager(), (v, k) = try vault(m), f = try folder(), trips = try v.createAlbum("Trips").id
        let old = try await put(v, "backed up before", in: trips); try await BackupService.choose(f, for: v); try await backUp(v, m)
        let new = try await put(v, "never backed up", in: trips)
        let sealed = try await v.leave(albums: [trips], records: false); XCTAssertTrue(sealed); try await backUp(v, m)
        for i in [old, new] { XCTAssertTrue(FileManager.default.fileExists(atPath: copy(i.blobID, v, f).path)); XCTAssertFalse(own(v, i.blobID, copy(i.blobID, v, f)), "while away, the vault's key must not open the folder's copy either") }
        // Restored while away, it all still comes back with the recovery key.
        let away = try restore(f, k); XCTAssertEqual(away.skipped, 0); XCTAssertNotNil(away.v.index.travel); try await away.v.bringBack(k)
        let there = try await away.v.data(XCTUnwrap(away.v.item(new.id))); XCTAssertEqual(there, Data("never backed up".utf8))
        try await v.bringBack(k); try await backUp(v, m)
        let home = try restore(f, k); XCTAssertEqual(home.skipped, 0)
        for (i, t) in [(old, "backed up before"), (new, "never backed up")] { let d = try await home.v.data(XCTUnwrap(home.v.item(i.id))); XCTAssertEqual(d, Data(t.utf8)) }
        XCTAssertNil(v.index.rekeyed, "nothing is left waiting")
    }
    /// An earlier version came home without telling the backup, so its copies are compared once.
    @MainActor func testABackupLeftBehindByAnEarlierVersionIsPutRight() async throws {
        let m = manager(), (v, k) = try vault(m), f = try folder(), i = try await put(v, "hello"); try await BackupService.choose(f, for: v); try await backUp(v, m)
        XCTAssertTrue(try BlobCipher.rewrap(copy(i.blobID, v, f), id: i.blobID, from: v.session.key("files"), to: SymmetricKey(size: .bits256)))
        try v.update { $0.aligned = nil; $0.rekeyed = nil }; try await backUp(v, m)
        XCTAssertTrue(own(v, i.blobID, copy(i.blobID, v, f))); XCTAssertEqual(try restore(f, k).skipped, 0); XCTAssertEqual(v.index.aligned, true)
    }
    @MainActor func testAnOriginalInTheFolderLeavesAndComesBackToo() async throws {
        let m = manager(), (v, k) = try vault(m), f = try folder(), a = try v.createAlbum("Trips").id, d = big()
        let i = try await v.add(.init(url: file(d, "big.png"), name: "big.png", type: .png), to: a); try await BackupService.choose(f, for: v); try await backUp(v, m)
        let freed = try await BackupService.slim(i, in: v); XCTAssertGreaterThan(freed, 0); try await backUp(v, m)
        let o = try XCTUnwrap(v.item(i.id)?.originalBlobID); XCTAssertTrue(own(v, o, copy(o, v, f)))
        try await v.leave(albums: [a], records: false); XCTAssertNotNil(v.index.travel?.farKey); try await backUp(v, m)
        XCTAssertFalse(own(v, o, copy(o, v, f))); XCTAssertNil(v.index.travel?.farKey, "forgotten once it has done its work")
        let there = try restore(f, k); XCTAssertEqual(there.skipped, 0); XCTAssertNil(there.v.index.travel?.farKey)
        try await there.v.bringBack(k); try await BackupService.choose(folder("second"), for: there.v); try await backUp(there.v, there.m)
        try await BackupService.bringBack(XCTUnwrap(there.v.item(i.id)), in: there.v); let far = try await there.v.data(XCTUnwrap(there.v.item(i.id))); XCTAssertEqual(far, d)
        try await v.bringBack(k); try await BackupService.bringBack(XCTUnwrap(v.item(i.id)), in: v); let near = try await v.data(XCTUnwrap(v.item(i.id))); XCTAssertEqual(near, d)
        try await backUp(v, m); XCTAssertEqual(try restore(f, k).skipped, 0)
    }

    // MARK: 2. A new recovery key

    @MainActor func testANewRecoveryKeyWaitsUntilEverythingIsBack() async throws {
        let m = manager(), (v, k) = try vault(m), a = try v.createAlbum("Trips").id; try await put(v, "x", in: a); try await v.leave(albums: [a], records: false)
        let next = RecoveryKey(), pub = v.index.travelKey
        XCTAssertThrowsError(try v.replaceRecovery(next, manager: m)) { XCTAssertTrue($0.localizedDescription.contains("Travel mode")) }
        XCTAssertThrowsError(try v.adoptRecovery(next)); XCTAssertEqual(v.index.travelKey, pub); XCTAssertNoThrow(try m.unlock(recovery: k), "nothing was changed")
        try await v.bringBack(k); try v.replaceRecovery(next, manager: m)
        XCTAssertNoThrow(try m.unlock(recovery: next)); XCTAssertThrowsError(try m.unlock(recovery: k)); XCTAssertNotEqual(v.index.travelKey, pub)
    }
    @MainActor func testANewRecoveryKeyEndsEmergencyAccess() throws {
        let m = manager(), (v, _) = try vault(m); try v.update { $0.trusted = TrustSet(id: "t", owner: "o", talk: UUID(), days: 7, made: .now, server: URL(string: "http://127.0.0.1:9")!, name: "Ana", mailed: false) }
        try v.replaceRecovery(RecoveryKey(), manager: m); XCTAssertNil(v.index.trusted); XCTAssertEqual(v.index.trustEnding?.map(\.id), ["t"], "still to be deleted from the relay")
        try v.replaceRecovery(RecoveryKey(), manager: m); XCTAssertEqual(v.index.trustEnding?.count, 1)
    }
    /// An earlier version let it happen. The old key still brings things back, and the new one says so.
    @MainActor func testAKeyChangedWhileAwayExplainsWhichOneIsNeeded() async throws {
        let m = manager(), (v, k) = try vault(m), a = try v.createAlbum("Trips").id; try await put(v, "x", in: a); try await v.leave(albums: [a], records: false)
        let next = RecoveryKey(), pub = try Travel.key(next).publicKey.rawRepresentation; try m.setRecoveryKey(next, for: v.session); try v.update { $0.travelKey = pub }
        do { try await v.bringBack(next); XCTFail() } catch { XCTAssertTrue(error.localizedDescription.contains("earlier recovery key")) }
        await expect(.wrongRecoveryKey) { try await v.bringBack(RecoveryKey()) }
        XCTAssertNotNil(v.index.travel); try await v.bringBack(k); XCTAssertEqual(v.index.items.count, 1)
    }

    // MARK: 3. Restoring while something is left behind

    @MainActor func testAMissingTravelFileIsReportedAndTheRestIsKept() async throws {
        let m = manager(), (v, k) = try vault(m), f = try folder(), a = try v.createAlbum("Trips").id, lost = try await put(v, "lost", in: a), kept = try await put(v, "kept", in: a); try await put(v, "home")
        try await BackupService.choose(f, for: v); try await v.leave(albums: [a], records: false); try await backUp(v, m)
        try FileManager.default.removeItem(at: copy(lost.blobID, v, f))
        XCTAssertThrowsError(try restore(f, k)) { XCTAssertEqual($0 as? VaultError, .restoreIncomplete(1, of: 3)) }
        let r = try restore(f, k, missing: true); XCTAssertEqual(r.skipped, 1); XCTAssertNotNil(r.v.index.travel); try await r.v.bringBack(k)
        let d = try await r.v.data(XCTUnwrap(r.v.item(kept.id))); XCTAssertEqual(d, Data("kept".utf8))
    }
    @MainActor func testATravelFileStillInICloudStopsTheRestore() async throws {
        let m = manager(), (v, k) = try vault(m), f = try folder(), a = try v.createAlbum("Trips").id, i = try await put(v, "away", in: a)
        try await BackupService.choose(f, for: v); try await v.leave(albums: [a], records: false); try await backUp(v, m)
        let u = copy(i.blobID, v, f), marker = u.deletingLastPathComponent().appending(path: ".\(u.lastPathComponent).icloud"); try FileManager.default.moveItem(at: u, to: marker)
        XCTAssertThrowsError(try restore(f, k, missing: true), "even when some may be missing") { XCTAssertNotEqual($0 as? VaultError, .restoreIncomplete(1, of: 1)) }
        try FileManager.default.moveItem(at: marker, to: u); XCTAssertEqual(try restore(f, k).skipped, 0)
    }
    @MainActor func testALostPackIsCountedNotHidden() async throws {
        let m = manager(), (v, k) = try vault(m), f = try folder(), a = try v.createAlbum("Trips").id; try await put(v, "one", in: a); try await put(v, "two", in: a)
        try await BackupService.choose(f, for: v); try await v.leave(albums: [a], records: false); try await backUp(v, m); try FileManager.default.removeItem(at: copy(XCTUnwrap(v.index.travel).pack, v, f))
        XCTAssertThrowsError(try restore(f, k)) { XCTAssertEqual($0 as? VaultError, .restoreIncomplete(2, of: 2)) }; XCTAssertNil(try restore(f, k, missing: true).v.index.travel)
    }

    // MARK: 4. Where an import goes

    @MainActor func testAnImportKeepsTheAlbumItBeganWith() async throws {
        let (v, _) = try vault(manager()), a = try v.createAlbum("Quiet").id, importer = Importer(); importer.album = a
        let one = try file(Data("1".utf8)), two = try file(Data("2".utf8))
        await importer.run([(nil, { .init(file: one) }), (nil, { await MainActor.run { importer.album = nil }; return .init(file: two) })], into: v)
        XCTAssertEqual(v.index.items.map(\.albumID), [a, a])
        let three = try file(Data("3".utf8)); await importer.run([(nil, { .init(file: three) })], into: v); XCTAssertNil(v.index.items.last?.albumID, "the next import uses the new choice")
    }

    // MARK: 5. Guessing an album's PIN

    @MainActor func testOpeningOneAlbumDoesNotForgiveGuessesAtAnother() async throws {
        let (v, _) = try vault(manager()), a = try v.createAlbum("A").id, b = try v.createAlbum("B").id; try await v.lockAlbum(a, pin: "482160"); try await v.lockAlbum(b, pin: "222333")
        for _ in 0..<4 { await expect(.wrongPIN) { try await v.openAlbum(a, pin: self.wrong) } }
        try await v.openAlbum(b, pin: "222333"); await expect(.wrongPIN) { try await v.openAlbum(a, pin: self.wrong) }
        await expect(.lockedOut) { try await v.openAlbum(a, pin: "482160") }
        v.closeAlbum(b); try await v.openAlbum(b, pin: "222333"); await expect(.lockedOut, "still") { try await v.openAlbum(a, pin: "482160") }
    }
    func testAlbumCountsReadOldOnesAndSurviveARestart() throws {
        let a = UUID(), b = UUID()
        try Keychain.set(Data(#"{"failures":5,"stamp":1000}"#.utf8), Lockout.albums)
        XCTAssertThrowsError(try Lockout.tryAlbum(a, at: 1001)) { XCTAssertEqual($0 as? VaultError, .lockedOut) }; XCTAssertThrowsError(try Lockout.tryAlbum(b, at: 1002), "trying one doesn't free the others")
        // After a restart the clock begins again: the wait does too, and it does end.
        XCTAssertThrowsError(try Lockout.tryAlbum(a, at: 10)); XCTAssertThrowsError(try Lockout.tryAlbum(a, at: 30)); XCTAssertNoThrow(try Lockout.tryAlbum(a, at: 41))
        XCTAssertEqual(Lockout.load(Lockout.albums)?.failures, 6); Lockout.clearAlbum(b); XCTAssertEqual(Lockout.load(Lockout.albums)?.failures, 6); Lockout.clearAlbum(a); XCTAssertEqual(Lockout.load(Lockout.albums)?.failures, 0)
    }

    // MARK: 6. PIN and face together

    /// The app with its main vault needing `face`, locked.
    @MainActor func both() throws -> (AppModel, KeyManager, Data) {
        let m = manager(), (v, _) = try vault(m), face = Data.random(32); try m.changePIN(for: v.session, to: pin, face: face); v.close(); XCTAssertTrue(m.needsFace)
        let app = AppModel(m); app.prefs.eraseAfter = 0; app.prefs.breakIn = false; return (app, m, face)
    }
    @MainActor func testAChangedFaceNeverCountsTowardErasingButTheWaitGrows() async throws {
        let (app, m, face) = try both(); app.prefs.eraseAfter = 1; app.prefs.breakIn = true; app.testFace = .gone
        for p in [pin, wrong, pin, wrong, pin] { await expect(.wrongPIN, "the same answer for every PIN") { try await app.unlock(pin: p) } }
        XCTAssertEqual(app.lockout.strikes ?? 0, 0); XCTAssertEqual(app.lockout.failures, 5); XCTAssertGreaterThan(app.lockedFor, 25); XCTAssertTrue(m.exists)
        for _ in 0..<100 { if app.log.count(since: 0) > 0 { break }; try await Task.sleep(for: .milliseconds(50)) }; XCTAssertGreaterThan(app.log.count(since: 0), 0, "attempts are still recorded")
        try Lockout().save(); let again = AppModel(m); again.testFace = .secret(face); try await again.unlock(pin: pin); XCTAssertNotNil(again.store); again.lock()
    }
    @MainActor func testACancelledFaceStillCounts() async throws {
        let (app, _, _) = try both(); app.testFace = .refused
        for p in [pin, wrong] { await expect(.wrongPIN) { try await app.unlock(pin: p) } }; XCTAssertEqual(app.lockout.strikes, 2)
        await expect(.wrongPIN) { try await app.unlock(pin: self.wrong, pad: false) }; XCTAssertEqual(app.lockout.strikes, 2, "a cover's search never counts")
    }
    @MainActor func testErasingAfterWrongPINsStillWorksWhenTheFaceIsCancelled() async throws {
        let (app, m, _) = try both(); app.prefs.eraseAfter = 2; app.testFace = .refused
        await expect(.wrongPIN) { try await app.unlock(pin: self.wrong) }; XCTAssertTrue(m.exists); try await app.unlock(pin: wrong); XCTAssertFalse(m.exists)
    }
    @MainActor func testTheErasePINWorksWhateverTheFaceSays() async throws {
        for face in [SecondFactor.Answer.gone, .refused] {
            try startOver(); let (app, m, _) = try both(); try m.createErase(pin: "520741"); app.testFace = face
            try await app.unlock(pin: "520741"); XCTAssertFalse(m.exists); XCTAssertNil(app.store)
        }
    }
    func testOnlyAMissingSecretCountsAsAChangedFace() {
        XCTAssertTrue(SecondFactor.Answer(errSecItemNotFound, nil).isGone); XCTAssertEqual(SecondFactor.Answer(errSecSuccess, Data([1])).data, Data([1]))
        for s in [errSecUserCanceled, errSecAuthFailed, errSecInteractionNotAllowed, errSecNotAvailable, errSecSuccess] { let a = SecondFactor.Answer(s, nil); XCTAssertFalse(a.isGone); XCTAssertNil(a.data) }
    }

    // MARK: 7. Sealing that was interrupted

    @MainActor func testSealingCutShortIsFinishedLater() async throws {
        let m = manager(), (v, k) = try vault(m), a = try v.createAlbum("Trips").id, i = try await put(v, "away", in: a); try await v.leave(albums: [a], records: false)
        XCTAssertNil(v.index.travel?.pending); let open = await v.leftOpen(); XCTAssertFalse(open)
        for n in ["index.bin", "index.previous"] { XCTAssertNil(try v.files.openIndex(Data(contentsOf: v.files.directory.appending(path: n))).travel?.pending, "no copy of the index keeps the key") }
        // As if the app had been stopped before this file was reached.
        let one = SymmetricKey(data: try Travel.open(Data(contentsOf: v.files.url(XCTUnwrap(v.index.travel).pack)), k).fileKey)
        XCTAssertTrue(try v.files.rewrap(i.blobID, from: one)); try v.update { $0.travel?.pending = one.bytes }; XCTAssertTrue(own(v, i.blobID, v.files.url(i.blobID)))
        let again = try VaultStore(root: m.root, session: v.session), done = await again.finishLeaving(); XCTAssertTrue(done)
        XCTAssertThrowsError(try again.files.reader(i.blobID)); XCTAssertNil(again.index.travel?.pending); try await again.bringBack(k)
        let d = try await again.data(XCTUnwrap(again.item(i.id))); XCTAssertEqual(d, Data("away".utf8))
    }
    @MainActor func testAFileThatCannotBeSealedIsNotCalledDone() async throws {
        let (v, k) = try vault(manager()), a = try v.createAlbum("Trips").id, i = try await put(v, "away", in: a), u = v.files.url(i.blobID)
        try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: u.path)
        let sealed = try await v.leave(albums: [a], records: false); XCTAssertFalse(sealed); XCTAssertNotNil(v.index.travel?.pending)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: u.path); let done = await v.finishLeaving(); XCTAssertTrue(done); XCTAssertFalse(own(v, i.blobID, u))
        // Nor is the only key to it let go while a file can't be brought back.
        try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: u.path)
        do { try await v.bringBack(k); XCTFail() } catch {}; XCTAssertNotNil(v.index.travel)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: u.path); try await v.bringBack(k); let d = try await v.data(XCTUnwrap(v.item(i.id))); XCTAssertEqual(d, Data("away".utf8))
    }
    /// The state an earlier version could leave: some files never sealed, and nothing on record to finish with.
    @MainActor func testAHalfFinishedTripFromAnEarlierVersionIsNoticedAndComesBack() async throws {
        let (v, k) = try vault(manager()), a = try v.createAlbum("Trips").id, i = try await put(v, "away", in: a); try await v.leave(albums: [a], records: false)
        let one = SymmetricKey(data: try Travel.open(Data(contentsOf: v.files.url(XCTUnwrap(v.index.travel).pack)), k).fileKey); try v.files.rewrap(i.blobID, from: one)
        let open = await v.leftOpen(); XCTAssertTrue(open); try await v.bringBack(k); let d = try await v.data(XCTUnwrap(v.item(i.id))); XCTAssertEqual(d, Data("away".utf8))
        let old = try JSONDecoder().decode(TravelState.self, from: Data(#"{"pack":"\#(UUID().uuidString)","files":[],"since":0,"albums":1,"items":0,"records":0}"#.utf8)); XCTAssertNil(old.pending); XCTAssertNil(old.farKey)
    }

    // MARK: 8 and 9. Disguise, and locking on time

    @MainActor func testNoImportStatusUnderACover() throws {
        let app = AppModel(manager()); app.prefs.island = true; app.prefs.cover = .none; XCTAssertTrue(app.showsImport(of: 4)); XCTAssertFalse(app.showsImport(of: 3))
        app.prefs.cover = .calculator; XCTAssertFalse(app.showsImport(of: 40)); app.prefs.cover = .none; app.prefs.island = false; XCTAssertFalse(app.showsImport(of: 40))
    }
    @MainActor func testComingBackTooLateFindsTheVaultLocked() async throws {
        let m = manager(), (v, _) = try vault(m); v.close(); let app = AppModel(m); app.prefs.lockDelay = 20; try await app.unlock(pin: pin)
        app.scene(.background); XCTAssertNotNil(app.leftAt); app.scene(.inactive); app.scene(.active); XCTAssertNotNil(app.store, "back in time"); XCTAssertNil(app.leftAt)
        app.scene(.background); app.leftAt = Lockout.uptime - 21; app.scene(.inactive); XCTAssertNil(app.store, "locked before the screen is shown"); app.scene(.active); XCTAssertNil(app.store)
    }

    // MARK: 10. A folder that hasn't arrived yet

    @MainActor func testAnUnreadableBackupIsNotCalledAWrongKey() async throws {
        let m = manager(), (v, k) = try vault(m), f = try folder(); try await put(v, "x"); try await BackupService.choose(f, for: v); try await backUp(v, m)
        let source = f.appending(path: BackupService.folderName(v.index.backupID))
        for name in ["recovery.json", "index.bin"] {
            let u = source.appending(path: name), marker = source.appending(path: ".\(name).icloud")
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: u.path); XCTAssertThrowsError(try restore(f, k)) { XCTAssertEqual($0 as? VaultError, .backupUnavailable, name) }
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: u.path); try FileManager.default.moveItem(at: u, to: marker)
            for pick in [f, source] { XCTAssertThrowsError(try restore(pick, k)) { XCTAssertEqual($0 as? VaultError, .backupUnavailable, name) } }
            try FileManager.default.moveItem(at: marker, to: u)
        }
        XCTAssertThrowsError(try restore(f, RecoveryKey())) { XCTAssertEqual($0 as? VaultError, .wrongRecoveryKey) }; XCTAssertEqual(try restore(f, k).skipped, 0)
    }

    // MARK: 11 and 16. Exports

    @MainActor func testAnExportThatStopsIsStillRecordedOnce() async throws {
        let (v, _) = try vault(manager()), a = try await put(v, "one", "one.bin"), b = try await put(v, "two", "two.bin"), out = try folder("out"); v.files.remove(b.blobID)
        do { _ = try await v.export([a, b], to: out); XCTFail() } catch {}
        func notes() -> [String] { (v.index.activity ?? []).filter { $0.kind == .exported }.map(\.detail) }
        XCTAssertEqual(notes(), ["1 file"]); XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: out.path), ["one.bin"], "nothing half written")
        do { _ = try await v.export([b], to: out); XCTFail() } catch {}; XCTAssertEqual(notes().count, 1, "nothing left, so nothing to record")
        _ = try await v.export([a], to: out, noted: false); XCTAssertEqual(notes().count, 1)
    }
    @MainActor func testLockingDuringAnExportRecordsWhatWentOut() async throws {
        let m = manager(), (v, _) = try vault(m), a = try await put(v, "one"), b = try await put(v, "two"), out = try folder("out")
        await expect(.closed) { _ = try await v.export([a, b], to: out) { n in if n == 1 { v.finishAndClose() } } }
        XCTAssertTrue(v.isClosed); let again = try VaultStore(root: m.root, session: v.session); XCTAssertEqual(again.index.activity?.last?.kind, .exported); XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: out.path).count, 1)
    }
    @MainActor func testVeryLongNamesCanBeExported() async throws {
        let (v, _) = try vault(manager()), out = try folder("out"); var all: [VaultItem] = []
        for n in [String(repeating: "a", count: 400) + ".bin", String(repeating: "a", count: 400) + ".bin", String(repeating: "é", count: 200) + ".bin", String(repeating: "👩‍👩‍👧", count: 90), "a." + String(repeating: "x", count: 300)] { all.append(try await put(v, n, n)) }
        let r = try await v.export(all, to: out); XCTAssertEqual(Set(r.urls.map(\.lastPathComponent)).count, all.count); XCTAssertEqual(r.urls[0].pathExtension, "bin")
        XCTAssertEqual(VaultStore.fit("short", 200), "short"); XCTAssertEqual(VaultStore.fit("ééé", 7), "éé", "cut between letters")
    }

    // MARK: 12. Free up space

    @MainActor func testFreeingSpaceSkipsWhatIsNotBackedUpYet() async throws {
        let m = manager(), (v, _) = try vault(m), f = try folder(), d = big(); let old = try await v.add(.init(url: file(d, "a.png"), name: "a.png", type: .png)); try await BackupService.choose(f, for: v); try await backUp(v, m)
        let new = try await v.add(.init(url: file(d + Data([1]), "b.png"), name: "b.png", type: .png)), r = try await BackupService.slimAll(in: v)
        XCTAssertGreaterThan(r.saved, 0); XCTAssertEqual(r.waiting, 1); XCTAssertNotNil(v.item(old.id)?.originalBlobID); XCTAssertNil(v.item(new.id)?.originalBlobID)
        try FileManager.default.removeItem(at: f); await expect(.backupUnavailable, "a folder that's gone is still said") { _ = try await BackupService.slimAll(in: v) }
    }

    // MARK: 13 to 15

    @MainActor func testAShareWaitsADayFromWhenItArrived() throws {
        let u = root.appending(path: "old.foldlatch"), past = Date.now.addingTimeInterval(-3 * 86_400); try Data([1]).write(to: u); try FileManager.default.setAttributes([.creationDate: past], ofItemAtPath: u.path)
        let app = AppModel(manager()); app.pendingFiles = []; app.open(u); let kept = try XCTUnwrap(app.pendingFiles.first); defer { app.finished(kept) }
        let stale = FileManager.default.temporaryDirectory.appending(path: "incoming-\(UUID().uuidString).foldlatch"); try Data([1]).write(to: stale); try FileManager.default.setAttributes([.creationDate: past], ofItemAtPath: stale.path)
        AppModel.clearTemporaryFiles(stale: true); XCTAssertTrue(FileManager.default.fileExists(atPath: kept.path)); XCTAssertFalse(FileManager.default.fileExists(atPath: stale.path), "one that really is old goes")
    }
    @MainActor func testAnEasyPINIsRefusedWhenRecovering() async throws {
        let m = manager(), (v, k) = try vault(m); v.close(); let app = AppModel(m)
        for p in ["111111", "123456", "121212"] { do { try await app.recover(k, newPIN: p); XCTFail(p) } catch { XCTAssertEqual(error.localizedDescription, WeakPIN.refusal) }; XCTAssertThrowsError(try WeakPIN.check(p)) }
        XCTAssertNoThrow(try m.unlock(pin: pin), "the old PIN still works"); try await app.recover(k, newPIN: "482160"); XCTAssertNotNil(app.store); app.lock(); XCTAssertNoThrow(try m.unlock(pin: "482160"))
    }
    @MainActor func testDuplicatesAreFoundAwayFromTheMainThread() async throws {
        let (v, _) = try vault(manager()), a = try await put(v, "same"), b = try await put(v, "same"); try await put(v, "other"); let all = v.visible
        let found = await Task.detached { VaultStore.duplicates(in: all) }.value; XCTAssertEqual(found.map { Set($0.map(\.id)) }, [[a.id, b.id]]); XCTAssertEqual(v.duplicates(), found)
    }

    // MARK: Where it was taken

    static let spot: [CFString: Any] = [kCGImagePropertyGPSLatitude: 51.5123, kCGImagePropertyGPSLatitudeRef: "N", kCGImagePropertyGPSLongitude: 0.1277, kCGImagePropertyGPSLongitudeRef: "W", kCGImagePropertyGPSDateStamp: "2023:07:14"]
    func picture(_ t: UTType = .jpeg, placed: Bool = true) throws -> Data {
        let f = UIGraphicsImageRendererFormat(); f.scale = 1
        let i = try XCTUnwrap(UIGraphicsImageRenderer(size: .init(width: 320, height: 200), format: f).image { c in for n in 0..<8 { UIColor(hue: CGFloat(n) / 8, saturation: 1, brightness: 1, alpha: 1).setFill(); c.fill(.init(x: n * 40, y: 0, width: 40, height: 200)) } }.cgImage), out = NSMutableData()
        var p: [CFString: Any] = [kCGImagePropertyOrientation: 6, kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "Phone9"]]
        if placed { p[kCGImagePropertyGPSDictionary] = Self.spot; p[kCGImagePropertyIPTCDictionary] = [kCGImagePropertyIPTCCity: "London"] }
        let d = try XCTUnwrap(CGImageDestinationCreateWithData(out, t.identifier as CFString, 1, nil)); CGImageDestinationAddImage(d, i, p as CFDictionary); XCTAssertTrue(CGImageDestinationFinalize(d)); return out as Data
    }
    func props(_ d: Data) -> [CFString: Any] { CGImageSourceCreateWithData(d as CFData, nil).flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] } ?? [:] }
    func pixels(_ d: Data) -> Data? { CGImageSourceCreateWithData(d as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }?.dataProvider?.data as Data? }
    /// A short film that says where it was made twice: once for the whole file, and once in a track that runs along with it.
    func film(placed: Bool = true) async throws -> URL {
        let u = root.appending(path: "\(UUID().uuidString).mov"), w = try AVAssetWriter(outputURL: u, fileType: .mov), v = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 240])
        let a = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: v, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 240]); v.transform = CGAffineTransform(rotationAngle: .pi / 2); w.add(v)
        func item(_ id: AVMetadataIdentifier, _ type: String) -> AVMetadataItem { let i = AVMutableMetadataItem(); i.identifier = id; i.value = "+51.5123-000.1277/" as NSString; i.dataType = type; return i }
        var trail: AVAssetWriterInputMetadataAdaptor?
        if placed {
            w.metadata = [item(.quickTimeMetadataLocationISO6709, kCMMetadataBaseDataType_UTF8 as String)]; var form: CMFormatDescription?
            CMMetadataFormatDescriptionCreateWithMetadataSpecifications(allocator: nil, metadataType: kCMMetadataFormatType_Boxed, metadataSpecifications: [[kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier as String: AVMetadataIdentifier.quickTimeMetadataLocationISO6709.rawValue, kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType as String: kCMMetadataDataType_QuickTimeMetadataLocation_ISO6709 as String]] as CFArray, formatDescriptionOut: &form)
            let m = AVAssetWriterInput(mediaType: .metadata, outputSettings: nil, sourceFormatHint: form); trail = .init(assetWriterInput: m); w.add(m)
        }
        XCTAssertTrue(w.startWriting()); w.startSession(atSourceTime: .zero)
        for n in 0..<20 {
            var b: CVPixelBuffer?; CVPixelBufferCreate(nil, 320, 240, kCVPixelFormatType_32BGRA, nil, &b); let p = try XCTUnwrap(b)
            while !v.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }; a.append(p, withPresentationTime: CMTime(value: Int64(n), timescale: 20))
        }
        if let trail { trail.append(.init(items: [item(.quickTimeMetadataLocationISO6709, kCMMetadataDataType_QuickTimeMetadataLocation_ISO6709 as String)], timeRange: .init(start: .zero, duration: CMTime(value: 1, timescale: 1)))); trail.assetWriterInput.markAsFinished() }
        v.markAsFinished(); await w.finishWriting(); XCTAssertEqual(w.status, .completed); return u
    }
    func testThePlaceComesOutOfAPictureAndNothingElseDoes() throws {
        for t in [UTType.jpeg, .heic, .png] {
            let d = try picture(t); XCTAssertEqual(TakenAt.look(d), .yes, t.identifier); let c = try XCTUnwrap(TakenAt.clean(d), t.identifier)
            XCTAssertEqual(TakenAt.look(c), .no); XCTAssertNil(props(c)[kCGImagePropertyGPSDictionary]); for s in ["London", "2023:07:14", "GPSLatitude"] { XCTAssertNil(c.range(of: Data(s.utf8)), "\(t.identifier) still holds \(s)") }
            XCTAssertEqual(pixels(c), pixels(d), "not recompressed"); XCTAssertEqual(props(c)[kCGImagePropertyOrientation] as? Int, 6); XCTAssertEqual((props(c)[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFModel] as? String, "Phone9", "only the place is taken out")
            XCTAssertEqual(TakenAt.look(try picture(t, placed: false)), .no)
        }
        // The moving half some phones hide after the picture goes too, because it can hold a place of its own.
        let tail = try picture(placed: false) + Data("....ftypmp42".utf8); XCTAssertEqual(TakenAt.look(tail), .yes); XCTAssertNil(try XCTUnwrap(TakenAt.clean(tail)).range(of: Data("ftypmp42".utf8)))
        for t in [UTType.gif, .tiff] { let d = try picture(t); XCTAssertEqual(TakenAt.look(d), .yes); XCTAssertNil(TakenAt.clean(d), "\(t.identifier) can't be cleaned for certain, so it isn't called clean") }
        for d in [Data(), Data("not a picture".utf8), Data([0xFF, 0xD8]), Data([0xFF, 0xD8, 0xFF, 0xE1, 0xFF, 0xFF])] { XCTAssertEqual(TakenAt.look(d), .unknown); XCTAssertNil(TakenAt.clean(d)) }
    }
    @MainActor func testSendingPrivatelyLeavesThePlaceBehindUnlessAsked() async throws {
        let (a, _) = try vault(manager("a")), (b, _) = try vault(manager("b")), to = try b.index.identity.card(name: "B"), d = try picture(), plain = try picture(placed: false)
        let i = try await a.add(.init(url: file(d, "a.jpg"), name: "a.jpg", type: .jpeg)); try await a.add(.init(url: file(plain, "b.jpg"), name: "b.jpg", type: .jpeg)); XCTAssertNotNil(i.place)
        func sent(_ u: URL) throws -> [(VaultItem, Data)] { var out: [(VaultItem, Data)] = []; try SecureShare.read(u, identity: b.index.identity, me: to.id) { _, e, r in out.append((e.item, try r.readAll())) }; return out }
        let off = try sent(try await a.share(a.visible, to: to, expiresAt: nil)); XCTAssertEqual(off.count, 2); XCTAssertTrue(off.allSatisfy { $0.0.place == nil && TakenAt.look($0.1) == .no })
        let mine = try XCTUnwrap(off.first { $0.0.filename == "a.jpg" }); XCTAssertEqual(pixels(mine.1), pixels(d)); XCTAssertNotEqual(mine.0.digest, i.digest, "or a guess at the place could be checked"); XCTAssertEqual(mine.0.digest, Data(SHA256.hash(data: mine.1)))
        XCTAssertEqual(off.first { $0.0.filename == "b.jpg" }?.1, plain, "a photo without a place is sent as it is")
        let on = try sent(try await a.share([i], to: to, expiresAt: nil, place: true)); XCTAssertEqual(on.first?.1, d); XCTAssertEqual(on.first?.0.place, i.place)
        let kept = try await a.data(i); XCTAssertEqual(kept, d, "the vault's own copy never changes"); XCTAssertEqual(a.item(i.id)?.place, i.place)
    }
    @MainActor func testAFilmsPlaceComesOutTooWithoutTouchingThePicture() async throws {
        let (a, _) = try vault(manager("a")), (b, _) = try vault(manager("b")), to = try b.index.identity.card(name: "B"), u = try await film(), d = try Data(contentsOf: u); XCTAssertNotNil(d.range(of: Data("+51.5123".utf8)))
        let i = try await a.add(.init(url: u, name: "a.mov", type: .quickTimeMovie)), yes = await a.looksPlaced(i); XCTAssertEqual(yes, .yes); let p = try await a.share([i], to: to, expiresAt: nil)
        var out = Data(); try SecureShare.read(p, identity: b.index.identity, me: to.id) { _, _, r in out = try r.readAll() }
        XCTAssertNil(out.range(of: Data("+51.5".utf8))); let t = AVURLAsset(url: try file(out, "o.mov")), tracks = try await t.load(.tracks), found = await TakenAt.look(t); XCTAssertEqual(found, .no); XCTAssertEqual(tracks.map(\.mediaType), [.video])
        let codec = try await tracks[0].load(.formatDescriptions).first?.mediaSubType, turn = try await tracks[0].load(.preferredTransform); XCTAssertEqual(codec, .h264); XCTAssertEqual(turn.b, 1, accuracy: 0.001); let kept = try await a.data(i); XCTAssertEqual(kept, d)
        let clear = try await a.add(.init(url: film(placed: false), name: "b.mov", type: .quickTimeMovie)), no = await a.looksPlaced(clear); XCTAssertEqual(no, .no)
    }
    @MainActor func testWhatCannotBeCleanedIsNotSent() async throws {
        let (a, _) = try vault(manager("a")), (b, _) = try vault(manager("b")), to = try b.index.identity.card(name: "B"), g = try await a.add(.init(url: file(picture(.gif), "a.gif"), name: "a.gif", type: .gif)), odd = try await a.add(.init(url: file(Data("odd".utf8), "o.mov"), name: "o.mov", type: .quickTimeMovie))
        func shares() -> Set<String> { Set(((try? FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path)) ?? []).filter { $0.hasPrefix("Private share") }) }
        let before = shares()
        for (i, known) in [(g, true), (odd, false)] { do { _ = try await a.share([i], to: to, expiresAt: nil); XCTFail(i.filename) } catch let e as PlaceKept { XCTAssertEqual(e.known, known); XCTAssertTrue(e.localizedDescription.contains(i.filename)) } }
        XCTAssertEqual(shares(), before, "no file was made"); _ = try await a.share([g], to: to, expiresAt: nil, place: true)
    }
    @MainActor func testSharedVaultsAndLinksNeverCarryThePlace() async throws {
        let (a, _) = try vault(manager("a")), (b, _) = try vault(manager("b")), f = try folder("shared"), mine = try a.index.identity.card(name: "A"), theirs = try b.index.identity.card(name: "B")
        try a.update { $0.contacts = [theirs] }; try b.update { $0.contacts = [mine] }; let id = try await a.createShared("Family", in: f); try await a.setMembers(id, [.init(card: theirs, role: .editor)]); let album = try XCTUnwrap(a.shared(id)?.album), d = try picture()
        try await a.add(.init(url: file(picture(.gif), "a.gif"), name: "a.gif", type: .gif), to: album); let i = try await a.add(.init(url: file(d, "a.jpg"), name: "a.jpg", type: .jpeg), to: album)
        do { try await a.sync(id); XCTFail("it says what was held back") } catch let e as PlaceKept { XCTAssertTrue(e.shared); XCTAssertEqual(e.name, "a.gif") }
        _ = try await b.joinShared(in: f); try await b.sync(id); XCTAssertEqual(b.index.items.map(\.filename), ["a.jpg"], "the rest still goes"); let got = try await b.data(XCTUnwrap(b.index.items.first)); XCTAssertEqual(TakenAt.look(got), .no); XCTAssertEqual(pixels(got), pixels(d))
        do { try await a.sync(id) } catch is PlaceKept {}; try await b.sync(id); XCTAssertEqual(b.index.items.count, 1, "nothing is sent twice")
        try await a.setMembers(id, []); XCTAssertEqual(a.shared(id)?.members.count, 1, "someone can still be removed")
        let v = try await a.add(.init(url: film(), name: "a.mov", type: .quickTimeMovie)), out = try folder("link"), (_, urls) = try await LinkShare.prepare([i, v], in: a, folder: out); XCTAssertEqual(urls.count, 2); let photo = try Data(contentsOf: urls[0]); XCTAssertEqual(TakenAt.look(photo), .no); XCTAssertNil(try Data(contentsOf: urls[1]).range(of: Data("+51.5".utf8)))
        let chat = try await ChatWork.photo(d); XCTAssertEqual(TakenAt.look(chat.data), .no)
    }

    // MARK: Copy the words

    @MainActor func testWordsAreReadFromPicturesAndPages() async throws {
        let f = UIGraphicsImageRendererFormat(); f.scale = 1
        let i = UIGraphicsImageRenderer(size: .init(width: 1200, height: 400), format: f).image { c in UIColor.white.setFill(); c.fill(.init(x: 0, y: 0, width: 1200, height: 400)); ("Harbour lease 2026" as NSString).draw(at: .init(x: 60, y: 140), withAttributes: [.font: UIFont.systemFont(ofSize: 96), .foregroundColor: UIColor.black]) }
        let cg = try XCTUnwrap(i.cgImage), seen = await MediaTools.work { Words.read(cg) }; XCTAssertTrue(seen.contains("Harbour lease"), seen)
        let blank = try XCTUnwrap(UIGraphicsImageRenderer(size: .init(width: 200, height: 200), format: f).image { c in UIColor.white.setFill(); c.fill(.init(x: 0, y: 0, width: 200, height: 200)) }.cgImage), none = await MediaTools.work { Words.read(blank) }; XCTAssertEqual(none, "")
        let doc = PDFDocument(); doc.insert(try XCTUnwrap(PDFPage(image: i)), at: 0); let scan = await Words.read(.init(item: UUID(), doc: doc, number: 0)); XCTAssertTrue(scan.contains("Harbour lease"), scan); let past = await Words.read(.init(item: UUID(), doc: doc, number: 9)); XCTAssertEqual(past, "")
    }
    @MainActor func testCopyingAPartOfTheWordsIsProtectedToo() throws {
        let board = UIPasteboard.withUniqueName(); defer { UIPasteboard.remove(withName: board.name) }
        let v = WordsText.Field(); v.isEditable = false; v.board = board; v.text = "Harbour lease"; v.selectedRange = NSRange(location: 0, length: 7); v.copy(nil); XCTAssertEqual(board.string, "Harbour")
        v.selectedRange = NSRange(location: 0, length: 0); v.copy(nil); XCTAssertEqual(board.string, "Harbour", "nothing selected, nothing copied")
        for s in ["_share:", "_translate:", "_define:", "_lookup:", "cut:", "paste:"] { XCTAssertFalse(v.canPerformAction(Selector((s)), withSender: nil), s) }
    }

    // MARK: Office files in the viewer

    @MainActor func testOfficeFilesAreCheckedAndLeaveNothingBehind() async throws {
        let u = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "lease", withExtension: "docx")), d = try Data(contentsOf: u), type = try XCTUnwrap(UTType("org.openxmlformats.wordprocessingml.document")); XCTAssertNoThrow(try OfficeCheck.check(d)); XCTAssertNoThrow(try OfficeCheck.check(Data("{\\rtf1 hello}".utf8)))
        func refused(_ d: Data) -> OfficeCheck.Problem? { do { try OfficeCheck.check(d); return nil } catch { return error as? OfficeCheck.Problem } }
        XCTAssertEqual(refused(d.prefix(d.count / 2)), .damaged); XCTAssertEqual(refused(Data()), .damaged); XCTAssertEqual(refused(Data("PK nothing".utf8)), .damaged); XCTAssertEqual(refused(Data(count: 4000)), .damaged)
        let old = Data([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]) + Data(count: 2000); XCTAssertNil(refused(old)); XCTAssertEqual(refused(old + "EncryptedPackage".data(using: .utf16LittleEndian)!), .locked)
        let (v, _) = try vault(manager()), i = try await v.add(.init(url: file(d, "lease.docx"), name: "lease.docx", type: type)), seen = PathBox()
        let pdf = try await v.withCopy(of: i) { u, _ in seen.path = u.path; return try await OfficePrinter.pdf(u) }; XCTAssertTrue(PDFDocument(data: pdf)?.string?.contains("Ana Lima") == true); XCTAssertFalse(seen.path.isEmpty); XCTAssertFalse(FileManager.default.fileExists(atPath: seen.path), "the readable copy is gone")
        do { _ = try await v.withCopy(of: i) { u, _ -> Data in seen.path = u.path; throw VaultError.damaged }; XCTFail() } catch {}; XCTAssertFalse(FileManager.default.fileExists(atPath: seen.path), "also after a failure")
    }
    final class PathBox: @unchecked Sendable { var path = "" }

    // MARK: Contrast

    func testSmallTextCanBeReadAndIncreaseContrastMakesItStronger() {
        func rgb(_ c: Color, _ dark: Bool, _ high: Bool) -> [CGFloat] { var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0; UIColor(c).resolvedColor(with: UITraitCollection { $0.userInterfaceStyle = dark ? .dark : .light; $0.accessibilityContrast = high ? .high : .normal }).getRed(&r, green: &g, blue: &b, alpha: &a); return [r, g, b] }
        func light(_ c: [CGFloat]) -> CGFloat { zip([0.2126, 0.7152, 0.0722], c).reduce(0) { $0 + $1.0 * ($1.1 <= 0.03928 ? $1.1 / 12.92 : pow(($1.1 + 0.055) / 1.055, 2.4)) } }
        func ratio(_ a: [CGFloat], _ b: [CGFloat]) -> CGFloat { let x = light(a), y = light(b); return (max(x, y) + 0.05) / (min(x, y) + 0.05) }
        for dark in [false, true] { for high in [false, true] { let least: CGFloat = high ? 7 : 4.5
            for (n, c) in [("ink", Color.ink), ("inkSoft", .inkSoft), ("coral", .coral)] { for back in [Color.paper, .sheet] { XCTAssertGreaterThanOrEqual(ratio(rgb(c, dark, high), rgb(back, dark, high)), least, "\(n), dark \(dark), high \(high)") } }
            XCTAssertGreaterThanOrEqual(ratio([1, 1, 1], rgb(.coralFill, dark, high)), least)
            // Coral words on their own pale coral, as in the count of active links.
            let c = rgb(.coral, dark, high), s = rgb(.sheet, dark, high); XCTAssertGreaterThanOrEqual(ratio(c, zip(c, s).map { $0 * 0.1 + $1 * 0.9 }), least, "on pale coral, dark \(dark), high \(high)")
        } }
        XCTAssertEqual(rgb(.inkSoft, false, false).map { Int(($0 * 255).rounded()) }, [0x5E, 0x60, 0x80], "the look doesn't change with the setting off"); XCTAssertEqual(rgb(.coral, true, false).map { Int(($0 * 255).rounded()) }, [0xFF, 0x8A, 0x70])
    }

    // MARK: The reminder to back up

    @MainActor func testTheBackupReminderComesAndGoes() async throws {
        let (v, _) = try vault(manager()), day = 86_400.0, now = Date.now; XCTAssertFalse(BackupReminder.due(v.index), "an empty vault has nothing to lose")
        let i = try await put(v, "x"); XCTAssertFalse(BackupReminder.due(v.index)); XCTAssertFalse(BackupReminder.due(v.index, now: now + 29 * day)); XCTAssertTrue(BackupReminder.due(v.index, now: now + 31 * day), "never backed up")
        try v.update { $0.lastBackup = now + 20 * day }; XCTAssertFalse(BackupReminder.due(v.index, now: now + 31 * day)); XCTAssertTrue(BackupReminder.due(v.index, now: now + 51 * day))
        try v.update { $0.backupHushed = now + 51 * day }; XCTAssertFalse(BackupReminder.due(v.index, now: now + 80 * day), "put away"); XCTAssertTrue(BackupReminder.due(v.index, now: now + 82 * day), "and back after another 30 days")
        try v.update { $0.lastBackup = now - 40 * day; $0.backupHushed = now + 4000 * day }; XCTAssertTrue(BackupReminder.due(v.index, now: now), "a clock set ahead doesn't silence it"); try v.moveToTrash([i.id]); XCTAssertFalse(BackupReminder.due(v.index, now: now + 60 * day))
    }

    // MARK: PINs that are easy to guess

    func testEasyPINsAreRefusedAndOrdinaryOnesAreNot() {
        for p in ["111111", "123456", "987654", "246802", "121212", "123123", "112233", "118822", "147258", "258046", "159357", "852741", "123321", "777123", "123450", "777000", "111222", "222333", "999111", "140785", "071485", "850714", "290200", "199012", "121990", "14071985", "07141985", "19850714", "19851990", "12341234", ""] { XCTAssertTrue(WeakPIN.isWeak(p), p); XCTAssertThrowsError(try WeakPIN.check(p), p) }
        for p in ["135790", "975310", "482160", "864209", "520741", "246813", "739164", "48216039", "904817265", "320799", "149985"] { XCTAssertFalse(WeakPIN.isWeak(p), p); XCTAssertNoThrow(try WeakPIN.check(p)) }
        // Every six-digit PIN there is. Taking only some of them gives the wrong share, because dates sit in regular places.
        let counts = Counter(); DispatchQueue.concurrentPerform(iterations: 100) { k in var n = 0; for p in (k * 10_000)..<((k + 1) * 10_000) where WeakPIN.isWeak(String(format: "%06d", p)) { n += 1 }; counts.add(n) }
        let share = Double(counts.total) / 1_000_000; XCTAssertLessThan(share, 1.0 / 12); XCTAssertGreaterThan(share, 0.05, "dates are caught")
    }
    final class Counter: @unchecked Sendable { private let lock = NSLock(); private var n = 0; var total: Int { lock.withLock { n } }; func add(_ k: Int) { lock.withLock { n += k } } }
    @MainActor func testAnEasyPINChosenBeforeStillOpensTheVault() async throws {
        let m = manager(), id = try Identity(); _ = try m.create(pin: "112233", inboxPublicKey: id.agreement().publicKey.rawRepresentation); _ = try VaultStore(root: m.root, session: m.unlock(pin: "112233"), identity: id)
        let app = AppModel(m); try await app.unlock(pin: "112233"); XCTAssertNotNil(app.store); app.lock()
    }
}
