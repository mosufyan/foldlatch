import CryptoKit
import XCTest
@testable import Foldlatch

/// Emergency access: the key opens only for the chosen person, and what arrives from a chat is checked.
final class TrustTests: XCTestCase {
    func testTheKeyIsSealedForTheTrustedPersonAlone() throws {
        let them = try Identity(), stranger = try Identity(), key = RecoveryKey()
        let gift = TrustGift(key: key.text, from: "Ana", note: "The backup is in my iCloud Drive.")
        let box = try PQBox.seal(JSONEncoder().encode(gift), to: them.card(name: "").agreementKey, info: Trusted.info)
        let got = try Trusted.open(box, with: them); XCTAssertEqual(got.key, key.text); XCTAssertEqual(got.note, gift.note)
        XCTAssertThrowsError(try Trusted.open(box, with: stranger))
        let junk = try PQBox.seal(JSONEncoder().encode(TrustGift(key: "not a key", from: "", note: "")), to: them.card(name: "").agreementKey, info: Trusted.info)
        XCTAssertThrowsError(try Trusted.open(junk, with: them), "only a real recovery key is accepted")
    }
    func testTheEmailIsSealedWithTheirToken() throws {
        let token = ChatRelay.token(), box = try Trusted.seal(mail: "me@example.org", for: token), raw = try XCTUnwrap(Data(base64Encoded: box))
        let k = SymmetricKey(data: SHA256.hash(data: Data(("foldlatch/1/trust-mail|" + token).utf8)))
        XCTAssertEqual(String(decoding: try AES.GCM.open(.init(combined: raw), using: k), as: UTF8.self), "me@example.org")
        let other = SymmetricKey(data: SHA256.hash(data: Data(("foldlatch/1/trust-mail|" + ChatRelay.token()).utf8))); XCTAssertThrowsError(try AES.GCM.open(.init(combined: raw), using: other))
    }
    @MainActor func testWhatArrivesIsChecked() {
        var t = Talk(stage: .open, server: URL(string: "https://example.org")!, box: .init(id: "", read: "", write: ""))
        let good = TrustCard(id: ChatRelay.address(), token: ChatRelay.token(), days: 7)
        _ = ChatCenter.apply(.init(what: .trust(TrustCard(id: "x", token: "y", days: 7))), to: &t); XCTAssertNil(t.trust)
        _ = ChatCenter.apply(.init(what: .trust(TrustCard(id: good.id, token: good.token, days: 3))), to: &t); XCTAssertNil(t.trust, "only the offered waits")
        _ = ChatCenter.apply(.init(what: .trust(good)), to: &t); XCTAssertEqual(t.trust, good); XCTAssertEqual(t.notes.last?.content, .event(.trusted))
        _ = ChatCenter.apply(.init(what: .untrust("someone-else")), to: &t); XCTAssertEqual(t.trust, good)
        _ = ChatCenter.apply(.init(what: .untrust(good.id)), to: &t); XCTAssertNil(t.trust); XCTAssertEqual(t.notes.last?.content, .event(.untrusted))
    }
}
