import XCTest
@testable import Foldlatch

/// Scam messages that ask for a sign-in code are the most dangerous kind, so they must never come back as merely "check first".
final class MessageCheckTests: XCTestCase {
    func testBankScamAskingForTheCodeIsDanger() {
        let m = "URGENT your bank account is locked. Verify within 24 hours or it will be closed: http://bank-secure-login.xyz/verify and send the code we texted you"
        let f = MessageCheck.findings(m)
        XCTAssertEqual(f.first?.level, .danger, "asking for the code comes first and is a danger")
        XCTAssertTrue(f.contains { $0.text.hasPrefix("It rushes you") })
        XCTAssertEqual(MessageCheck.links(m).first?.host(), "bank-secure-login.xyz")
    }
    func testBeingToldNeverToShareTheCodeIsNotDanger() {
        XCTAssertFalse(MessageCheck.findings("Your code is 482913. Never share this code with anyone.").contains { $0.level == .danger })
    }
}

/// Names dressed up with lookalike symbols, or left in their coded form, must never pass as clean.
final class LookalikeLinkTests: XCTestCase {
    private func worst(_ s: String) -> Finding.Level? { LinkCheck.address(s).flatMap { LinkCheck.findings($0).map(\.level).max() } }
    func testSymbolsDressedAsLettersAreDanger() {
        XCTAssertEqual(worst("https://www.\u{2013}\u{221E}pple.com/account/verify"), .danger)
        XCTAssertEqual(worst("https://www.xn--pple-z86a79k.com/verify"), .danger, "the same name, already coded")
    }
    func testMixedAlphabetsAreDanger() { XCTAssertEqual(worst("https://www.\u{0430}pple.com"), .danger) }
    func testHonestNamesInOtherLanguagesStayCalm() {
        XCTAssertNotEqual(worst("https://例え.jp"), .danger)
        XCTAssertNotEqual(worst("https://bücher.de"), .danger)
        XCTAssertNotEqual(worst("https://हिन्दी.भारत"), .danger, "vowel signs are marks, not symbols")
    }
}
