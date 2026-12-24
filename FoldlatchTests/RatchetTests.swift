import CryptoKit
import XCTest
@testable import Foldlatch

final class RatchetTests: XCTestCase {
    private let at = ChatAddress(id: Data.random(16).base64URL, write: Data.random(32).base64URL)
    private func pair() throws -> (Ratchet, Ratchet) {
        let ben = try Identity(), ana = try Identity(), v = try ChatStart.invite(ben, name: "Ben", address: at), t = try XCTUnwrap(ChatStart.Ticket(v.ticket.link)); XCTAssertEqual(t, v.ticket); let (inv, raw) = try ChatStart.read(v.box, t); XCTAssertEqual(raw, v.raw); XCTAssertEqual(inv.card.name, "Ben")
        let (a, hello) = try ChatStart.accept(inv, raw, ana, name: "Ana", address: at), (b, h) = try ChatStart.welcome(hello, ben, prekey: v.prekey, invitation: v.raw); XCTAssertEqual(h.card.name, "Ana"); XCTAssertEqual(h.card.id, try ana.card(name: "").id); return (a, b)
    }
    private func d(_ s: String) -> Data { Data(s.utf8) }

    func testTalkingBackAndForth() throws {
        var (a, b) = try pair(); for i in 0..<30 { let one = d("a\(i)"), two = d("b\(i)"); if i % 3 != 1 { XCTAssertEqual(try b.open(a.seal(one)), one) }; if i % 4 != 2 { XCTAssertEqual(try a.open(b.seal(two)), two) } }
    }
    func testBothMayWriteAtOnce() throws { var (a, b) = try pair(); _ = try b.open(a.seal(d("hi"))); for _ in 0..<10 { let x = try a.seal(d("x")), y = try b.seal(d("y")), z = try a.seal(d("z")); XCTAssertEqual(try a.open(y), d("y")); XCTAssertEqual(try b.open(x), d("x")); XCTAssertEqual(try b.open(z), d("z")) } }
    /// Any order, across many turns, with some lost for good.
    func testAnyOrderAndLosses() throws {
        for _ in 0..<12 {
            var (a, b) = try pair(), toB: [(Data, Data)] = [], toA: [(Data, Data)] = []
            for i in 0..<60 {
                if Bool.random() { let m = d("a\(i)"); toB.append((m, try a.seal(m))) } else { let m = d("b\(i)"); toA.append((m, try b.seal(m))) }
                if Bool.random(), !toB.isEmpty { let (m, s) = toB.remove(at: .random(in: 0..<toB.count)); XCTAssertEqual(try b.open(s), m) }; if Bool.random(), !toA.isEmpty { let (m, s) = toA.remove(at: .random(in: 0..<toA.count)); XCTAssertEqual(try a.open(s), m) }
                if i % 17 == 16, !toB.isEmpty { toB.removeFirst() }
            }
            for (m, s) in toB.shuffled() { XCTAssertEqual(try b.open(s), m) }; for (m, s) in toA.shuffled() { XCTAssertEqual(try a.open(s), m) }
        }
    }
    func testRepeatsAndChangesAreRefusedAndHarmNothing() throws {
        var (a, b) = try pair(); let one = try a.seal(d("one")); XCTAssertEqual(try b.open(one), d("one")); let before = b; XCTAssertThrowsError(try b.open(one), "a repeat")
        let two = try a.seal(d("two")); for i in stride(from: 0, to: two.count, by: 311) { var bad = two; bad[i] ^= 1; XCTAssertThrowsError(try b.open(bad)) }; for bad in [Data(), Data([1]), two.dropLast(), two + Data([0])] { XCTAssertThrowsError(try b.open(Data(bad))) }; XCTAssertEqual(b, before); XCTAssertEqual(try b.open(two), d("two")); XCTAssertThrowsError(try a.open(two), "a message can't be sent back to its writer")
    }
    /// Someone copies the whole phone at one moment. What came before stays shut, and after one exchange so does what follows.
    func testAStolenCopyOpensNeitherThePastNorTheFuture() throws {
        var (a, b) = try pair(); let old = try a.seal(d("old")); _ = try b.open(old); _ = try a.open(b.seal(d("reply"))); var copy = b; XCTAssertThrowsError(try copy.open(old), "the past")
        _ = try b.open(a.seal(d("next"))); _ = try a.open(b.seal(d("healing"))); let future = try a.seal(d("private")); XCTAssertThrowsError(try copy.open(future), "the future"); XCTAssertEqual(try b.open(future), d("private"))
    }
    func testNobodyCanStepInBetween() throws {
        let ben = try Identity(), eve = try Identity(), ana = try Identity(), v = try ChatStart.invite(ben, name: "Ben", address: at), e = try ChatStart.invite(eve, name: "Ben", address: at)
        XCTAssertThrowsError(try ChatStart.read(e.box, v.ticket)); let forged = ChatStart.Ticket(id: v.ticket.id, key: v.ticket.key, card: e.ticket.card); XCTAssertThrowsError(try ChatStart.read(v.box, forged))
        let (inv, raw) = try ChatStart.read(v.box, v.ticket), (_, hello) = try ChatStart.accept(inv, raw, ana, name: "Ana", address: at); XCTAssertThrowsError(try ChatStart.welcome(hello, eve, prekey: v.prekey, invitation: v.raw).0); XCTAssertThrowsError(try ChatStart.welcome(hello, ben, prekey: e.prekey, invitation: v.raw)); XCTAssertThrowsError(try ChatStart.welcome(hello, ben, prekey: v.prekey, invitation: e.raw), "tied to this one invitation")
        let s = URL(string: "https://share.example")!; XCTAssertEqual(ChatStart.Ticket(v.ticket.web(s), server: s), v.ticket);
        XCTAssertEqual(ChatStart.Ticket("Join me in a private chat on Foldlatch. Open this on your iPhone.\n\n" + v.ticket.web(s) + "\n", server: s), v.ticket, "found inside the whole message")
        XCTAssertEqual(ChatStart.Ticket("tap: " + v.ticket.link, server: s), v.ticket)
        XCTAssertNil(ChatStart.Ticket("https://evil.example/i#" + v.ticket.link.dropFirst(ChatStart.Ticket.start.count), server: s), "other servers' links are refused")
        XCTAssertNil(ChatStart.Ticket(v.ticket.web(URL(string: "https://evil.example")!), server: s))
        for bad in ["", "foldlatch://invite#", "foldlatch://invite#abc", "https://x.com/#" + String(v.ticket.link.suffix(107))] { XCTAssertNil(ChatStart.Ticket(bad)) }
    }
    func testTheRelayCannotTellMessagesApart() throws { var (a, b) = try pair(); _ = try b.open(a.seal(d("hi"))); let like = try b.seal(d("❤️")), long = try b.seal(Data(repeating: 65, count: 3000)); XCTAssertEqual(like.count, long.count); _ = try a.open(long); _ = try a.open(like) }
    func testAHugeJumpIsRefused() throws { var (a, b) = try pair(); for _ in 0..<1001 { _ = try a.seal(d("x")) }; XCTAssertThrowsError(try b.open(a.seal(d("far")))) }
    func testItSurvivesBeingSaved() throws { var (a, b) = try pair(); for i in 0..<8 { _ = try a.seal(d("lost")); a = try JSONDecoder().decode(Ratchet.self, from: JSONEncoder().encode(a)); b = try JSONDecoder().decode(Ratchet.self, from: JSONEncoder().encode(b)); XCTAssertEqual(try b.open(a.seal(d("\(i)"))), d("\(i)")); XCTAssertEqual(try a.open(b.seal(d("r"))), d("r")) } }
}
