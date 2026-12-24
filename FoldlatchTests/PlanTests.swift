import CryptoKit
import StoreKit
import StoreKitTest
import XCTest
@testable import Foldlatch

@MainActor final class PlanTests: XCTestCase {
    private func seal(_ json: String, _ k: P256.Signing.PrivateKey) throws -> Data { let b = Data(json.utf8), s = try k.signature(for: Data("foldlatch/1/plan\n".utf8) + b); return try JSONSerialization.data(withJSONObject: ["plan": b.base64EncodedString(), "sig": s.rawRepresentation.base64EncodedString()]) }
    private func json(_ seq: Int, _ extra: String = "") -> String { "{\"v\":1,\"seq\":\(seq),\"at\":1800000000000,\"live\":true,\"freeItems\":300,\"perks\":{\"items\":{\"plan\":\"free\"},\"clip\":{\"plan\":\"plus\",\"from\":\"2027-06-30\",\"keep\":true}\(extra)}}" }
    private func box() -> UserDefaults { let n = "plan-\(UUID())"; addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: n) }; return UserDefaults(suiteName: n)! }
    private let june = Plan.day("2027-06-30")!, day = 86400.0

    func testOnlyTheOwnersNewestPlanCounts() throws {
        let k = P256.Signing.PrivateKey(), d = box(), p = Plus(d, key: k.publicKey), one = try seal(json(1), k), two = try seal(json(2, ",\"pdf\":{\"plan\":\"plus\",\"from\":\"2026-01-01\",\"keep\":false}"), k)
        XCTAssertFalse(p.accept(try seal(json(9), P256.Signing.PrivateKey())), "signed by someone else"); var bent = one; bent[bent.count / 2] ^= 1; XCTAssertFalse(p.accept(bent)); XCTAssertFalse(p.accept(Data())); XCTAssertFalse(p.accept(Data(repeating: 32, count: 30_000))); XCTAssertEqual(p.plan, Plan()); XCTAssertTrue(p.accept(two)); XCTAssertFalse(p.accept(one), "an old plan can't come back"); XCTAssertTrue(p.accept(two))
        XCTAssertEqual(Plus(d, key: k.publicKey).plan.seq, 2, "it's remembered"); XCTAssertEqual(Plus(d, key: P256.Signing.PrivateKey().publicKey).plan, Plan(), "and checked again each time"); XCTAssertEqual(Plus(d, key: nil).plan, Plan())
    }
    func testEarlyUsersKeepWhatTheyHad() throws {
        let k = P256.Signing.PrivateKey(), p = try XCTUnwrap(Plan.open(seal(json(1), k), key: k.publicKey))
        XCTAssertFalse(p.needsPlus(.clip, joined: june - 90 * day, now: june - day), "not yet"); XCTAssertFalse(p.needsPlus(.clip, joined: june - 1, now: june + 900 * day), "they had it before"); XCTAssertTrue(p.needsPlus(.clip, joined: june, now: june)); XCTAssertTrue(p.needsPlus(.clip, joined: june + day, now: june + 2 * day)); for x in Perk.allCases where x != .clip { XCTAssertFalse(p.needsPlus(x, joined: .now, now: june + day)) }
        var q = p; q.perks["clip"]?.keep = false; XCTAssertTrue(q.needsPlus(.clip, joined: .distantPast, now: june)); q.live = false; XCTAssertFalse(q.needsPlus(.clip, joined: .distantPast, now: june)); q.live = true
        for bad in [nil, "", "soon", "2027-13-01", "2027-02-30", "2027-06"] { q.perks["clip"]?.from = bad; XCTAssertFalse(q.needsPlus(.clip, joined: .now, now: .distantFuture), "anything unclear is free") }
    }
    /// The list the owner sees and the one the app follows must stay the same, and hold nothing about security.
    func testTheConsoleAndTheAppKnowTheSamePerks() throws {
        let f = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "server/src/plan.js"), s = try String(contentsOf: f, encoding: .utf8), body = s.components(separatedBy: "export const PERKS = {")[1].components(separatedBy: "\n};")[0]
        XCTAssertEqual(Set(body.matches(of: /\n  (\w+): \{/).map { String($0.1) }), Set(Perk.allCases.map(\.rawValue)))
    }
    func testNobodyIsStoppedBeforePlusIsOnSale() { let p = Plus(box(), key: nil); for x in Perk.allCases { XCTAssertTrue(p.has(x)) }; XCTAssertTrue(p.missing.isEmpty) }

    func testBuyingUnlocksAndARefundLocks() async throws {
        let s = try SKTestSession(configurationFileNamed: "Foldlatch"); s.resetToDefaultState(); s.disableDialogs = true; s.clearTransactions(); defer { s.clearTransactions() }
        let p = Plus(box(), key: nil); var plan = Plan(); plan.live = true; plan.perks["clip"] = .init(plan: "plus", from: "2026-01-01", keep: true); p.use(plan, joined: .now); await p.refresh(); XCTAssertFalse(p.has(.clip)); XCTAssertEqual(p.missing, [.clip])
        await p.load(); XCTAssertEqual(p.products.map(\.id), ["com.foldlatch.plus.monthly", "com.foldlatch.plus.yearly", "com.foldlatch.plus.lifetime"]); try await p.buy(p.products[2]); XCTAssertTrue(p.active); XCTAssertTrue(p.has(.clip))
        let t = try XCTUnwrap(s.allTransactions().first); try s.refundTransaction(identifier: t.identifier); for _ in 0..<40 where p.active { try await Task.sleep(for: .milliseconds(100)); await p.refresh() }; XCTAssertFalse(p.has(.clip))
    }
}
