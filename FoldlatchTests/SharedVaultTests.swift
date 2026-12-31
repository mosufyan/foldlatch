import CryptoKit
import XCTest
@testable import Foldlatch

/// Three phones and one shared folder that nobody trusts.
@MainActor final class SharedVaultTests: XCTestCase {
    var root: URL!, folder: URL!
    override func setUp() async throws { root = URL.cachesDirectory.appending(path: "s-\(UUID().uuidString)"); folder = root.appending(path: "Family"); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }
    func phone(_ name: String) throws -> VaultStore {
        let m = KeyManager(root: root.appending(path: name), iterations: 1000), id = try Identity(), (s, _) = try m.create(pin: "135790", inboxPublicKey: id.agreement().publicKey.rawRepresentation)
        let v = try VaultStore(root: m.root, session: s, identity: id); try v.update { $0.displayName = name }; return v
    }
    func card(_ v: VaultStore) throws -> ContactCard { try v.index.identity.card(name: v.index.displayName) }
    func know(_ a: VaultStore, _ b: VaultStore) throws { let c = try card(b); try a.update { $0.contacts.append(c) } }
    func add(_ v: VaultStore, _ vault: UUID, _ text: String) async throws { let u = root.appending(path: UUID().uuidString); try Data(text.utf8).write(to: u); try await v.add(.init(url: u, name: "\(text).txt", type: .plainText), to: v.shared(vault)!.album) }
    func names(_ v: VaultStore, _ id: UUID) -> Set<String> { Set(v.items(in: v.shared(id)!.album).map(\.filename)) }
    func login(_ v: VaultStore, _ id: UUID, _ title: String, _ p: String) throws { var r = PrivateRecord.blank(.login); r.title = title; r.set("Password", p); r.vault = id; try v.save(r) }
    func files(_ sub: String) throws -> [URL] { try FileManager.default.contentsOfDirectory(at: FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)[0].appending(path: sub), includingPropertiesForKeys: nil) }
    func fails(_ e: VaultError, _ body: () async throws -> Void, line: UInt = #line) async { do { try await body(); XCTFail("expected \(e)", line: line) } catch { XCTAssertEqual(error as? VaultError, e, line: line) } }
    /// Ana owns the vault, Ben edits.
    func pair(_ role: SharedVault.Role = .editor) async throws -> (VaultStore, VaultStore, UUID) {
        let a = try phone("Ana"), b = try phone("Ben"); try know(a, b); try know(b, a)
        let id = try await a.createShared("Family", in: folder); try await a.setMembers(id, [.init(card: card(b), role: role)]); let j = try await b.joinShared(in: folder); XCTAssertEqual(id, j); return (a, b, id)
    }

    func testFilesAndSecretsReachBothPhones() async throws {
        let (a, b, id) = try await pair()
        try await add(a, id, "lease"); try login(a, id, "Router", "one"); try await a.sync(id); try await b.sync(id)
        XCTAssertEqual(names(b, id), ["lease.txt"]); XCTAssertEqual(b.index.records.first?.value("Password"), "one"); XCTAssertEqual(b.items(in: b.shared(id)!.album)[0].sharedBy, "Ana")
        let d = try await b.data(b.items(in: b.shared(id)!.album)[0]); XCTAssertEqual(d, Data("lease".utf8))
        var r = b.index.records[0]; r.set("Password", "two"); try b.save(r); try await add(b, id, "deed"); try await b.sync(id); try await a.sync(id)
        XCTAssertEqual(names(a, id), ["lease.txt", "deed.txt"]); XCTAssertEqual(a.index.records.count, 1); XCTAssertEqual(a.index.records[0].value("Password"), "two"); XCTAssertEqual(a.index.records[0].history?.first?.value, "one")
        for _ in 0..<3 { try await a.sync(id); try await b.sync(id) }
        XCTAssertEqual(a.index.records.count, 1); XCTAssertEqual(names(a, id).count, 2); XCTAssertEqual(try files("changes").count, 4) // nothing is sent twice
    }
    func testNothingReadableInTheFolder() async throws {
        let (a, _, id) = try await pair(); try await add(a, id, "lease-secret"); try login(a, id, "Routerbox", "hunter-two"); try await a.sync(id)
        let all = try (files("changes") + files("files") + files("lists")).reduce(into: Data()) { $0 += try Data(contentsOf: $1) }
        for s in ["lease-secret", "Routerbox", "hunter-two"] { XCTAssertNil(all.range(of: Data(s.utf8))); XCTAssertNil(all.range(of: Data(Data(s.utf8).base64EncodedString().dropLast(4).utf8))) }
    }
    func testRemovedPersonCannotReadOrAdd() async throws {
        let (a, b, id) = try await pair(); try await add(b, id, "before"); try await b.sync(id); try await a.sync(id)
        // Ben works from an old copy of the folder's lists after being removed.
        let old = root.appending(path: "old"); try FileManager.default.copyItem(at: folder, to: old)
        try await a.setMembers(id, []); try await add(a, id, "after"); try await a.sync(id)
        await fails(.notMember) { try await b.sync(id) }
        let me = b.index.identity, owner = try card(a), base = SharedVault.base(old, id), s = try SharedVault.read(base, vault: id, owner: owner, me: me, remembered: nil)
        XCTAssertThrowsError(try SharedVault.read(SharedVault.base(folder, id), vault: id, owner: owner, me: me, remembered: nil))
        var r = PrivateRecord.blank(.note); r.title = "Planted"; _ = try SharedVault.write(.init(target: UUID(), counter: 1, kind: .record, record: r), SharedVault.base(folder, id), s, me: me)
        try await a.sync(id); XCTAssertTrue(a.index.records.isEmpty); XCTAssertEqual(names(a, id), ["before.txt", "after.txt"]) // earlier work still counts
        for f in try files("changes") { let e = try JSONDecoder().decode(SharedVault.Entry.self, from: JSONDecoder().decode(SharedVault.Signed.self, from: Data(contentsOf: f)).body); if e.list == s.list.number + 1 { for k in s.keys { XCTAssertThrowsError(try Seal.open(e.sealed, KeyDerivation.hkdf(k, info: "foldlatch/1/shared-entry"), aad: Data())) } } }
    }
    func testViewersCannotChangeAnything() async throws {
        let (a, b, id) = try await pair(.viewer); try await add(a, id, "one"); try await a.sync(id); try await b.sync(id); XCTAssertEqual(names(b, id), ["one.txt"])
        try await add(b, id, "mine"); try await b.sync(id); XCTAssertEqual(try files("changes").count, 1)
        let me = b.index.identity, s = try SharedVault.read(SharedVault.base(folder, id), vault: id, owner: card(a), me: me, remembered: nil)
        let t = a.shared(id)!.seen.keys.first!; _ = try SharedVault.write(.init(target: t, counter: 99, kind: .gone), SharedVault.base(folder, id), s, me: me) // a modified app
        try await a.sync(id); XCTAssertEqual(names(a, id), ["one.txt"])
    }
    func testRollbackForgeryAndSwapsAreRefused() async throws {
        let (a, b, id) = try await pair(); try await add(a, id, "x"); try await a.sync(id)
        let c = try phone("Eve"), base = SharedVault.base(folder, id), l2 = base.appending(path: "lists/000002"), good = try Data(contentsOf: l2)
        try FileManager.default.removeItem(at: l2); await fails(.rolledBack) { try await b.sync(id) }
        let one = try SharedVault.read(base, vault: id, owner: card(a), me: a.index.identity, remembered: nil)
        try SharedVault.writeList(base, vault: id, name: "Family", members: [.init(card: card(a), role: .owner), .init(card: card(c), role: .editor), .init(card: card(b), role: .editor)], after: one, me: c.index.identity)
        await fails(.badSignature) { try await b.sync(id) }; try FileManager.default.removeItem(at: l2)
        try SharedVault.writeList(base, vault: id, name: "Family", members: [.init(card: card(a), role: .owner), .init(card: card(b), role: .viewer)], after: one, me: a.index.identity) // even the owner can't rewrite the past
        await fails(.rolledBack) { try await b.sync(id) }; try good.write(to: l2)
        let e = try files("changes")[0]; var bad = try Data(contentsOf: e); bad[bad.count / 2] ^= 1; let keep = try Data(contentsOf: e); try bad.write(to: e); try Data("junk".utf8).write(to: base.appending(path: "changes/\(UUID().uuidString)"))
        try await b.sync(id); XCTAssertTrue(names(b, id).isEmpty); try keep.write(to: e); try await b.sync(id); XCTAssertEqual(names(b, id), ["x.txt"])
    }
    func testDamagedFileIsNotImportedAndArrivesLater() async throws {
        let (a, b, id) = try await pair(); try await add(a, id, "x"); try await a.sync(id); let f = try files("files")[0], good = try Data(contentsOf: f); var bad = good; bad[bad.count - 3] ^= 1; try bad.write(to: f)
        try await b.sync(id); XCTAssertTrue(names(b, id).isEmpty); XCTAssertTrue(b.files.storedIDs().isEmpty); try good.write(to: f); try await b.sync(id); XCTAssertEqual(names(b, id), ["x.txt"])
    }
    func testDeletingIsKindToOthers() async throws {
        let (a, b, id) = try await pair(); try await add(a, id, "x"); try login(a, id, "L", "p"); try await a.sync(id); try await b.sync(id)
        try a.moveToTrash([a.items(in: a.shared(id)!.album)[0].id]); try a.deleteRecord(a.index.records[0].id); try await a.sync(id); try await b.sync(id)
        XCTAssertEqual(b.trash.count, 1); XCTAssertEqual(b.index.records.first?.archived, true); XCTAssertNil(b.index.records.first?.vault); XCTAssertTrue(try files("files").isEmpty)
        try await add(a, id, "y"); try await a.sync(id); try await b.sync(id); try b.deleteAlbum(b.shared(id)!.album); try await a.sync(id); XCTAssertEqual(names(a, id), ["y.txt"]) // leaving removes nothing for others
    }
    /// Taken out, then put back: the others get it again, and a late word about the first removal doesn't take it away.
    func testSomethingPutBackIsSharedAgain() async throws {
        let (a, b, id) = try await pair(); try await add(a, id, "x"); try login(a, id, "L", "p"); try await a.sync(id); try await b.sync(id)
        let item = a.items(in: a.shared(id)!.album)[0].id, record = a.index.records[0].id
        try a.moveToTrash([item]); var r = a.index.records[0]; r.vault = nil; try a.save(r); try await a.sync(id); try await b.sync(id); XCTAssertEqual(names(b, id), [])
        try a.restore([item]); try a.update { x in for i in x.items.indices { x.items[i].albumID = x.shared![0].album } }; r = a.index.records.first { $0.id == record }!; r.vault = id; try a.save(r); try await a.sync(id); try await b.sync(id); try await a.sync(id)
        XCTAssertEqual(names(b, id), ["x.txt"]); XCTAssertEqual(names(a, id), ["x.txt"]); XCTAssertEqual(b.index.records.filter { $0.vault == id }.count, 1); XCTAssertEqual(a.index.records.filter { $0.vault == id }.count, 1)
    }
    func testBothChangingAtOnceAgree() async throws {
        let (a, b, id) = try await pair(); try login(a, id, "L", "p"); try await a.sync(id); try await b.sync(id)
        for (v, p) in [(a, "from-ana"), (b, "from-ben")] { var r = v.index.records[0]; r.set("Password", p); try v.save(r) }
        try await a.sync(id); try await b.sync(id); try await a.sync(id); try await b.sync(id)
        XCTAssertEqual(a.index.records[0].value("Password"), b.index.records[0].value("Password")); XCTAssertTrue(a.index.records[0].history?.contains { $0.value == "p" } ?? false)
    }
    func testStrangersVaultIsRefused() async throws {
        let a = try phone("Ana"), b = try phone("Ben"); try know(a, b); let id = try await a.createShared("Trap", in: folder); try await a.setMembers(id, [.init(card: card(b), role: .editor)]); await fails(.unknownOwner) { _ = try await b.joinShared(in: self.folder) }
        let c = try phone("Cat"); try know(c, a); await fails(.notMember) { _ = try await c.joinShared(in: self.folder) }
    }
    func testInterruptedSendIsFinishedOnce() async throws {
        let (a, b, id) = try await pair(); try await add(a, id, "x"); try await a.sync(id); for f in try files("changes") { try FileManager.default.removeItem(at: f) }
        try await a.sync(id); try await b.sync(id); try await a.sync(id); XCTAssertEqual(names(b, id), ["x.txt"]); XCTAssertEqual(names(a, id), ["x.txt"]); XCTAssertEqual(try files("files").count, 1)
    }
}
