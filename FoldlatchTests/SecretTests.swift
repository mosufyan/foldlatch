import CryptoKit
import XCTest
@testable import Foldlatch

final class SecretTests: XCTestCase {
    func testOneTimeCodesMatchThePublishedVectors() {
        let s = "1234567890", seeds: [(OneTimeCode.Hash, Int)] = [(.sha1, 20), (.sha256, 32), (.sha512, 64)]
        let want: [(Double, [String])] = [(59, ["94287082", "46119246", "90693936"]), (1111111109, ["07081804", "68084774", "25091201"]), (1111111111, ["14050471", "67062674", "99943326"]), (1234567890, ["89005924", "91819424", "93441116"]), (2000000000, ["69279037", "90698825", "38618901"]), (20000000000, ["65353130", "77737706", "47863826"])]
        for (t, codes) in want { for (n, (h, len)) in seeds.enumerated() { XCTAssertEqual(OneTimeCode(secret: Data(String(repeating: s, count: 7).prefix(len).utf8), hash: h, digits: 8).code(at: Date(timeIntervalSince1970: t)), codes[n]) } }
    }
    func testOneTimeCodeLinks() {
        let a = OneTimeCode("otpauth://totp/Site:me@x.org?secret=GEZDGNBVGY3TQOJQ&issuer=Site&algorithm=SHA256&digits=8&period=60")
        XCTAssertEqual(a, OneTimeCode(secret: Data("1234567890".utf8), hash: .sha256, digits: 8, period: 60))
        XCTAssertEqual(OneTimeCode("gezd gnbv-gy3t qojq"), OneTimeCode(secret: Data("1234567890".utf8)))
        for bad in ["", "otpauth://hotp/x?secret=GEZDGNBV", "otpauth://totp/x", "otpauth://totp/x?secret=GEZDGNBV&digits=99", "otpauth://totp/x?secret=GEZDGNBV&period=0", "not a key!"] { XCTAssertNil(OneTimeCode(bad), bad) }
    }
    func testGeneratorAndStrength() {
        for n in [8, 20, 64] { let p = PasswordMaker.make(.init(length: n)); XCTAssertEqual(p.count, n); XCTAssertNil(p.rangeOfCharacter(from: .init(charactersIn: "l1IO0o|"))); for set in [CharacterSet.lowercaseLetters, .uppercaseLetters, .decimalDigits, .init(charactersIn: "!@#$%^&*-_=+?")] { XCTAssertNotNil(p.rangeOfCharacter(from: set)) } }
        XCTAssertEqual(Set((0..<500).map { _ in PasswordMaker.make(.init()) }).count, 500)
        XCTAssertEqual(PasswordMaker.make(.init(memorable: true)).split(separator: "-").count, 5)
        for weak in ["", "password", "P@ssw0rd2024", "aaaaaaaaaaaaaaaa", "123456789012", "Summer2025!", "abcdefghijkl"] { XCTAssertEqual(PasswordStrength.of(weak), .weak, weak) }
        for _ in 0..<50 { XCTAssertEqual(PasswordStrength.of(PasswordMaker.make(.init())), .strong); XCTAssertGreaterThanOrEqual(PasswordStrength.of(PasswordMaker.make(.init(memorable: true))), .fair) }
    }
    func testChecks() {
        func login(_ p: String, _ url: String = "https://a.org") -> PrivateRecord { var r = PrivateRecord.blank(.login); r.set("Password", p); r.set("Website", url); return r }
        let good = PasswordMaker.make(.init()), a = login(good), b = login(good, "http://b.org"), c = login("qwerty"), d = login(PasswordMaker.make(.init()), "https://gist.github.com"); var e = login("qwerty"); e.archived = true; var f = PrivateRecord.blank(.apiKey); f.expires = .now.addingTimeInterval(86_400)
        let r = SecretCheck.run([a, b, c, d, e, f]).found
        XCTAssertEqual(r[.reused], [a.id, b.id]); XCTAssertEqual(r[.insecure], [b.id]); XCTAssertEqual(r[.weak], [c.id]); XCTAssertEqual(r[.noCode], [d.id]); XCTAssertEqual(r[.expiring], [f.id]); XCTAssertNil(r[.leaked])
        let all = SecretCheck.run([a, b, c, d, e, f]); XCTAssertEqual([all.good, all.total], [1, 4], "only d is fine: a and b share, c is weak; e is archived and f holds no password")
        XCTAssertEqual(all.score, 25); XCTAssertEqual(SecretCheck.run([d]).score, 100, "a missing two-step code is a suggestion, not a problem")
        XCTAssertEqual(SecretCheck.run([d], leaked: [d.id]).score, 0); XCTAssertNil(SecretCheck.run([f]).score, "nothing to score")
    }
    func testLeakCheckSendsOnlyFiveCharacters() async throws {
        let seen = Box()
        let fetch: LeakCheck.Fetch = { r in seen.add(r.url!.absoluteString); XCTAssertEqual(r.value(forHTTPHeaderField: "Add-Padding"), "true"); return (Data("0018A45C4D1DEF81644B54AB7F969B88D65:0\r\n1E4C9B93F3F0682250B6CF8331B7EE68FD8:3\r\n".utf8), 200) }
        let hit = try await LeakCheck.isLeaked("password", fetch: fetch), miss = try await LeakCheck.isLeaked("another", fetch: fetch)
        XCTAssertTrue(hit); XCTAssertFalse(miss); XCTAssertEqual(seen.all[0], "https://api.pwnedpasswords.com/range/5BAA6")
        do { _ = try await LeakCheck.isLeaked("x", fetch: { _ in (Data(), 503) }); XCTFail() } catch { XCTAssertEqual(error as? VaultError, .offline) }
    }
    final class Box: @unchecked Sendable { private let l = NSLock(); private var a: [String] = []; func add(_ s: String) { l.withLock { a.append(s) } }; var all: [String] { l.withLock { a } } }

    func testImports() throws {
        let chrome = try RecordImport.read(Data("\u{feff}name,url,username,password,note\r\nSite,https://s.org,me,\"p,\"\"w\nx\",hi\r\n,https://www.t.org/a,you,b,\r\n".utf8))
        XCTAssertEqual(chrome.map(\.title), ["Site", "t.org"]); XCTAssertEqual(chrome[0].value("Password"), "p,\"w\nx"); XCTAssertEqual(chrome[0].value("Notes"), "hi")
        let one = try RecordImport.read(Data("Title,Url,Username,Password,OTPAuth,Favorite,Archived,Tags,Notes\nA,a.org,u,p,otpauth://totp/x?secret=GEZDGNBV,true,false,work;home,n\n".utf8))[0]
        XCTAssertEqual(one.favorite, true); XCTAssertNil(one.archived); XCTAssertEqual(one.tags, ["work", "home"]); XCTAssertNotNil(OneTimeCode(one.value("One-time code")))
        let bit = try RecordImport.read(Data(#"{"encrypted":false,"folders":[{"id":"f","name":"Work"}],"items":[{"type":1,"name":"G","folderId":"f","favorite":true,"login":{"username":"u","password":"p","totp":"GEZDGNBV","uris":[{"uri":"https://g.org"},{"uri":"https://h.org"}]},"fields":[{"name":"PIN","value":"12","type":1}],"passwordHistory":[{"password":"old","lastUsedDate":"2024-01-01T00:00:00Z"}]},{"type":3,"name":"C","card":{"number":"4111","expMonth":"4","expYear":"2030","code":"9"}},{"type":2,"name":"N","notes":"hello"},{"type":5,"name":"K","sshKey":{"privateKey":"PK","publicKey":"PU"}}]}"#.utf8))
        XCTAssertEqual(bit.map(\.kind), [.login, .card, .note, .sshKey]); XCTAssertEqual(bit[0].tags, ["Work"]); XCTAssertEqual(bit[0].history?.first?.value, "old"); XCTAssertTrue(bit[0].fields.contains { $0.label == "PIN" && $0.secret }); XCTAssertEqual(bit[0].fields.filter { $0.label == "Website" }.count, 2); XCTAssertEqual(bit[1].value("Expires"), "4/2030")
        XCTAssertThrowsError(try RecordImport.read(Data(#"{"encrypted":true}"#.utf8))) { XCTAssertEqual($0 as? VaultError, .lockedExport) }
        for junk in [Data(), Data("a,b\n1,2".utf8), Data("{}".utf8), Data([0x50, 0x4b, 3, 4]), Data.random(500)] { XCTAssertThrowsError(try RecordImport.read(junk)) }
    }
    func testOnePasswordFile() throws {
        // A real deflated archive made with Python's zipfile.
        let z = Data(base64Encoded: "UEsDBBQAAAAIAIm5lF1Dv6ajBAAAAAIAAAARAAAAZXhwb3J0LmF0dHJpYnV0ZXOrrgUAUEsDBBQAAAAIAIm5lF1DzgM9IgEAAFkCAAALAAAAZXhwb3J0LmRhdGGNUEFOwzAQ/Eq1Z0qTIi49IkqFkLiBBCiHlb1NLBw7stdpUZW/Y5tQkdJD5cvOaDw7OwdAIWww7GE1+zhAj0H/zoqpHUeBTLV1Xy9BychAUZRwNQPPkU8YBaueErXF/tFI2ke2jND25HpFuwgPwIp1lq+TMjid5oa586vFgq6tqxPPWOetwFANEUtiVNpnB21rZR4UaTkGk+RVbZCVNckseHIG25ykRx3ytgDR5p+0Q+931smJtNvBUKXDSCTduGT7Z+HxBmtozqql2TmjqLPcJdlm/X6/eb57hWGo4stJTtssy+W0TSeaWGd2PF/gE5w2c0Fi4UiSYYV6GlVYIwg15Sz+c17CT8zjR9p3ypGf/mqt4eaN0EW0LG6K4na8sMrvG1BLAQIUAxQAAAAIAIm5lF1Dv6ajBAAAAAIAAAARAAAAAAAAAAAAAACAAQAAAABleHBvcnQuYXR0cmlidXRlc1BLAQIUAxQAAAAIAIm5lF1DzgM9IgEAAFkCAAALAAAAAAAAAAAAAACAATMAAABleHBvcnQuZGF0YVBLBQYAAAAAAgACAHgAAAB+AQAAAAA=")!, r = try RecordImport.read(z)
        XCTAssertEqual(r.map(\.kind), [.login, .apiKey]); XCTAssertEqual(r[0].value("Password"), "pw"); XCTAssertEqual(r[0].value("Website"), "https://e.org"); XCTAssertNotNil(OneTimeCode(r[0].value("One-time code"))); XCTAssertEqual(r[0].tags, ["t"]); XCTAssertEqual(r[1].archived, true); XCTAssertTrue(r[1].fields.contains { $0.label == "Credential" && $0.secret && $0.value == "sk-1" }); XCTAssertEqual(r[1].value("Expires"), "05/2030")
        for n in stride(from: 0, to: z.count, by: 7) { _ = try? RecordImport.read(z.prefix(n)); var b = z; b[n] ^= 0xff; _ = try? RecordImport.read(b) } // must not crash
    }
    func testRecordHistorySearchAndOldFormat() throws {
        var a = PrivateRecord.blank(.login); a.title = "Bank"; a.set("Password", "one"); var b = a; b.set("Password", "two"); b.set("Username", "zed")
        let c = b.remembering(a); XCTAssertEqual(c.history?.map(\.value), ["one"]); XCTAssertEqual(c.remembering(c).history?.count, 1)
        XCTAssertTrue(c.matches(["bank", "zed"])); XCTAssertFalse(c.matches(["two"]))
        let old = Data(#"{"id":"\#(UUID().uuidString)","kind":"login","title":"T","fields":[{"id":"\#(UUID().uuidString)","label":"Password","value":"v","secret":true}],"updatedAt":0}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(PrivateRecord.self, from: old).value("Password"), "v")
        XCTAssertEqual(PrivateRecord.host("https://www.Example.com/login"), "example.com"); XCTAssertNil(PrivateRecord.host("hello"))
    }
    /// The same numbers come out of the browser page's code (server/test), so either side changing breaks a test.
    func testLinkKeysAndPartsMatchTheBrowser() async throws {
        let id = "AAECAwQFBgcICQoLDA0ODw", secret = Data(0..<32)
        let k = try LinkShare.keys(secret: secret, id: id, password: ""), p = try LinkShare.keys(secret: secret, id: id, password: "blue kettle")
        XCTAssertEqual(k.access, "eLdzrgoX4VsavAKej616Q-LMExPK_fXK0H4d4k2lL7M"); XCTAssertEqual(p.access, k.access); XCTAssertEqual(k.commit.base64URL, "2CLvqRafvsjFXgf8X0UwtP1WXEzcUAmtcDIp_9K2FCw") // gitleaks:allow (expected output for fixed test bytes 0-31)
        XCTAssertEqual(try LinkShare.seal(Data("hello".utf8), 1, of: 3, id: id, key: k.content).base64URL, "fL87-YosL1IlF4UhO4IbRUvEpz1S")
        XCTAssertEqual(try LinkShare.seal(Data("hello".utf8), 1, of: 3, id: id, key: p.content).base64URL, "HvAoDXJSBjQZV6TudFyEs0L5a-B1")
        let u = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), d = Data.random(LinkShare.partSize * 2 + 5); try d.write(to: u); defer { try? FileManager.default.removeItem(at: u) }
        let pay = try LinkShare.Payload(.init(from: "", files: [.init(name: "a", type: "b", size: d.count)], records: []), files: [u]), all = Parts()
        try await pay.forEachPart { n, x in XCTAssertEqual(n, all.count); all.count += 1; all.data += x }
        XCTAssertEqual(all.count, 3); XCTAssertEqual(all.data.prefix(pay.length), pay.head + d); XCTAssertEqual(all.data.count, pay.total); XCTAssertTrue(all.data.dropFirst(pay.length).allSatisfy { $0 == 0 })
        for n in [1, 4096, 5000, 70_000, 1 << 20, 99_999_999] { let q = Padding.size(n); XCTAssertGreaterThanOrEqual(q, n); if n > 65_536 { XCTAssertLessThan(Double(q), Double(n) * 1.12) } }
    }
    final class Parts: @unchecked Sendable { var data = Data(), count = 0 }
    func testLinksNeedAPasswordThatIsHardToGuess() {
        XCTAssertNil(LinkShare.weakness(of: "", records: false), "photos may go without one, after a warning")
        XCTAssertEqual(LinkShare.weakness(of: "", records: true), .missing, "passwords and cards may not")
        for p in ["password", "Password1!", "12345678", "aaaaaaaaaaaa", "qwerty2026", "short"] { for r in [true, false] { XCTAssertEqual(LinkShare.weakness(of: p, records: r), .guessable, p) } }
        for _ in 0..<200 { let p = PasswordMaker.make(.init(memorable: true, words: 4)); XCTAssertNil(LinkShare.weakness(of: p, records: true), p) }
        XCTAssertNil(LinkShare.weakness(of: "maple river 4471", records: true)); XCTAssertNil(LinkShare.weakness(of: "नमस्ते दुनिया सुरक्षित ४४७१", records: true))
    }
    /// Refused before anything is prepared or sent, whatever the screen allows.
    @MainActor func testARecordNeverLeavesByLinkWithoutAPassword() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString); defer { try? FileManager.default.removeItem(at: root) }
        let id = try Identity(), m = KeyManager(root: root, iterations: 1000), (s, _) = try m.create(pin: "135790", inboxPublicKey: id.agreement().publicKey.rawRepresentation), store = try VaultStore(root: m.root, session: s, identity: id); var r = PrivateRecord.blank(.login); r.set("Password", "p")
        for p in ["", "password"] {
            do { _ = try await LinkShare.create(items: [], records: [r], options: .init(people: ["ben@example.com"], lifetime: 3600, password: p), in: store, server: URL(string: "http://127.0.0.1:9")!); XCTFail("made a link") } catch { XCTAssertEqual(error as? VaultError, .weakLinkPassword) }
        }
        XCTAssertTrue((store.index.links ?? []).isEmpty)
    }
    func testSharedCardsLeaveOutCodeSetup() { var r = PrivateRecord.blank(.login); r.set("Password", "p"); r.set("One-time code", "GEZDGNBV"); XCTAssertEqual(LinkShare.card(r).fields.map(\.name), ["Password"]) }
    func testCardsAndAccounts() {
        for (n, w) in [("4111 1111 1111 1111", "Visa"), ("5555555555554444", "Mastercard"), ("2223003122003222", "Mastercard"), ("378282246310005", "American Express"), ("6011111111111117", "Discover"), ("3530111333300000", "JCB")] { XCTAssertTrue(PaymentTools.isCard(n), n); XCTAssertEqual(PaymentTools.network(n), w) }
        for n in ["4111 1111 1111 1112", "", "0000000000000000", "411111"] { XCTAssertFalse(PaymentTools.isCard(n), n) }
        XCTAssertEqual(PaymentTools.grouped("378282246310005"), "3782 822463 10005"); XCTAssertEqual(PaymentTools.grouped("4111111111111111"), "4111 1111 1111 1111")
        XCTAssertEqual(PaymentTools.masked("4111 1111 1111 1234"), "•••• 1234"); XCTAssertEqual(PaymentTools.masked("12345"), "••••"); XCTAssertEqual(PaymentTools.masked(""), "")
        XCTAssertTrue(PaymentTools.isIBAN("GB82 WEST 1234 5698 7654 32")); XCTAssertTrue(PaymentTools.isIBAN("DE89370400440532013000")); XCTAssertFalse(PaymentTools.isIBAN("GB82 WEST 1234 5698 7654 33")); XCTAssertFalse(PaymentTools.isIBAN("é"))
        let april = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: PaymentTools.expiry("04/28")!); XCTAssertEqual([april.year, april.month], [2028, 4]); for e in ["4/2028", "0428", "04-28"] { XCTAssertEqual(PaymentTools.expiry(e), PaymentTools.expiry("04/28")) }; for e in ["", "13/28", "00/28", "hello", "4"] { XCTAssertNil(PaymentTools.expiry(e)) }
        let r = PaymentTools.read("BANK\n4111 1111 1111 1111\nVALID THRU 04/28"); XCTAssertEqual(r.number, "4111111111111111"); XCTAssertEqual(r.expiry, "04/28"); XCTAssertNil(PaymentTools.read("Call 0800 123 456 7890").number)
        var c = PrivateRecord.blank(.card); c.set("Number", "4111111111111111"); c.set("PIN", "1234"); c.set("Security code", "999"); XCTAssertEqual(LinkShare.card(c).fields.map(\.name), ["Number"]); XCTAssertFalse(c.matches(["4111"]))
    }
}
