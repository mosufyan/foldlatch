import CryptoKit
import XCTest
@testable import Foldlatch

final class PasskeyTests: XCTestCase {
    /// Just enough CBOR to read back what a site would read.
    struct CBOR { var d: [UInt8], i = 0
        mutating func next() throws -> Any {
            guard i < d.count else { throw VaultError.damaged }; let b = d[i]; i += 1; let kind = b >> 5; var n = Int(b & 31); if n == 24 { n = Int(d[i]); i += 1 } else if n == 25 { n = Int(d[i]) << 8 | Int(d[i + 1]); i += 2 } else if n > 25 { throw VaultError.damaged }
            switch kind { case 0: return n; case 1: return -1 - n; case 2: defer { i += n }; return Data(d[i..<i + n]); case 3: defer { i += n }; return String(decoding: d[i..<i + n], as: UTF8.self); case 5: var m: [AnyHashable: Any] = [:]; for _ in 0..<n { let k = try next() as! AnyHashable; m[k] = try next() }; return m; default: throw VaultError.damaged }
        }
    }
    func testASiteCanRegisterAndCheckIt() throws {
        for _ in 0..<50 {
            let k = Passkey(site: "example.com", user: "ana", handle: Data.random(16)); var c = CBOR(d: Array(try k.attestation())); let o = try XCTUnwrap(try c.next() as? [AnyHashable: Any]); XCTAssertEqual(c.i, c.d.count); XCTAssertEqual(o["fmt"] as? String, "none"); XCTAssertEqual((o["attStmt"] as? [AnyHashable: Any])?.count, 0)
            let a = Array(try XCTUnwrap(o["authData"] as? Data)); XCTAssertEqual(Data(a[0..<32]), Data(SHA256.hash(data: Data("example.com".utf8)))); XCTAssertEqual(a[32], 0x4D); XCTAssertEqual(Array(a[33..<37]), [0, 0, 0, 0]); XCTAssertEqual(Array(a[37..<53]), [UInt8](repeating: 0, count: 16)); XCTAssertEqual(Int(a[53]) << 8 | Int(a[54]), 32); XCTAssertEqual(Data(a[55..<87]), k.id)
            var q = CBOR(d: Array(a[87...])); let key = try XCTUnwrap(try q.next() as? [AnyHashable: Any]); XCTAssertEqual(q.i, q.d.count); XCTAssertEqual(key[1] as? Int, 2); XCTAssertEqual(key[3] as? Int, -7); XCTAssertEqual(key[-1] as? Int, 1); let pub = try P256.Signing.PublicKey(rawRepresentation: (key[-2] as! Data) + (key[-3] as! Data))
            let hash = Data(SHA256.hash(data: Data.random(40))), s = try k.sign(hash), sig = try P256.Signing.ECDSASignature(derRepresentation: s.signature); XCTAssertEqual(s.auth.count, 37); XCTAssertEqual(s.auth[32], 0x0D); XCTAssertTrue(pub.isValidSignature(sig, for: s.auth + hash))
            XCTAssertFalse(pub.isValidSignature(sig, for: s.auth + Data(SHA256.hash(data: hash)))); XCTAssertThrowsError(try k.sign(Data(count: 31))); XCTAssertNil(try k.attestation().range(of: k.key))
        }
        let a = Passkey(site: "a.com", user: "", handle: Data()), b = Passkey(site: "a.com", user: "", handle: Data()); XCTAssertNotEqual(a.id, b.id); XCTAssertNotEqual(a.key, b.key)
    }
    func testPasskeysJoinTheRightLoginAndNeverLeave() throws {
        func saved(_ k: Passkey, updates: UUID? = nil) -> AutoFillBox.Saved { .init(host: k.site, username: k.user, password: "", title: nil, session: UUID().uuidString, pending: false, updates: updates, passkey: k) }
        var r = PrivateRecord.blank(.login); r.title = "Shop"; r.set("Website", "https://shop.com"); r.set("Username", "Ana@x.org"); r.set("Password", "pw"); let k = Passkey(site: "shop.com", user: "ana@x.org", handle: Data([1]))
        let one = VaultStore.merging([r], [saved(k)]); XCTAssertEqual(one.count, 1); XCTAssertEqual(one[0].passkeys, [k]); XCTAssertEqual(one[0].value("Password"), "pw"); XCTAssertEqual(VaultStore.merging(one, [saved(k)]), one)
        let again = Passkey(site: "shop.com", user: "ana@x.org", handle: Data([1])); XCTAssertEqual(VaultStore.merging(one, [saved(again)])[0].passkeys, [again]); let two = Passkey(site: "shop.com", user: "ana@x.org", handle: Data([2])); XCTAssertEqual(VaultStore.merging(one, [saved(two)])[0].passkeys?.count, 2)
        let other = VaultStore.merging([r], [saved(.init(site: "shop.com.evil.org", user: "ana@x.org", handle: Data([1])))]); XCTAssertEqual(other.count, 2); XCTAssertNil(other[0].passkeys); XCTAssertEqual(other[1].value("Website"), "https://shop.com.evil.org"); XCTAssertEqual(VaultStore.merging([r], [saved(.init(site: "shop.com", user: "ben", handle: Data([3])))]).count, 2)
        // Usable without a password, and kept through sealing.
        let l = VaultStore.logins(other); XCTAssertEqual(l.count, 2); XCTAssertEqual(l[1].passkeys?.count, 1); let key = Data.random(32); XCTAssertEqual(try AutoFillBox.open(AutoFillBox.seal(l, key), key), l)
        // Logins sealed before passkeys existed still open.
        struct Old: Codable { let id: UUID, title: String, hosts: [String], username: String, password: String, code: String? }; let old = try JSONDecoder().decode([AutoFillBox.Login].self, from: JSONEncoder().encode([Old(id: UUID(), title: "a", hosts: ["a.org"], username: "b", password: "c", code: nil)])); XCTAssertNil(old[0].passkeys)
        // Neither a shared vault nor a link ever carries one, and nobody can plant one.
        XCTAssertNil(one[0].forSharing().passkeys); XCTAssertNil(PrivateRecord.received(one[0]).passkeys); let link = try JSONEncoder().encode(LinkShare.card(one[0])); for secret in [k.key.base64EncodedString(), k.id.base64EncodedString()] { XCTAssertFalse(String(decoding: link, as: UTF8.self).contains(secret)) }
    }
    func testThePasskeyListShowsEveryOneBySiteAndFinds() {
        func login(_ title: String, _ keys: [Passkey], archived: Bool = false) -> PrivateRecord { var r = PrivateRecord.blank(.login); r.title = title; r.passkeys = keys; r.archived = archived ? true : nil; return r }
        let b1 = Passkey(site: "bank.example", user: "ana", handle: Data([1])), b2 = Passkey(site: "bank.example", user: "Ben", handle: Data([2])), s = Passkey(site: "shop.example", user: "ana@x.org", handle: Data([3])), old = Passkey(site: "old.example", user: "ana", handle: Data([4]))
        let records = [login("Shop", [s]), login("Bank", [b2, b1]), login("Old", [old], archived: true), login("No passkey", [])]
        let all = PasskeysView.entries(records)
        XCTAssertEqual(all.map(\.key), [b1, b2, s], "by site, then account; archived logins stay out")
        XCTAssertEqual(all.first?.record.title, "Bank", "each passkey keeps its login")
        XCTAssertEqual(PasskeysView.entries(records, matching: " SHOP ").map(\.key), [s], "site, any case, spaces ignored")
        XCTAssertEqual(PasskeysView.entries(records, matching: "ben").map(\.key), [b2], "account")
        XCTAssertEqual(PasskeysView.entries(records, matching: "Bank").count, 2, "login name")
        XCTAssertTrue(PasskeysView.entries(records, matching: "nothing").isEmpty)
        XCTAssertEqual(PasskeysView.tint("bank.example"), PasskeysView.tint("bank.example"), "a site keeps its colour")
    }
}
