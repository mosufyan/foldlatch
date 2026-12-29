import CryptoKit
import UIKit
import XCTest
@testable import Foldlatch

/// An album PIN seals the album's files: they open with the PIN, or with the vault's recovery key, and with nothing else the phone holds.
final class AlbumSealTests: XCTestCase {
    var root: URL!
    let pin = "246810", wrong = "000000", secret = Data("kept behind the album PIN".utf8), plain = Data("in no album".utf8)
    override func setUpWithError() throws {
        root = URL.cachesDirectory.appending(path: "t-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true); Keychain.delete(Lockout.albums)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: root); Keychain.delete(Lockout.albums) }
    func manager(_ name: String = "a") -> KeyManager { KeyManager(root: root.appending(path: name), iterations: 1000) }
    func file(_ data: Data, _ name: String = "f.bin") throws -> URL { let u = root.appending(path: UUID().uuidString + name); try data.write(to: u); return u }
    func png(_ seed: CGFloat = 0, size: Int = 600) -> Data {
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true
        return UIGraphicsImageRenderer(size: .init(width: size, height: size), format: f).pngData { c in
            UIColor.gray.setFill(); c.fill(CGRect(x: 0, y: 0, width: size, height: size))
            for i in 0..<12 { UIColor(hue: (CGFloat(i * 5 % 12) / 12 + seed).truncatingRemainder(dividingBy: 1), saturation: 1, brightness: i % 2 == 0 ? 1 : 0.3, alpha: 1).setFill(); c.fill(CGRect(x: i * size / 12, y: (i * 37) % (size / 2), width: size / 6, height: size)) }
        }
    }
    /// With `travel`, the vault knows the public half of its recovery key, which an album PIN needs.
    @MainActor func vault(_ m: KeyManager, travel: Bool = true) throws -> (VaultStore, RecoveryKey) {
        let id = try Identity(), (s, k) = try m.create(pin: "135790", inboxPublicKey: id.agreement().publicKey.rawRepresentation)
        let v = try VaultStore(root: m.root, session: s, identity: id); if travel { try v.setUpTravel(k, manager: m) }
        return (v, k)
    }
    @MainActor @discardableResult func put(_ v: VaultStore, _ d: Data, _ name: String = "a.bin", in album: UUID? = nil) async throws -> VaultItem { try await v.add(.init(url: file(d), name: name, type: .data), to: album) }

    struct Scene { let m: KeyManager, v: VaultStore, key: RecoveryKey, album: UUID, inside: VaultItem, outside: VaultItem }
    /// One album holding `secret`, and `plain` outside it. With `locked`, the album has its PIN and is closed.
    @MainActor func scene(travel: Bool = true, locked: Bool = true) async throws -> Scene {
        let m = manager(), (v, key) = try vault(m, travel: travel), a = try v.createAlbum("Quiet")
        let inside = try await put(v, secret, "in.bin", in: a.id), outside = try await put(v, plain, "out.bin")
        if locked { try await v.lockAlbum(a.id, pin: pin) }
        return Scene(m: m, v: v, key: key, album: a.id, inside: inside, outside: outside)
    }

    /// The item as the index has it now: sealing changes it, so a copy from before is out of date.
    @MainActor func now(_ v: VaultStore, _ i: VaultItem, file: StaticString = #filePath, line: UInt = #line) throws -> VaultItem { try XCTUnwrap(v.item(i.id), file: file, line: line) }
    /// None of the item's files can be read, by a reader or through the store.
    @MainActor func assertShut(_ v: VaultStore, _ items: VaultItem..., file: StaticString = #filePath, line: UInt = #line) async {
        for i in items {
            let x = v.item(i.id) ?? i
            for f in x.files { XCTAssertThrowsError(try v.files.reader(f).readAll(), "a sealed file was read", file: file, line: line) }
            do { _ = try await v.data(x); XCTFail("data was read while its album is closed", file: file, line: line) } catch {}
        }
    }
    /// Every file of the item opens, and the item's own bytes are exactly `want`.
    @MainActor func assertReads(_ v: VaultStore, _ i: VaultItem, _ want: Data, file: StaticString = #filePath, line: UInt = #line) async throws {
        let x = try now(v, i, file: file, line: line), got = try await v.data(x); XCTAssertEqual(got, want, file: file, line: line)
        for f in x.files { XCTAssertNoThrow(try v.files.reader(f).readAll(), file: file, line: line) }
    }
    @MainActor func expect(_ want: VaultError, _ why: String = "", file: StaticString = #filePath, line: UInt = #line, _ work: () async throws -> Void) async {
        do { try await work(); XCTFail("expected \(want) \(why)", file: file, line: line) } catch { XCTAssertEqual(error as? VaultError, want, why, file: file, line: line) }
    }

    // MARK: 1. Setting a PIN needs the recovery key

    @MainActor func testLockingWithoutARecoveryKeyIsRefusedAndChangesNothing() async throws {
        let s = try await scene(travel: false, locked: false); XCTAssertNil(s.v.index.travelKey)
        await expect(.needsRecoveryKey) { try await s.v.lockAlbum(s.album, pin: self.pin) }
        XCTAssertNil(s.v.album(s.album)?.lock); XCTAssertNil(try now(s.v, s.inside).sealed); XCTAssertEqual(s.v.visible.count, 2)
        try await assertReads(s.v, s.inside, secret); try await assertReads(s.v, s.outside, plain)
    }
    @MainActor func testLockingWorksOnceTheRecoveryKeyIsKnown() async throws {
        let s = try await scene(travel: false, locked: false); try s.v.setUpTravel(s.key, manager: s.m)
        try await s.v.lockAlbum(s.album, pin: pin); XCTAssertNotNil(s.v.album(s.album)?.lock); await assertShut(s.v, s.inside)
    }

    // MARK: 2. A locked album's files are sealed

    @MainActor func testLockingSealsEveryFileInTheAlbum() async throws {
        let s = try await scene(locked: false), v = s.v
        let photo = try await v.add(.init(url: file(png(), "p.png"), name: "p.png", type: .png), to: s.album); XCTAssertNotNil(photo.thumbID, "the test needs a thumbnail to seal")
        try await v.lockAlbum(s.album, pin: pin)
        XCTAssertFalse(v.openedAlbums.contains(s.album)); XCTAssertEqual(v.visible.map(\.id), [s.outside.id])
        XCTAssertEqual(try now(v, photo).files.count, 2); await assertShut(v, s.inside, photo)
    }
    @MainActor func testLockingMarksItemsWithTheAlbumThatSealsThem() async throws {
        let s = try await scene()
        XCTAssertEqual(try now(s.v, s.inside).sealed, s.album); XCTAssertNil(try now(s.v, s.inside).box, "sealed with the album open to its own key, not through a one-off box")
        XCTAssertNil(try now(s.v, s.outside).sealed); XCTAssertNil(try now(s.v, s.outside).box)
    }
    @MainActor func testItemsOutsideALockedAlbumStillRead() async throws {
        let s = try await scene(); try await assertReads(s.v, s.outside, plain)
    }
    @MainActor func testASealedLockHoldsItsKeysAndARescue() async throws {
        let s = try await scene(), lock = try XCTUnwrap(s.v.album(s.album)?.lock)
        XCTAssertNotNil(lock.keys); XCTAssertNotNil(lock.publicKey); XCTAssertNotNil(lock.rescue); XCTAssertFalse(lock.salt.isEmpty); XCTAssertGreaterThan(lock.iterations, 0)
        XCTAssertFalse(s.v.albumNeedsUpgrade(try XCTUnwrap(s.v.album(s.album))))
    }
    /// A stored value the PIN could be compared with would let a guess be tested without opening anything.
    @MainActor func testASealedLockKeepsNothingToCheckAPINAgainst() async throws {
        let s = try await scene(), lock = try XCTUnwrap(s.v.album(s.album)?.lock); XCTAssertTrue(lock.check.isEmpty)
        let derived = try KeyDerivation.pbkdf2(pin, salt: lock.salt, iterations: lock.iterations)
        for held in [lock.keys, lock.publicKey, lock.rescue].compactMap({ $0 }) { XCTAssertNil(held.range(of: derived), "what the PIN derives must not be stored") }
    }
    @MainActor func testLockingForgetsThumbnailsAlreadyShown() async throws {
        let s = try await scene(locked: false), v = s.v, photo = try await v.add(.init(url: file(png(), "p.png"), name: "p.png", type: .png), to: s.album)
        let shown = await v.thumbnail(photo); XCTAssertNotNil(shown)
        try await v.lockAlbum(s.album, pin: pin); let after = await v.thumbnail(try now(v, photo)); XCTAssertNil(after, "a closed album's thumbnail must not stay in memory")
    }

    // MARK: 3. Opening and closing

    @MainActor func testTheRightPINOpensWithTheOriginalBytes() async throws {
        let s = try await scene(), v = s.v, photo = png(0.4), i = try await v.add(.init(url: file(photo, "p.png"), name: "p.png", type: .png), to: s.album)
        try await v.openAlbum(s.album, pin: pin)
        XCTAssertTrue(v.openedAlbums.contains(s.album)); XCTAssertEqual(Set(v.visible.map(\.id)), [s.inside.id, s.outside.id, i.id])
        try await assertReads(v, s.inside, secret); try await assertReads(v, i, photo); try await assertReads(v, s.outside, plain)
        XCTAssertEqual(try v.files.reader(try now(v, s.inside).blobID).digest(), s.inside.digest)
    }
    @MainActor func testAWrongPINOpensNothing() async throws {
        let s = try await scene()
        await expect(.wrongPIN) { try await s.v.openAlbum(s.album, pin: self.wrong) }
        XCTAssertFalse(s.v.openedAlbums.contains(s.album)); XCTAssertEqual(s.v.visible.map(\.id), [s.outside.id]); await assertShut(s.v, s.inside)
        await expect(.wrongPIN, "the vault's own PIN is not the album's") { try await s.v.openAlbum(s.album, pin: "135790") }; await assertShut(s.v, s.inside)
    }
    @MainActor func testClosingAnAlbumShutsItsFilesAgain() async throws {
        let s = try await scene(); try await s.v.openAlbum(s.album, pin: pin); try await assertReads(s.v, s.inside, secret)
        s.v.closeAlbum(s.album)
        XCTAssertFalse(s.v.openedAlbums.contains(s.album)); await assertShut(s.v, s.inside); try await assertReads(s.v, s.outside, plain)
        try await s.v.openAlbum(s.album, pin: pin); try await assertReads(s.v, s.inside, secret)
    }
    @MainActor func testClosingAllAlbumsShutsEveryOne() async throws {
        let s = try await scene(), v = s.v, b = try v.createAlbum("Second"), other = try await put(v, Data("second".utf8), in: b.id); try await v.lockAlbum(b.id, pin: "135791")
        try await v.openAlbum(s.album, pin: pin); try await v.openAlbum(b.id, pin: "135791"); XCTAssertEqual(v.openedAlbums, [s.album, b.id])
        v.closeAllAlbums(); XCTAssertTrue(v.openedAlbums.isEmpty); await assertShut(v, s.inside, other)
    }
    @MainActor func testOneAlbumsPINDoesNotOpenAnother() async throws {
        let s = try await scene(), v = s.v, b = try v.createAlbum("Second"), other = try await put(v, Data("second".utf8), in: b.id); try await v.lockAlbum(b.id, pin: "135791")
        await expect(.wrongPIN) { try await v.openAlbum(b.id, pin: self.pin) }
        try await v.openAlbum(s.album, pin: pin); await assertShut(v, other); try await assertReads(v, s.inside, secret)
    }
    @MainActor func testClosingTheVaultDropsAlbumKeys() async throws {
        let s = try await scene(); try await s.v.openAlbum(s.album, pin: pin)
        s.v.close(); XCTAssertTrue(s.v.openedAlbums.isEmpty); await assertShut(s.v, s.inside)
    }
    /// The owner comes back while the last save is still running: the vault carries on, but its albums ask for their PINs again.
    @MainActor func testLockingTheScreenDropsAlbumKeysEvenIfTheVaultCarriesOn() async throws {
        let s = try await scene(), v = s.v; try await v.openAlbum(s.album, pin: pin)
        v.beginWork(); v.finishAndClose(); XCTAssertFalse(v.isClosed); XCTAssertTrue(v.openedAlbums.isEmpty); await assertShut(v, s.inside)
        v.reopen(); XCTAssertTrue(v.openedAlbums.isEmpty); await assertShut(v, s.inside)
        try await v.openAlbum(s.album, pin: pin); try await assertReads(v, s.inside, secret); v.endWork(); XCTAssertFalse(v.isClosed)
    }

    // MARK: 4. Putting something into a closed album

    @MainActor func testAddingToAClosedAlbumSealsAtOnceWithoutThePIN() async throws {
        let s = try await scene(), v = s.v, late = Data("added while closed".utf8), i = try await put(v, late, "late.bin", in: s.album)
        XCTAssertEqual(try now(v, i).sealed, s.album); XCTAssertNotNil(try now(v, i).box); XCTAssertFalse(v.visible.contains { $0.id == i.id }); await assertShut(v, i)
    }
    @MainActor func testAnItemAddedToAClosedAlbumReadsOnceThePINIsEntered() async throws {
        let s = try await scene(), v = s.v, late = Data("added while closed".utf8), i = try await put(v, late, "late.bin", in: s.album)
        try await v.openAlbum(s.album, pin: pin)
        try await assertReads(v, i, late); try await assertReads(v, s.inside, secret); XCTAssertNil(try now(v, i).box); XCTAssertEqual(try now(v, i).sealed, s.album)
        v.closeAlbum(s.album); await assertShut(v, i, s.inside)
        try await v.openAlbum(s.album, pin: pin); try await assertReads(v, i, late)
    }
    @MainActor func testAPictureAddedToAClosedAlbumSealsItsThumbnailToo() async throws {
        let s = try await scene(), v = s.v, photo = png(0.2), i = try await v.add(.init(url: file(photo, "p.png"), name: "p.png", type: .png), to: s.album)
        XCTAssertNotNil(try now(v, i).thumbID); XCTAssertNotNil(try now(v, i).box); await assertShut(v, i)
        try await v.openAlbum(s.album, pin: pin); try await assertReads(v, i, photo); XCTAssertNil(try now(v, i).box)
    }
    @MainActor func testMovingIntoAClosedAlbumSealsAtOnce() async throws {
        let s = try await scene(), v = s.v; try v.move([s.outside.id], to: s.album)
        XCTAssertEqual(try now(v, s.outside).albumID, s.album); XCTAssertEqual(try now(v, s.outside).sealed, s.album); XCTAssertNotNil(try now(v, s.outside).box); await assertShut(v, s.outside)
        try await v.openAlbum(s.album, pin: pin); try await assertReads(v, s.outside, plain); XCTAssertNil(try now(v, s.outside).box)
    }
    @MainActor func testMovingIntoAnOpenAlbumSealsWithoutABox() async throws {
        let s = try await scene(), v = s.v; try await v.openAlbum(s.album, pin: pin); try v.move([s.outside.id], to: s.album)
        XCTAssertEqual(try now(v, s.outside).sealed, s.album); XCTAssertNil(try now(v, s.outside).box); try await assertReads(v, s.outside, plain)
        v.closeAlbum(s.album); await assertShut(v, s.outside)
    }

    // MARK: 5. Taking something out

    @MainActor func testMovingOutOfAnOpenAlbumPutsTheFileBackUnderTheVault() async throws {
        let s = try await scene(), v = s.v; try await v.openAlbum(s.album, pin: pin); try v.move([s.inside.id], to: nil)
        XCTAssertNil(try now(v, s.inside).albumID); XCTAssertNil(try now(v, s.inside).sealed); XCTAssertNil(try now(v, s.inside).box)
        v.closeAlbum(s.album); try await assertReads(v, s.inside, secret); XCTAssertTrue(v.visible.contains { $0.id == s.inside.id })
    }
    @MainActor func testMovingBetweenTwoPINAlbumsFollowsTheDestination() async throws {
        let s = try await scene(), v = s.v, b = try v.createAlbum("Second"); try await v.lockAlbum(b.id, pin: "135791")
        try await v.openAlbum(s.album, pin: pin); try await v.openAlbum(b.id, pin: "135791"); try v.move([s.inside.id], to: b.id)
        XCTAssertEqual(try now(v, s.inside).sealed, b.id); try await assertReads(v, s.inside, secret)
        v.closeAlbum(b.id); XCTAssertTrue(v.openedAlbums.contains(s.album)); await assertShut(v, s.inside) // the album it left no longer opens it
        v.closeAlbum(s.album); try await v.openAlbum(b.id, pin: "135791"); try await assertReads(v, s.inside, secret)
    }

    // MARK: 6. Removing the PIN

    @MainActor func testRemovingThePINFromAnOpenAlbumUnsealsEverything() async throws {
        let s = try await scene(), v = s.v, late = Data("added while closed".utf8), i = try await put(v, late, "late.bin", in: s.album)
        try await v.openAlbum(s.album, pin: pin); try await v.unlockAlbum(s.album)
        XCTAssertNil(v.album(s.album)?.lock); XCTAssertNotNil(v.album(s.album)); XCTAssertEqual(v.visible.count, 3)
        for x in [s.inside, i] { XCTAssertNil(try now(v, x).sealed); XCTAssertNil(try now(v, x).box); XCTAssertEqual(try now(v, x).albumID, s.album) }
        v.closeAllAlbums(); try await assertReads(v, s.inside, secret); try await assertReads(v, i, late)
        let again = try VaultStore(root: s.m.root, session: v.session); XCTAssertNil(again.album(s.album)?.lock); try await assertReads(again, s.inside, secret)
    }
    @MainActor func testRemovingThePINFromAClosedAlbumIsRefused() async throws {
        let s = try await scene(), before = s.v.album(s.album)?.lock
        do { try await s.v.unlockAlbum(s.album); XCTFail("a closed album must keep its PIN") } catch {}
        XCTAssertNotNil(before); XCTAssertEqual(s.v.album(s.album)?.lock, before); XCTAssertEqual(try now(s.v, s.inside).sealed, s.album); await assertShut(s.v, s.inside)
        try await s.v.openAlbum(s.album, pin: pin); try await assertReads(s.v, s.inside, secret)
    }

    // MARK: 7. A forgotten PIN

    @MainActor func testTheRecoveryKeyRescuesAnAlbumWhosePINWasNeverEntered() async throws {
        let s = try await scene(), v = s.v; try await v.rescueAlbum(s.album, with: s.key)
        XCTAssertNotNil(v.album(s.album)); XCTAssertNil(v.album(s.album)?.lock); XCTAssertNil(try now(v, s.inside).sealed); XCTAssertEqual(try now(v, s.inside).albumID, s.album)
        try await assertReads(v, s.inside, secret); XCTAssertTrue(v.visible.contains { $0.id == s.inside.id })
        let again = try VaultStore(root: s.m.root, session: v.session); XCTAssertNil(again.album(s.album)?.lock); try await assertReads(again, s.inside, secret)
    }
    @MainActor func testRescueAlsoBringsBackWhatWasAddedWhileClosed() async throws {
        let s = try await scene(), v = s.v, late = Data("added while closed".utf8), i = try await put(v, late, "late.bin", in: s.album)
        try await v.rescueAlbum(s.album, with: s.key)
        XCTAssertNil(try now(v, i).sealed); XCTAssertNil(try now(v, i).box); try await assertReads(v, i, late); try await assertReads(v, s.inside, secret)
    }
    @MainActor func testTheRecoveryKeyTypedBackRescues() async throws {
        let s = try await scene(); try await s.v.rescueAlbum(s.album, with: RecoveryKey(text: s.key.text.lowercased()))
        XCTAssertNil(s.v.album(s.album)?.lock); try await assertReads(s.v, s.inside, secret)
    }
    @MainActor func testAWrongRecoveryKeyRescuesNothing() async throws {
        let s = try await scene(), v = s.v, before = v.album(s.album)?.lock
        await expect(.wrongRecoveryKey) { try await v.rescueAlbum(s.album, with: RecoveryKey()) }
        XCTAssertNotNil(before); XCTAssertEqual(v.album(s.album)?.lock, before); XCTAssertEqual(try now(v, s.inside).sealed, s.album); XCTAssertFalse(v.openedAlbums.contains(s.album)); await assertShut(v, s.inside)
        try await v.openAlbum(s.album, pin: pin); try await assertReads(v, s.inside, secret)
    }

    // MARK: 8. Trash

    @MainActor func testTrashedFromAPINAlbumStaysSealedWhileItIsClosed() async throws {
        let s = try await scene(), v = s.v; try await v.openAlbum(s.album, pin: pin); try v.moveToTrash([s.inside.id]); XCTAssertEqual(v.trash.map(\.id), [s.inside.id])
        v.closeAlbum(s.album)
        XCTAssertEqual(try now(v, s.inside).sealed, s.album); XCTAssertTrue(v.trash.isEmpty, "not listed in the trash either"); await assertShut(v, s.inside)
        try await v.openAlbum(s.album, pin: pin); try await assertReads(v, s.inside, secret)
    }
    @MainActor func testRestoringFromTrashKeepsTheItemSealed() async throws {
        let s = try await scene(), v = s.v; try await v.openAlbum(s.album, pin: pin); try v.moveToTrash([s.inside.id]); v.closeAlbum(s.album)
        try v.restore([s.inside.id])
        XCTAssertNil(try now(v, s.inside).trashedAt); XCTAssertEqual(try now(v, s.inside).sealed, s.album); XCTAssertEqual(try now(v, s.inside).albumID, s.album); await assertShut(v, s.inside)
        try await v.openAlbum(s.album, pin: pin); try await assertReads(v, s.inside, secret)
    }
    @MainActor func testDeletingForeverRemovesASealedItemsFiles() async throws {
        let s = try await scene(), v = s.v, photo = try await v.add(.init(url: file(png(), "p.png"), name: "p.png", type: .png), to: s.album), owned = try now(v, photo).files + (try now(v, s.inside).files)
        XCTAssertEqual(owned.count, 3); for f in owned { XCTAssertTrue(FileManager.default.fileExists(atPath: v.files.url(f).path)) }
        try v.moveToTrash([s.inside.id, photo.id]); try v.deleteForever([s.inside.id, photo.id])
        XCTAssertNil(v.item(s.inside.id)); XCTAssertNil(v.item(photo.id)); for f in owned { XCTAssertFalse(FileManager.default.fileExists(atPath: v.files.url(f).path)) }
        try await assertReads(v, s.outside, plain)
    }
    @MainActor func testThirtyDaysInTheTrashRemovesASealedItemsFiles() async throws {
        let s = try await scene(), v = s.v; try v.moveToTrash([s.inside.id]); v.purge(now: .now.addingTimeInterval(31 * 86_400))
        XCTAssertNil(v.item(s.inside.id)); XCTAssertFalse(FileManager.default.fileExists(atPath: v.files.url(s.inside.blobID).path))
    }
    @MainActor func testDeletingAClosedPINAlbumIsRefused() async throws {
        let s = try await scene(), v = s.v
        XCTAssertThrowsError(try v.deleteAlbum(s.album)); XCTAssertNotNil(v.album(s.album)?.lock); XCTAssertEqual(try now(v, s.inside).albumID, s.album); XCTAssertNil(try now(v, s.inside).trashedAt); await assertShut(v, s.inside)
    }
    /// Its items wait in the trash for 30 days, so they must still open once their album and its key are gone.
    @MainActor func testDeletingAnOpenPINAlbumLeavesItsItemsReadable() async throws {
        let s = try await scene(), v = s.v; try await v.openAlbum(s.album, pin: pin); try v.deleteAlbum(s.album)
        XCTAssertNil(v.album(s.album)); XCTAssertNotNil(try now(v, s.inside).trashedAt); XCTAssertNil(try now(v, s.inside).sealed)
        v.closeAllAlbums(); try await assertReads(v, s.inside, secret)
    }

    // MARK: 9. Albums locked the old way

    /// A lock as it was before: a value to check the PIN against, and files left under the vault's key.
    @MainActor func oldLock(_ v: VaultStore, _ album: UUID) throws {
        let salt = Data.random(16), check = try KeyDerivation.pbkdf2(pin, salt: salt, iterations: 1000)
        try v.editAlbum(album) { $0.lock = AlbumLock(salt: salt, check: check, iterations: 1000) }
    }
    @MainActor func testAnOldLockStillHidesButIsNotYetSealed() async throws {
        let s = try await scene(locked: false), v = s.v; try oldLock(v, s.album)
        XCTAssertTrue(v.albumNeedsUpgrade(try XCTUnwrap(v.album(s.album)))); XCTAssertNil(v.album(s.album)?.lock?.keys); XCTAssertNil(try now(v, s.inside).sealed)
        XCTAssertEqual(v.visible.map(\.id), [s.outside.id]); try await assertReads(v, s.inside, secret)
    }
    @MainActor func testAnOldLockRefusesAWrongPINAndStaysOld() async throws {
        let s = try await scene(locked: false), v = s.v; try oldLock(v, s.album)
        await expect(.wrongPIN) { try await v.openAlbum(s.album, pin: self.wrong) }
        XCTAssertFalse(v.openedAlbums.contains(s.album)); XCTAssertTrue(v.albumNeedsUpgrade(try XCTUnwrap(v.album(s.album)))); XCTAssertNil(try now(v, s.inside).sealed)
    }
    @MainActor func testOpeningAnOldLockWithItsPINSealsTheAlbum() async throws {
        let s = try await scene(locked: false), v = s.v; try oldLock(v, s.album)
        try await v.openAlbum(s.album, pin: pin)
        let a = try XCTUnwrap(v.album(s.album)), lock = try XCTUnwrap(a.lock)
        XCTAssertFalse(v.albumNeedsUpgrade(a)); XCTAssertNotNil(lock.keys); XCTAssertNotNil(lock.publicKey); XCTAssertNotNil(lock.rescue); XCTAssertTrue(lock.check.isEmpty, "the old check value goes")
        XCTAssertTrue(v.openedAlbums.contains(s.album)); XCTAssertEqual(try now(v, s.inside).sealed, s.album); try await assertReads(v, s.inside, secret)
        v.closeAlbum(s.album); await assertShut(v, s.inside)
        await expect(.wrongPIN) { try await v.openAlbum(s.album, pin: self.wrong) }
        try await v.openAlbum(s.album, pin: pin); try await assertReads(v, s.inside, secret)
    }
    @MainActor func testAnUpgradedAlbumCanBeRescued() async throws {
        let s = try await scene(locked: false), v = s.v; try oldLock(v, s.album); try await v.openAlbum(s.album, pin: pin); v.closeAlbum(s.album)
        try await v.rescueAlbum(s.album, with: s.key); XCTAssertNil(v.album(s.album)?.lock); try await assertReads(v, s.inside, secret)
    }
    @MainActor func testAnOldLockStaysOldUntilTheRecoveryKeyIsKnown() async throws {
        let s = try await scene(travel: false, locked: false), v = s.v; try oldLock(v, s.album)
        try await v.openAlbum(s.album, pin: pin)
        XCTAssertTrue(v.openedAlbums.contains(s.album)); XCTAssertTrue(v.albumNeedsUpgrade(try XCTUnwrap(v.album(s.album)))); XCTAssertNil(v.album(s.album)?.lock?.keys); XCTAssertNil(try now(v, s.inside).sealed)
        v.closeAlbum(s.album); XCTAssertEqual(v.visible.map(\.id), [s.outside.id]); try await assertReads(v, s.inside, secret)
        // Once the key is known, the next time the PIN is entered seals it.
        try v.setUpTravel(s.key, manager: s.m); try await v.openAlbum(s.album, pin: pin); XCTAssertFalse(v.albumNeedsUpgrade(try XCTUnwrap(v.album(s.album))))
        v.closeAlbum(s.album); await assertShut(v, s.inside)
    }
    @MainActor func testAnAlbumWithoutAPINNeedsNoUpgrade() async throws {
        let s = try await scene(locked: false); XCTAssertFalse(s.v.albumNeedsUpgrade(try XCTUnwrap(s.v.album(s.album))))
    }

    // MARK: 10. After a restart

    @MainActor func testASealedAlbumIsClosedAndSealedAfterReopeningTheVault() async throws {
        let s = try await scene(); try await s.v.openAlbum(s.album, pin: pin) // open in the first copy only
        let again = try VaultStore(root: s.m.root, session: s.m.unlock(pin: "135790"))
        XCTAssertTrue(again.openedAlbums.isEmpty); XCTAssertEqual(again.album(s.album)?.lock, s.v.album(s.album)?.lock); XCTAssertEqual(try now(again, s.inside).sealed, s.album)
        XCTAssertEqual(again.visible.map(\.id), [s.outside.id]); await assertShut(again, s.inside); try await assertReads(again, s.outside, plain)
    }
    @MainActor func testASealedAlbumOpensWithItsPINAfterReopeningTheVault() async throws {
        let s = try await scene(), again = try VaultStore(root: s.m.root, session: s.m.unlock(pin: "135790"))
        await expect(.wrongPIN) { try await again.openAlbum(s.album, pin: self.wrong) }; await assertShut(again, s.inside)
        try await again.openAlbum(s.album, pin: pin); try await assertReads(again, s.inside, secret)
    }
    @MainActor func testWhatWasAddedWhileClosedSurvivesARestartBeforeThePIN() async throws {
        let s = try await scene(), late = Data("added while closed".utf8), i = try await put(s.v, late, "late.bin", in: s.album)
        let again = try VaultStore(root: s.m.root, session: s.v.session); XCTAssertNotNil(try now(again, i).box); await assertShut(again, i)
        for f in try now(again, i).files { XCTAssertTrue(FileManager.default.fileExists(atPath: again.files.url(f).path), "a restart's sweep must keep it") }
        try await again.openAlbum(s.album, pin: pin); try await assertReads(again, i, late); XCTAssertNil(try now(again, i).box)
    }
    /// Neither copy of the index, nor any file, shows what the album holds.
    @MainActor func testNothingOnDiskShowsASealedFilesBytes() async throws {
        let s = try await scene(), raw = try FileManager.default.subpathsOfDirectory(atPath: s.m.root.path).compactMap { try? Data(contentsOf: s.m.root.appending(path: $0)) }
        XCTAssertFalse(raw.contains { $0.range(of: secret) != nil }); XCTAssertFalse(raw.contains { $0.range(of: Data(pin.utf8)) != nil })
    }

    // MARK: 11. A change cut short
    // The album's key can't be had from outside the store, so `files.rewrap` can't be called by hand with it.
    // The two half-done states are made instead by editing the index after the files have, or haven't, been wrapped.

    /// The file is already under the album's key, but the index was never told.
    @MainActor func testOpeningHealsAFileSealedBeforeTheIndexSaidSo() async throws {
        let s = try await scene(), v = s.v
        try v.update { x in for n in x.items.indices where x.items[n].id == s.inside.id { x.items[n].sealed = nil } }
        try await v.openAlbum(s.album, pin: pin); try await assertReads(v, s.inside, secret); XCTAssertEqual(try now(v, s.inside).sealed, s.album)
        v.closeAlbum(s.album); await assertShut(v, s.inside)
        let again = try VaultStore(root: s.m.root, session: v.session); try await again.openAlbum(s.album, pin: pin); try await assertReads(again, s.inside, secret)
    }
    /// The index says the file is sealed, but it is still under the vault's key.
    @MainActor func testOpeningHealsAFileTheIndexCallsSealedBeforeItWas() async throws {
        let s = try await scene(), v = s.v
        try v.update { x in for n in x.items.indices where x.items[n].id == s.outside.id { x.items[n].albumID = s.album; x.items[n].sealed = s.album } }
        try await v.openAlbum(s.album, pin: pin); try await assertReads(v, s.outside, plain); try await assertReads(v, s.inside, secret); XCTAssertEqual(try now(v, s.outside).sealed, s.album)
        v.closeAlbum(s.album); await assertShut(v, s.outside, s.inside) // really sealed now, not merely put up with
        try await v.openAlbum(s.album, pin: pin); try await assertReads(v, s.outside, plain)
    }
    /// Removing the PIN was cut short: the file is back under the vault's key, the index still calls it sealed. The files are swapped under an older index to get there.
    @MainActor func testOpeningHealsAFileUnsealedBeforeTheIndexSaidSo() async throws {
        let s = try await scene(), v = s.v, dir = v.files.directory, kept = try Data(contentsOf: dir.appending(path: "index.bin"))
        try await v.openAlbum(s.album, pin: pin); try await v.unlockAlbum(s.album); v.close()
        try kept.write(to: dir.appending(path: "index.bin")); try kept.write(to: dir.appending(path: "index.previous"))
        let again = try VaultStore(root: s.m.root, session: s.m.unlock(pin: "135790")); XCTAssertNotNil(again.album(s.album)?.lock); XCTAssertEqual(try now(again, s.inside).sealed, s.album)
        try await again.openAlbum(s.album, pin: pin); try await assertReads(again, s.inside, secret)
        again.closeAlbum(s.album); await assertShut(again, s.inside)
    }

    // MARK: 12. A new recovery key

    @MainActor func renew(_ s: Scene) throws -> RecoveryKey {
        let next = RecoveryKey(), old = s.v.index.travelKey; try s.m.setRecoveryKey(next, for: s.v.session); try s.v.adoptRecovery(next)
        XCTAssertNotNil(s.v.index.travelKey); XCTAssertNotEqual(s.v.index.travelKey, old); XCTAssertEqual(s.v.index.travelKey, try Travel.key(next).publicKey.rawRepresentation)
        return next
    }
    @MainActor func testAnOpenAlbumIsRescuedByTheNewKeyAtOnce() async throws {
        let s = try await scene(), v = s.v; try await v.openAlbum(s.album, pin: pin); let next = try renew(s); v.closeAlbum(s.album)
        try await v.rescueAlbum(s.album, with: next); XCTAssertNil(v.album(s.album)?.lock); try await assertReads(v, s.inside, secret)
    }
    @MainActor func testAnOpenAlbumIsNoLongerRescuedByTheOldKey() async throws {
        let s = try await scene(), v = s.v; try await v.openAlbum(s.album, pin: pin); _ = try renew(s); v.closeAlbum(s.album)
        await expect(.wrongRecoveryKey) { try await v.rescueAlbum(s.album, with: s.key) }
        XCTAssertNotNil(v.album(s.album)?.lock); await assertShut(v, s.inside)
    }
    @MainActor func testAClosedAlbumKeepsItsOldRescueUntilItsPINIsEntered() async throws {
        let s = try await scene(), v = s.v, next = try renew(s)
        await expect(.wrongRecoveryKey, "nothing could re-point it without the album's key") { try await v.rescueAlbum(s.album, with: next) }
        XCTAssertNotNil(v.album(s.album)?.lock); await assertShut(v, s.inside)
        try await v.rescueAlbum(s.album, with: s.key); XCTAssertNil(v.album(s.album)?.lock); try await assertReads(v, s.inside, secret)
    }
    @MainActor func testEnteringThePINMovesAClosedAlbumToTheNewKey() async throws {
        let s = try await scene(), v = s.v, next = try renew(s); try await v.openAlbum(s.album, pin: pin); v.closeAlbum(s.album)
        await expect(.wrongRecoveryKey) { try await v.rescueAlbum(s.album, with: s.key) }; XCTAssertNotNil(v.album(s.album)?.lock); await assertShut(v, s.inside)
        try await v.rescueAlbum(s.album, with: next); XCTAssertNil(v.album(s.album)?.lock); try await assertReads(v, s.inside, secret)
    }
    @MainActor func testAnAlbumLockedAfterANewKeyIsRescuedOnlyByIt() async throws {
        let s = try await scene(locked: false), v = s.v, next = try renew(s); try await v.lockAlbum(s.album, pin: pin)
        await expect(.wrongRecoveryKey) { try await v.rescueAlbum(s.album, with: s.key) }; await assertShut(v, s.inside)
        try await v.rescueAlbum(s.album, with: next); try await assertReads(v, s.inside, secret)
    }

    // MARK: 13. Travel mode

    @MainActor func travel(open: Bool) async throws {
        let s = try await scene(), v = s.v; if open { try await v.openAlbum(s.album, pin: pin) }
        try await v.leave(albums: [s.album], records: false)
        XCTAssertNil(v.item(s.inside.id)); XCTAssertNil(v.album(s.album)); XCTAssertFalse(v.openedAlbums.contains(s.album)); for f in s.inside.files { XCTAssertThrowsError(try v.files.reader(f).readAll()) }
        do { try await v.bringBack(RecoveryKey()); XCTFail("a wrong key must not bring it back") } catch { XCTAssertEqual(error as? VaultError, .wrongRecoveryKey) }
        try await v.bringBack(s.key)
        XCTAssertNil(v.index.travel); XCTAssertNotNil(v.album(s.album)?.lock?.keys); XCTAssertEqual(try now(v, s.inside).sealed, s.album)
        XCTAssertFalse(v.openedAlbums.contains(s.album), "coming back never opens an album"); XCTAssertEqual(v.visible.map(\.id), [s.outside.id]); await assertShut(v, s.inside)
        await expect(.wrongPIN) { try await v.openAlbum(s.album, pin: self.wrong) }
        try await v.openAlbum(s.album, pin: pin); try await assertReads(v, s.inside, secret); try await assertReads(v, s.outside, plain)
    }
    @MainActor func testAClosedPINAlbumComesBackFromTravelStillNeedingItsPIN() async throws { try await travel(open: false) }
    @MainActor func testAnOpenPINAlbumComesBackFromTravelStillNeedingItsPIN() async throws { try await travel(open: true) }
    @MainActor func testAPINAlbumLeftBehindComesBackAfterARestart() async throws {
        let s = try await scene(); try await s.v.leave(albums: [s.album], records: false)
        let again = try VaultStore(root: s.m.root, session: s.m.unlock(pin: "135790")); try await again.bringBack(s.key)
        XCTAssertNotNil(again.album(s.album)?.lock); await assertShut(again, s.inside)
        try await again.openAlbum(s.album, pin: pin); try await assertReads(again, s.inside, secret)
    }

    // MARK: 14. Guessing

    @MainActor func testWrongPINsRunIntoTheWaitAndOpenNothing() async throws {
        let s = try await scene(), v = s.v
        for _ in 0..<5 { await expect(.wrongPIN) { try await v.openAlbum(s.album, pin: self.wrong) } }
        await expect(.lockedOut, "even the right PIN waits") { try await v.openAlbum(s.album, pin: self.pin) }
        XCTAssertEqual(Lockout.load(Lockout.albums)?.failures, 5); XCTAssertFalse(v.openedAlbums.contains(s.album)); await assertShut(v, s.inside)
    }
    @MainActor func testTheRightPINClearsTheCountOfWrongOnes() async throws {
        let s = try await scene(), v = s.v
        for _ in 0..<3 { await expect(.wrongPIN) { try await v.openAlbum(s.album, pin: self.wrong) } }
        try await v.openAlbum(s.album, pin: pin); XCTAssertEqual(Lockout.load(Lockout.albums)?.failures, 0); v.closeAlbum(s.album)
        for _ in 0..<4 { await expect(.wrongPIN) { try await v.openAlbum(s.album, pin: self.wrong) } }
        try await v.openAlbum(s.album, pin: pin); try await assertReads(v, s.inside, secret)
    }
    @MainActor func testTheWaitSurvivesReopeningTheVault() async throws {
        let s = try await scene()
        for _ in 0..<5 { await expect(.wrongPIN) { try await s.v.openAlbum(s.album, pin: self.wrong) } }
        let again = try VaultStore(root: s.m.root, session: s.v.session)
        await expect(.lockedOut) { try await again.openAlbum(s.album, pin: self.pin) }; await assertShut(again, s.inside)
    }

    // MARK: Backup

    /// A restored vault has a new key of its own, and the album still asks for its PIN there.
    @MainActor func testARestoredBackupKeepsThePINAlbumSealed() async throws {
        let s = try await scene(), v = s.v, folder = root.appending(path: "cloud"); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try await BackupService.choose(folder, for: v); try await BackupService.run(v, envelope: s.m.header().recovery)
        let n = manager("n"), r = try BackupService.restore(from: folder, key: s.key, pin: "111222", manager: n); XCTAssertEqual(r.skipped, 0)
        let back = try VaultStore(root: n.root, session: r.session)
        XCTAssertNotNil(back.album(s.album)?.lock); XCTAssertTrue(back.openedAlbums.isEmpty); XCTAssertEqual(back.visible.map(\.id), [s.outside.id]); await assertShut(back, s.inside); try await assertReads(back, s.outside, plain)
        await expect(.wrongPIN) { try await back.openAlbum(s.album, pin: self.wrong) }
        try await back.openAlbum(s.album, pin: pin); try await assertReads(back, s.inside, secret)
    }
    @MainActor func testABackupMadeWhileTheAlbumIsClosedIsComplete() async throws {
        let s = try await scene(), v = s.v, folder = root.appending(path: "cloud"); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try await BackupService.choose(folder, for: v); try await BackupService.run(v, envelope: s.m.header().recovery)
        let blobs = folder.appending(path: "\(BackupService.folderName(v.index.backupID))/blobs")
        for f in try now(v, s.inside).files + s.outside.files { XCTAssertTrue(FileManager.default.fileExists(atPath: blobs.appending(path: f.uuidString).path)) }
        XCTAssertNil(try Data(contentsOf: blobs.appending(path: s.inside.blobID.uuidString)).range(of: secret)); await assertShut(v, s.inside)
    }

    // MARK: Backups: what the reviews found

    @MainActor func cloud() throws -> URL { let f = root.appending(path: "cloud"); try FileManager.default.createDirectory(at: f, withIntermediateDirectories: true); return f }

    /// Something put in while the album was shut is under a one-off key. A restore has to open that too.
    @MainActor func testARestoreBringsBackWhatWasPutIntoAShutAlbum() async throws {
        let s = try await scene(), v = s.v, folder = try cloud(), late = Data("put in while it was shut".utf8)
        let boxed = try await put(v, late, "late.bin", in: s.album); XCTAssertNotNil(try now(v, boxed).box); await assertShut(v, boxed)
        try await BackupService.choose(folder, for: v); try await BackupService.run(v, envelope: s.m.header().recovery)
        let check = try await BackupService.rehearse(v, key: s.key); XCTAssertEqual(check.lost, 0); XCTAssertEqual(check.shut, 0); XCTAssertEqual(check.good, 3)
        XCTAssertTrue(v.openedAlbums.isEmpty); await assertShut(v, boxed, s.inside) // checking the backup opened nothing in the app
        let n = manager("n"), r = try BackupService.restore(from: folder, key: s.key, pin: "111222", manager: n); XCTAssertEqual(r.skipped, 0)
        let back = try VaultStore(root: n.root, session: r.session); XCTAssertEqual(back.index.items.count, 3); await assertShut(back, boxed, s.inside)
        try await back.openAlbum(s.album, pin: pin); try await assertReads(back, boxed, late); try await assertReads(back, s.inside, secret); XCTAssertNil(try now(back, boxed).box)
    }
    /// A new recovery key made while the album was shut can't open the album's key. Nothing is dropped: the PIN still opens it.
    @MainActor func testARestoreWithANewerKeyKeepsAShutAlbumForItsPIN() async throws {
        let s = try await scene(), v = s.v, folder = try cloud(), next = RecoveryKey()
        XCTAssertEqual(v.shutPINAlbums.map(\.id), [s.album])
        try s.m.setRecoveryKey(next, for: v.session); try v.adoptRecovery(next)
        try await BackupService.choose(folder, for: v); try await BackupService.run(v, envelope: s.m.header().recovery)
        let check = try await BackupService.rehearse(v, key: next); XCTAssertEqual(check.lost, 0); XCTAssertEqual(check.shut, 1); XCTAssertEqual(check.good, 1)
        let n = manager("n"), r = try BackupService.restore(from: folder, key: next, pin: "111222", manager: n); XCTAssertEqual(r.skipped, 0)
        let back = try VaultStore(root: n.root, session: r.session); XCTAssertEqual(back.index.items.count, 2); await assertShut(back, s.inside); try await assertReads(back, s.outside, plain)
        await expect(.wrongRecoveryKey) { try await back.rescueAlbum(s.album, with: next) }
        try await back.openAlbum(s.album, pin: pin); try await assertReads(back, s.inside, secret)
        // Entering the PIN moved the way back in to the newer key.
        back.closeAlbum(s.album); try await back.rescueAlbum(s.album, with: next); XCTAssertNil(back.album(s.album)?.lock); try await assertReads(back, s.inside, secret)
    }
    /// A damaged file in an album the key can't open is still counted as lost, not waved through.
    @MainActor func testARestoreStillNoticesABrokenFileInAShutAlbum() async throws {
        let s = try await scene(), v = s.v, folder = try cloud(), next = RecoveryKey()
        try s.m.setRecoveryKey(next, for: v.session); try v.adoptRecovery(next)
        try await BackupService.choose(folder, for: v); try await BackupService.run(v, envelope: s.m.header().recovery)
        let copy = folder.appending(path: "\(BackupService.folderName(v.index.backupID))/blobs/\(s.inside.blobID.uuidString)")
        try Data(try Data(contentsOf: copy).prefix(40)).write(to: copy)
        let n = manager("n")
        XCTAssertThrowsError(try BackupService.restore(from: folder, key: next, pin: "111222", manager: n))
        let r = try BackupService.restore(from: folder, key: next, pin: "111222", manager: n, allowMissing: true); XCTAssertEqual(r.skipped, 1)
    }
    /// Opened albums are told when a new recovery key is made, and shut ones are listed so the owner can be warned.
    @MainActor func testANewRecoveryKeyTakesOverAnOpenAlbumAtOnce() async throws {
        let s = try await scene(), v = s.v, next = RecoveryKey()
        try await v.openAlbum(s.album, pin: pin); XCTAssertTrue(v.shutPINAlbums.isEmpty)
        try s.m.setRecoveryKey(next, for: v.session); try v.adoptRecovery(next); v.closeAlbum(s.album)
        await expect(.wrongRecoveryKey) { try await v.rescueAlbum(s.album, with: s.key) }
        try await v.rescueAlbum(s.album, with: next); try await assertReads(v, s.inside, secret)
    }
    /// What is shared never carries which PIN album it came from.
    @MainActor func testASharedCopyForgetsItsAlbum() async throws {
        let s = try await scene(), i = try now(s.v, s.inside); XCTAssertEqual(i.sealed, s.album)
        XCTAssertNil(i.forSharing().sealed); XCTAssertNil(i.forSharing().box); XCTAssertNil(i.forSharing().albumID)
    }
    /// Two taps on Set can't leave the files under one key and the lock holding another.
    @MainActor func testSettingThePINTwiceAtOnceGivesOneKey() async throws {
        let s = try await scene(locked: false), v = s.v
        async let a: Void = v.lockAlbum(s.album, pin: pin); async let b: Void = v.lockAlbum(s.album, pin: pin)
        let first = (try? await a) != nil, second = (try? await b) != nil; XCTAssertTrue(first != second, "exactly one of them sets the PIN")
        v.closeAlbum(s.album); await assertShut(v, s.inside); try await v.openAlbum(s.album, pin: pin); try await assertReads(v, s.inside, secret)
    }
}
