import PDFKit
import LocalAuthentication
import ImageIO
import UIKit
import CryptoKit
import XCTest
@testable import Foldlatch

final class HardeningTests: XCTestCase {
    var root: URL!
    override func setUpWithError() throws { root = URL.cachesDirectory.appending(path: "h-\(UUID().uuidString)"); try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }
    func manager() -> KeyManager { KeyManager(root: root, iterations: 1000) }

    func testEveryGuessNeedsTheDeviceKey() throws {
        let a = try DeviceBinding.create(target: 0), pin = Data("135790".utf8), g = try a.guess(pin)
        XCTAssertEqual(g, try a.guess(pin)); XCTAssertNotEqual(g, try a.guess(Data("135791".utf8))); XCTAssertNotEqual(DeviceBinding.point(pin, 0).rawRepresentation, DeviceBinding.point(pin, 1).rawRepresentation)
        let b = try DeviceBinding.create(target: 0); XCTAssertNotEqual(g, try b.guess(pin)) // another key, another answer
        let slow = try DeviceBinding.create(target: 0.1); XCTAssertGreaterThanOrEqual(slow.rounds, DeviceBinding.minimumRounds)
    }
    func testWeakenedHeadersAreRefused() throws {
        let m = manager(); _ = try m.create(pin: "135790", inboxPublicKey: Data()); let u = root.appending(path: "header.json"), good = try String(contentsOf: u, encoding: .utf8)
        try good.replacingOccurrences(of: "\"iterations\":1000", with: "\"iterations\":1").write(to: u, atomically: true, encoding: .utf8); XCTAssertThrowsError(try m.unlock(pin: "135790")) { XCTAssertEqual($0 as? VaultError, .damaged) }
        try good.replacingOccurrences(of: "\"rounds\":\\d+", with: "\"rounds\":0", options: .regularExpression).write(to: u, atomically: true, encoding: .utf8); XCTAssertThrowsError(try m.unlock(pin: "135790")) { XCTAssertEqual($0 as? VaultError, .damaged) }
        try good.write(to: u, atomically: true, encoding: .utf8); XCTAssertNoThrow(try m.unlock(pin: "135790"))
    }
    func testOlderWrongPINCountsStillRead() throws {
        let old = try JSONDecoder().decode(Lockout.self, from: Data(#"{"failures":3,"stamp":12.5}"#.utf8))
        XCTAssertEqual(old.failures, 3); XCTAssertNil(old.strikes, "a count saved before strikes existed must still load, or no PIN could be checked")
        var l = Lockout(); l.strikes = 2; XCTAssertEqual(try JSONDecoder().decode(Lockout.self, from: JSONEncoder().encode(l)).strikes, 2)
    }
    func testErasePIN() throws {
        let m = manager(), (s, _) = try m.create(pin: "135790", inboxPublicKey: Data()), d = try m.createDecoy(pin: "246813"), u = root.appending(path: "header.json")
        func sizes() throws -> [Int] { try m.header().slots.map(\.count) }
        let before = try sizes(); XCTAssertEqual(before.count, 3, "three slots from the start"); XCTAssertEqual(Set(before).count, 1, "all the same size")
        XCTAssertThrowsError(try m.createErase(pin: "135790")) { XCTAssertEqual($0 as? VaultError, .pinUnavailable) }; XCTAssertThrowsError(try m.createErase(pin: "246813"))
        try m.createErase(pin: "975310"); XCTAssertEqual(try sizes(), before, "setting it changes nothing anyone can measure")
        XCTAssertThrowsError(try m.unlock(pin: "975310", erasing: true)) { XCTAssertEqual($0 as? VaultError, .eraseRequested) }
        XCTAssertThrowsError(try m.unlock(pin: "975310")) { XCTAssertEqual($0 as? VaultError, .wrongPIN, "away from the lock screen it's only a wrong PIN") }
        XCTAssertEqual(try m.unlock(pin: "135790", erasing: true).vaultID, s.vaultID); XCTAssertEqual(try m.unlock(pin: "246813", erasing: true).vaultID, d.vaultID)
        XCTAssertThrowsError(try m.changePIN(for: s, to: "975310")) { XCTAssertEqual($0 as? VaultError, .pinUnavailable) }; XCTAssertThrowsError(try m.createDecoy(pin: "975310"))
        try m.removeErase(); XCTAssertThrowsError(try m.unlock(pin: "975310", erasing: true)) { XCTAssertEqual($0 as? VaultError, .wrongPIN) }
        // A header written before the third slot existed still opens, and gains it on the next save.
        var h = try m.header(); h.slots.removeLast(); try JSONEncoder().encode(h).write(to: u)
        XCTAssertEqual(try m.unlock(pin: "135790").vaultID, s.vaultID); try m.createErase(pin: "975310"); XCTAssertEqual(try sizes().count, 3)
        XCTAssertThrowsError(try m.unlock(pin: "975310", erasing: true)) { XCTAssertEqual($0 as? VaultError, .eraseRequested) }
        m.destroy(); XCTAssertFalse(m.exists); XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
    }
    func testPINAndFaceTogether() throws {
        let m = manager(), (s, key) = try m.create(pin: "135790", inboxPublicKey: Data()), face = Data.random(32); let d = try m.createDecoy(pin: "246813")
        try m.changePIN(for: s, to: "135790", face: face); XCTAssertTrue(m.needsFace)
        XCTAssertEqual(try m.unlock(pin: "135790", face: face).vaultID, s.vaultID)
        for (p, f) in [("135790", nil), ("135790", Data.random(32)), ("999999", face)] as [(String, Data?)] { XCTAssertThrowsError(try m.unlock(pin: p, face: f)) { XCTAssertEqual($0 as? VaultError, .wrongPIN) } }
        for f in [nil, face, Data.random(32)] { XCTAssertEqual(try m.unlock(pin: "246813", face: f).vaultID, d.vaultID) } // the decoy opens whatever the face says
        XCTAssertThrowsError(try m.changePIN(for: d, to: "135790", face: face)) { XCTAssertEqual($0 as? VaultError, .pinUnavailable) }
        let r = try m.unlock(recovery: key); try m.changePIN(for: r, to: "777123"); XCTAssertFalse(m.needsFace); XCTAssertEqual(try m.unlock(pin: "777123").vaultID, s.vaultID)
    }
    func testSealedDataNamesItsKey() throws {
        let k = SymmetricKey(size: .bits256), aad = Data("a".utf8), box = try Seal.seal(Data("x".utf8), k, aad: aad); XCTAssertEqual(try Seal.open(box, k, aad: aad), Data("x".utf8))
        for i in 0..<box.count { var b = box; b[i] ^= 1; XCTAssertThrowsError(try Seal.open(b, k, aad: aad)) }
        XCTAssertThrowsError(try Seal.open(box, k, aad: Data("b".utf8))); XCTAssertThrowsError(try Seal.open(box, SymmetricKey(size: .bits256), aad: aad)); XCTAssertThrowsError(try Seal.open(Data(), k, aad: aad))
    }
    func testBothSignaturesAreNeeded() throws {
        let me = try Identity(), eve = try Identity(), c = try me.card(name: "A"), body = Data("hello".utf8), x = Data("ctx".utf8), s = try me.sign(body, x), e = try eve.sign(body, x), n = HybridSignature.classicSize
        XCTAssertTrue(c.signed(body, s, x)); XCTAssertFalse(c.signed(body + body, s, x)); XCTAssertFalse(c.signed(body, s, Data("other".utf8)))
        XCTAssertFalse(c.signed(body, e.prefix(n) + s.dropFirst(n), x)); XCTAssertFalse(c.signed(body, s.prefix(n) + e.dropFirst(n), x)); XCTAssertFalse(c.signed(body, s.prefix(n), x)); XCTAssertFalse(c.signed(body, Data(), x))
        // A card mixing two people's keys is a different card, with a different safety number.
        let mixed = ContactCard(name: "A", agreementKey: c.agreementKey, signingKey: c.signingKey, classicKey: try eve.card(name: "").classicKey); XCTAssertNotEqual(mixed.id, c.id); XCTAssertNotEqual(mixed.safetyNumber, c.safetyNumber)
    }
    func testSizesAreHidden() throws {
        let key = SymmetricKey(size: .bits256)
        func disk(_ n: Int) throws -> Int { let u = root.appending(path: UUID().uuidString), id = UUID(), d = Data.random(n); try BlobCipher.encrypt(d, to: u, id: id, key: key); let r = try BlobReader(url: u, id: id, key: key); XCTAssertEqual(r.length, n); XCTAssertEqual(try r.readAll(), d); return try u.fileSize() }
        XCTAssertEqual(try disk(1), try disk(4000)); XCTAssertEqual(try disk(200_000), try disk(200_100)); XCTAssertEqual(try disk(BlobCipher.chunkSize * 3 + 5), try disk(BlobCipher.chunkSize * 3 + 900))
        for n in [0, 1, 4088, 4089, 70_000] { let d = Data.random(n); XCTAssertEqual(try Padding.unwrap(Padding.wrap(d)), d) }
        var b = Padding.wrap(Data([1])); b[b.count - 1] = 1; XCTAssertThrowsError(try Padding.unwrap(b)); XCTAssertThrowsError(try Padding.unwrap(Data(repeating: 255, count: 40)))
    }
    func testHiddenCharactersAreRemovedFromNames() {
        XCTAssertEqual("Ana\u{202E}gpj.exe\u{E0041}\u{200B}\n".plain(60), "Anagpj.exe"); XCTAssertEqual("Zoë 日本 👩‍👩‍👧".plain(60), "Zoë 日本 👩‍👩‍👧"); XCTAssertEqual(String(repeating: "a", count: 99).plain(10).count, 10)
    }
    func testAutoFillMatchesOnlyTheExactSite() throws {
        func l(_ h: String) -> AutoFillBox.Login { .init(id: UUID(), title: h, hosts: [h], username: "u", password: "p", code: nil) }
        let all = [l("example.com"), l("accounts.example.com"), .init(id: UUID(), title: "none", hosts: [], username: "", password: "p", code: nil)]
        for ok in ["example.com", "https://www.example.com/login?x=1", "https://EXAMPLE.com:443"] { XCTAssertEqual(AutoFillBox.matches(all, asking: [ok]).map(\.title), ["example.com"], ok) }
        for bad in [[], [""], [" "], ["about:srcdoc"], ["null"], ["com"], ["http://example.com"], ["https://evil-example.com"], ["https://example.com.evil.org"], ["https://evil.org/example.com"], ["https://example.com@evil.org"], ["https://sub.example.com"], ["https://example.com."], ["data:text/html,example.com"], ["ex\u{0430}mple.com"]] { XCTAssertTrue(AutoFillBox.matches(all, asking: bad).isEmpty, "\(bad)") }
    }
    func testAutoFillCopyHoldsOnlyAllowedLogins() throws {
        var a = PrivateRecord.blank(.login); a.title = "A"; a.set("Website", "https://a.org"); a.set("Password", "p"); var b = a; b.autofill = false; var c = a; c.archived = true; var d = PrivateRecord.blank(.apiKey); d.set("API key", "sk")
        let l = VaultStore.logins([a, b, c, d]); XCTAssertEqual(l.map(\.id), [a.id]); let k = Data.random(32), box = try AutoFillBox.seal(l, k); XCTAssertEqual(try AutoFillBox.open(box, k), l); XCTAssertThrowsError(try AutoFillBox.open(box, Data.random(32)))
    }
    func testSuggestedPasswordsFollowTheSitesRules() {
        for (rules, n) in [(nil, 20), ("minlength: 30; maxlength: 40; required: lower; required: upper; required: digit; required: [-_;]; max-consecutive: 1;", 30), ("maxlength: 8; required: digit", 8), ("minlength: 6; maxlength: 6; required: lower; required: upper; required: digit; required: special", 6), ("nonsense", 20), ("minlength: 99999999999999999999; required: []", 20), ("minlength: 9999; maxlength: -4; allowed: lower", 128)] as [(String?, Int)] {
            for _ in 0..<40 { let s = PasswordRules.make(rules), p = PasswordRules.parse(rules ?? ""); XCTAssertEqual(s.count, n, rules ?? "none"); XCTAssertTrue(PasswordRules.fits(s, p), "\(rules ?? "") \(s)"); let ok = p.required.reduce(p.allowed) { $0.union($1) }; if !ok.isEmpty { XCTAssertTrue(s.allSatisfy(ok.contains)) } }
        }
        XCTAssertEqual(PasswordRules.parse("required: [a;b]; allowed: digit").required, [["a", ";", "b"]]); XCTAssertEqual(Set((0..<200).map { _ in PasswordRules.make(nil) }).count, 200)
    }
    func testLoginsSavedFromOtherAppsNeverOverwriteSilently() {
        func s(_ u: String, _ p: String, _ session: String = "1", pending: Bool = false, updates: UUID? = nil, host: String = "a.org") -> AutoFillBox.Saved { .init(host: host, username: u, password: p, title: nil, session: session, pending: pending, updates: updates) }
        var old = PrivateRecord.blank(.login); old.title = "A"; old.set("Website", "https://www.a.org/x"); old.set("Username", "ana"); old.set("Password", "old")
        let added = VaultStore.merging([old], [s("ana", "new")]); XCTAssertEqual(added.count, 2); XCTAssertEqual(added[0].value("Password"), "old")
        let up = VaultStore.merging([old], [s("ana", "new", updates: old.id)]); XCTAssertEqual(up.count, 1); XCTAssertEqual(up[0].value("Password"), "new"); XCTAssertEqual(up[0].history?.first?.value, "old")
        XCTAssertEqual(VaultStore.merging([old], [s("ana", "new", updates: old.id, host: "evil.org")])[0].value("Password"), "old") // another site can't update it
        XCTAssertEqual(VaultStore.merging([old], [s("ana", "old")]), [old])
        let both = VaultStore.merging([], [s("", "pw", pending: true), s("ana", "pw")]); XCTAssertEqual(both.map { $0.value("Username") }, ["ana"])
        let first = VaultStore.merging([], [s("", "pw", pending: true)]); XCTAssertEqual(first.count, 1); XCTAssertFalse(first[0].value("Notes").isEmpty)
        let later = VaultStore.merging(first, [s("ana", "pw")]); XCTAssertEqual(later.count, 1); XCTAssertEqual(later[0].value("Username"), "ana"); XCTAssertEqual(later[0].value("Notes"), "")
    }
    func testCodeSetupLinks() {
        let c = CodeSetup("otpauth://totp/GitHub:ana%40a.org?secret=GEZDGNBVGY3TQOJQ&issuer=GitHub")!; XCTAssertEqual([c.issuer, c.account], ["GitHub", "ana@a.org"])
        XCTAssertEqual(CodeSetup("apple-otpauth://totp/ana?secret=GEZDGNBVGY3TQOJQ")?.account, "ana"); XCTAssertEqual(CodeSetup("GEZD GNBV GY3T QOJQ")?.issuer, "") // gitleaks:allow (standard sample 2-step secret)
        for bad in ["", "otpauth://hotp/x?secret=GEZDGNBVGY3TQOJQ", "otpauth://totp/x", "https://a.org", "otpauth://totp/x?secret=GEZDGNBVGY3TQOJQ&digits=99", String(repeating: "A", count: 3000)] { XCTAssertNil(CodeSetup(bad), String(bad.prefix(40))) } // gitleaks:allow (standard sample 2-step secret)
    }
    // MARK: Safety tools
    func testLinkCheckFindsTheTricks() {
        func worst(_ s: String) -> Finding.Level? { CodeCheck(s).worst }
        for bad in ["https://dhl-redelivery.com", "https://paypalsecurelogin.com", "https://paypal.com.co.evil.top/x", "https://paypa1.com/login", "https://p\u{0430}ypal.com", "https://xn--pypal-4ve.com", "https://paypal.com.secure-login.top/x", "https://paypal.com@evil.org", "https://192.168.4.4/pay", "https://0x7f000001/", "https://secure-paypal-login.com", "https://a.org/x.mobileconfig", "https://rnicrosoft.com", "https://a.org/\u{202E}gpj.exe", "javascript:alert(1)", "itms-services://?action=download-manifest&url=https://a.org/m.plist"] { XCTAssertEqual(worst(bad), .danger, bad) }
        for care in ["https://paypal.co", "https://coinbase.io", "https://chase.tk", "https://sites.google.com/view/paypal-login", "https://l.ead.me/x", "https://bit.ly/abc", "http://example.org", "https://me.github.io/bank", "https://a.org/?next=https://b.org/x", "https://a.org:8443", "https://paypall.com"] { XCTAssertEqual(worst(care), .caution, care) }
        for fine in ["https://www.amazon.com.au", "https://www.google.com.br/maps", "https://www.ebay.com.au", "https://www.amazon.de", "https://example.org/app.js", "https://www.paypal.com/signin", "https://www.amazon.co.uk/dp/1", "https://en.wikipedia.org/wiki/QR_code", "https://m\u{00FC}nchen.de", "https://accounts.google.com/login", "https://www.bbc.co.uk/news", "example.org"] { XCTAssertTrue((worst(fine) ?? .note) < .caution, "\(fine): \(CodeCheck(fine).findings.map(\.text))") }
        XCTAssertEqual(LinkCheck.site("a.b.example.co.uk"), "example.co.uk"); XCTAssertEqual(LinkCheck.site("x.me.github.io"), "me.github.io"); XCTAssertEqual(LinkCheck.shownLetters("xn--mnchen-3ya.de"), "m\u{00FC}nchen.de")
        for u in ["localhost", "10.0.0.1", "[::1]", "printer.local", "router", "2130706433", "169.254.169.254"] { XCTAssertTrue(LinkCheck.isPrivate(u), u) }; XCTAssertFalse(LinkCheck.isPrivate("example.org"))
        XCTAssertTrue(LinkCheck.isPersonal(URL(string: "https://a.org/reset?t=1")!)); XCTAssertFalse(LinkCheck.isPersonal(URL(string: "https://bit.ly/3xYz")!))
    }
    func testFollowingStopsWhereItShould() async throws {
        func go(_ map: [String: String], _ start: String) async throws -> LinkCheck.Trail {
            try await LinkCheck.follow(URL(string: start)!) { r in
                XCTAssertNil(r.value(forHTTPHeaderField: "Cookie")); XCTAssertEqual(r.url?.scheme, "https"); let u = r.url!.absoluteString
                if let to = map[u] { return (HTTPURLResponse(url: r.url!, statusCode: 302, httpVersion: nil, headerFields: ["Location": to])!, Data()) }
                return (HTTPURLResponse(url: r.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data("<html><TITLE>\u{202E}Shop &amp; more</title>".utf8))
            }
        }
        let t = try await go(["https://bit.ly/a": "https://b.org/x", "https://b.org/x": "/y"], "https://bit.ly/a"); XCTAssertEqual(t.stops.map(\.absoluteString), ["https://bit.ly/a", "https://b.org/x", "https://b.org/y"]); XCTAssertEqual(t.title, "Shop & more"); XCTAssertNil(t.ended)
        for inside in ["http://192.168.1.1/admin", "http://localhost:80/", "http://router.local/"] { let t = try await go(["https://a.org/": inside], "https://a.org/"); XCTAssertNotNil(t.ended); XCTAssertNil(t.title) }
        let loop = try await go(["https://a.org/": "https://a.org/"], "https://a.org/"); XCTAssertNotNil(loop.ended); XCTAssertLessThan(loop.stops.count, 13)
        let app = try await go(["https://a.org/": "whatsapp://send"], "https://a.org/"); XCTAssertNotNil(app.ended)
    }
    func testCodesSayWhatTheyDo() {
        let upi = CodeCheck("upi://pay?pa=shop@bank&pn=Good%20Shop&am=500&cu=INR"); XCTAssertEqual(upi.facts.first?.1, "shop@bank"); XCTAssertEqual(upi.worst, .caution); XCTAssertEqual(CodeCheck("upi://mandate?pa=a@b").worst, .danger)
        let body = "00020101021153037025802SG5904Cafe6009Singapore6304"; var crc: UInt16 = 0xFFFF; for b in body.utf8 { crc ^= UInt16(b) << 8; for _ in 0..<8 { crc = crc & 0x8000 != 0 ? crc << 1 ^ 0x1021 : crc << 1 } }
        let shop = CodeCheck(body + String(format: "%04X", crc)); XCTAssertEqual(shop.facts.first?.1, "Cafe"); XCTAssertEqual(shop.worst, .caution); XCTAssertEqual(CodeCheck(body + "0000").worst, .danger)
        XCTAssertTrue(CodeCheck.checksum("00020101021229300012D156000000000510A93FO3230Q31280012D15600000001030812345678520441115802CN5914BEST TRANSPORT6007BEIJING64200002ZH0104最佳运输0202北京540523.7253031565502016233030412340603***0708A60086670902ME91320016A0112233449988770708123456786304A13A")) // the EMVCo specification's own example
        XCTAssertEqual(CodeCheck("WIFI:T:WPA;S:my\\;home;P:a\\\\b;;").facts.prefix(2).map(\.1), ["my;home", "a\\b"])
        for bad in ["tel:**21*5551234%23", "tg://login?token=x", "sgnl://linkdevice?uuid=1", "FIDO:/123", "bitcoin:1A?amount=1"] { XCTAssertEqual(CodeCheck(bad).worst, .danger, bad) }
        XCTAssertEqual(CodeCheck("BCD\n002\n1\nSCT\n\nRed Cross\nDE89370400440532013000\nEUR1").facts.map(\.1), ["Red Cross", "DE89370400440532013000", "EUR1"])
        for odd in ["", "000201", "0002019999", "WIFI:", "upi:", "tel:", "BCD\n", ":", "https://", "smsto:", String(repeating: "9", count: 5000)] { _ = CodeCheck(odd) }
    }
    func testMessageCheck() {
        XCTAssertEqual(MessageCheck.findings("Your bank account will be suspended. Share the OTP immediately").first?.level, .danger)
        for bad in ["Please buy gift cards and send me the numbers", "Install AnyDesk so our engineer can help", "Move your money to a safe account and don't tell anyone", "Enter your 12-word recovery phrase"] { XCTAssertEqual(MessageCheck.findings(bad).first?.level, .danger, bad) }
        for care in ["Hi mum, this is my new number", "Your parcel is held, pay the redelivery fee", "Earn $300 a day, part-time job"] { XCTAssertFalse(MessageCheck.findings(care).isEmpty, care) }
        for fine in ["See you at 7 for dinner?", "The meeting moved to Tuesday, slides attached", "Happy birthday! Lunch on Sunday?"] { XCTAssertTrue(MessageCheck.findings(fine).isEmpty, fine) }
        XCTAssertEqual(MessageCheck.links("go to bit.ly/x or https://a.org now, mail me@a.org").count, 2)
    }
    func testBigChangesWaitAnHour() {
        var s = SlowDown(); XCTAssertEqual(s.state(at: 100), .idle); s.ask(at: 100); XCTAssertEqual(s.state(at: 100), .waiting(3600)); XCTAssertEqual(s.state(at: 3699), .waiting(1)); XCTAssertEqual(s.state(at: 3700), .open(1800)); XCTAssertEqual(s.state(at: 5500), .idle)
        XCTAssertEqual(s.state(at: 5), .waiting(3600)); s.rebase(at: 5); XCTAssertEqual(s.state(at: 3604), .waiting(1)) // a restart begins the hour again
    }
    func testTurningOverHidesButHoldingOverheadDoesNot() {
        func run(_ z: [Double]) -> Int? { var f = FlipDetector(); return z.enumerated().first { f.turned(z: $0.element, at: Double($0.offset) * 0.1) }?.offset }
        XCTAssertNotNil(run([-0.8, -0.8, -0.2, 0.4, 0.85])); XCTAssertNil(run(Array(repeating: 0.86, count: 200))); XCTAssertNil(run([-0.8] + Array(repeating: 0.5, count: 30) + Array(repeating: 0.85, count: 50))); XCTAssertNotNil(run(Array(repeating: 0.99, count: 30))); XCTAssertNil(run([-0.9, -0.5, 0.2, 0.6, -0.3]))
    }
    func testCoverPage() {
        for t in Cover.Topic.allCases { let u = Cover(topic: t).url; XCTAssertEqual(u?.scheme, "https", t.rawValue); XCTAssertEqual(u?.host(), "www.google.com") }
        XCTAssertEqual(Cover(topic: .search, text: "a&b=c", engine: .duck).url?.absoluteString, "https://duckduckgo.com/?q=a%26b%3Dc"); XCTAssertEqual(Cover(topic: .page, text: "bbc.co.uk").url?.absoluteString, "https://bbc.co.uk"); XCTAssertEqual(Cover(topic: .page, text: "http://a.org").url?.host(), "www.google.com")
    }
    func testGoogleAuthenticatorTransfer() {
        func f(_ n: UInt8, _ d: [UInt8]) -> [UInt8] { [n << 3 | 2, UInt8(d.count)] + d }; func v(_ n: UInt8, _ x: UInt8) -> [UInt8] { [n << 3, x] }
        let secret = Array("Hello!\u{1}\u{2}\u{3}\u{4}".utf8), one = f(1, secret) + f(2, Array("ana@a.org".utf8)) + f(3, Array("Shop".utf8)) + v(4, 1) + v(5, 1) + v(6, 2), hotp = f(1, secret) + v(6, 1)
        func link(_ b: [UInt8]) -> String { var c = URLComponents(string: "otpauth-migration://offline")!; c.queryItems = [.init(name: "data", value: Data(b).base64EncodedString())]; return c.string! }
        let r = CodeMigration.read(link(f(1, one) + f(1, hotp) + v(2, 1))); XCTAssertEqual(r?.count, 1); XCTAssertEqual(r?.first?.issuer, "Shop"); XCTAssertEqual(r?.first?.account, "ana@a.org"); XCTAssertEqual(r?.first?.code.secret, Data(secret))
        XCTAssertNil(CodeMigration.read(link([10, 200, 1]))); XCTAssertNil(CodeMigration.read("https://a.org")); XCTAssertNil(CodeMigration.read(link([255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255])))
    }
    func testCleanPhotoCarriesNoPlace() throws {
        let img = UIGraphicsImageRenderer(size: .init(width: 40, height: 30)).image { $0.fill(.init(x: 0, y: 0, width: 40, height: 30)) }.cgImage!, out = NSMutableData()
        let d = CGImageDestinationCreateWithData(out, "public.jpeg" as CFString, 1, nil)!; CGImageDestinationAddImage(d, img, [kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 51.5, kCGImagePropertyGPSLatitudeRef: "N", kCGImagePropertyGPSLongitude: 0.12, kCGImagePropertyGPSLongitudeRef: "W"], kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Acme"]] as CFDictionary); CGImageDestinationFinalize(d)
        XCTAssertTrue(PhotoDetails.read(out as Data).contains { $0.0 == "Exact place" }); let c = try XCTUnwrap(PhotoDetails.clean(out as Data)); XCTAssertTrue(PhotoDetails.read(c).isEmpty, "\(PhotoDetails.read(c))")
    }
    // MARK: Found by review
    func testHostileCodesDoNotCrashOrSlipBy() async throws {
        for odd in ["https://xn--99999999a.com", "see https://xn--99999999a.com now", "https://xn--zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz.com", "https://xn--.com"] { _ = CodeCheck(odd).worst; _ = MessageCheck.links(odd).flatMap { LinkCheck.findings($0) } }
        XCTAssertEqual(CodeCheck("BCD\r\n002\r\n1\r\nSCT\r\n\r\nRed Cross\r\nDE89370400440532013000\r\nEUR1").title, "Bank transfer")
        for hidden in ["BEGIN:VCARD\r\nFN:Ana\r\nURL:https://paypa1.com/login\r\nEND:VCARD", "Pay here https://paypal-login.com", "BEGIN:VEVENT\nSUMMARY:Prize\nDESCRIPTION:claim at https://paypal-login.com\nEND:VEVENT"] { let c = CodeCheck(hidden); XCTAssertEqual(c.worst, .danger, hidden); XCTAssertNotNil(c.url) }
        for honest in ["123456 is your verification code. Do not share this code with anyone.", "We will never ask you to share your PIN."] { XCTAssertNotEqual(MessageCheck.findings(honest).first?.level, .danger, honest) }
        XCTAssertEqual(MessageCheck.findings("Do not wait, send the code now").first?.level, .danger)
        let page = Data(String(repeating: "<title>", count: 9000).utf8), t = Date.now; _ = try await LinkCheck.follow(URL(string: "https://a.org")!) { r in (HTTPURLResponse(url: r.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, page) }; XCTAssertLessThan(Date.now.timeIntervalSince(t), 1)
    }
    func testSavingALoginKeepsTheOwnersNotes() {
        var r = PrivateRecord.blank(.login); r.set("Website", "https://a.org"); r.set("Password", "pw"); r.set("Notes", "safe is behind the clock")
        let s = AutoFillBox.Saved(host: "a.org", username: "ana", password: "pw", title: nil, session: "1", pending: false, updates: nil), out = VaultStore.merging([r], [s]); XCTAssertEqual(out[0].value("Notes"), "safe is behind the clock"); XCTAssertEqual(out[0].value("Username"), "ana")
        let other = VaultStore.merging([], [.init(host: "a.org", username: "", password: "suggested", title: nil, session: "1", pending: true, updates: nil), s]); XCTAssertEqual(Set(other.map { $0.value("Password") }), ["suggested", "pw"]) // a different password may be the one the site took
    }
    func testFaceIsSkippedOnlyWhenThereIsNone() { XCTAssertTrue(Reauth.skips(LAError.passcodeNotSet.rawValue)); XCTAssertFalse(Reauth.skips(LAError.biometryNotEnrolled.rawValue), "without Face ID the passcode is asked for"); XCTAssertFalse(Reauth.skips(LAError.biometryNotAvailable.rawValue)); XCTAssertFalse(Reauth.skips(LAError.biometryLockout.rawValue)); XCTAssertFalse(Reauth.skips(nil)); XCTAssertFalse(Reauth.skips(LAError.systemCancel.rawValue)) }
    func testHugeTablesAreRefused() { XCTAssertThrowsError(try RecordImport.read(Data(repeating: 65, count: RecordImport.maxTable + 1))); XCTAssertThrowsError(try RecordImport.read(Data(("title,password\n" + String(repeating: "a,b\n", count: RecordImport.maxRecords + 5)).utf8))) }
    // MARK: What the second security review of 21 December 2026 found

    /// A share waiting for the PIN is the only copy, so starting again must not remove it.
    func testAWaitingShareSurvivesARestart() throws {
        let d = URL.temporaryDirectory.appending(path: UUID().uuidString); try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: d) }
        for n in ["incoming-1.foldlatch", "left.mov"] { try Data([1]).write(to: d.appending(path: n)) }; AppDelegate.sweep(d); XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: d.path), ["incoming-1.foldlatch"])
    }
    /// The decoy shows when a PIN was wrong, never the photo, and clearing it there leaves the real log alone.
    func testTheDecoysLogShowsTimesOnly() throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString), log = BreakInLog(root: root), me = try Identity(); defer { try? FileManager.default.removeItem(at: root) }
        for t in [1000.0, 2000] { try log.record(photo: Data([7]), publicKey: me.agreement().publicKey.rawRepresentation, date: Date(timeIntervalSince1970: t)) }
        XCTAssertEqual(log.times(after: nil).map(\.date.timeIntervalSince1970), [2000, 1000]); XCTAssertTrue(log.times(after: nil).allSatisfy { $0.photo == nil }); XCTAssertEqual(log.times(after: Date(timeIntervalSince1970: 1500)).count, 1)
    }
    /// The saved page holds the whole key, readable, and leaves nothing behind once it has been sent.
    @MainActor func testTheRecoveryPageHoldsTheKeyAndGoesAway() throws {
        let k = RecoveryKey(), u = try RecoveryKit.file(k); XCTAssertEqual(u.lastPathComponent, RecoveryKit.name)
        let words = try XCTUnwrap(PDFDocument(url: u)?.string).replacingOccurrences(of: "\\s", with: "", options: .regularExpression); XCTAssertTrue(words.contains(k.text.replacingOccurrences(of: " ", with: "")), "the key must be on the page")
        RecoveryKit.remove(u); XCTAssertFalse(FileManager.default.fileExists(atPath: u.deletingLastPathComponent().path))
    }
    func testRecoveryKeyDigests() throws { let k = RecoveryKey(); XCTAssertEqual(try RecoveryKey(text: k.text).digest, k.digest); XCTAssertNotEqual(RecoveryKey().digest, k.digest) }
    // MARK: Private browser
    /// iOS stops the whole app if Lockdown Mode is ever switched off for a page, so every kind of browser here has to load one.
    @MainActor func testPagesLoadWithAndWithoutTheStrongestProtection() async throws {
        for (guarded, strict) in [(true, true), (true, false), (false, true), (false, false)] {
            let b = Browser(guarded: guarded); b.strict = strict; b.web.loadHTMLString("<title>here</title>", baseURL: nil)
            for _ in 0..<100 where b.web.title != "here" { try await Task.sleep(for: .milliseconds(100)) }
            XCTAssertEqual(b.web.title, "here", "guarded \(guarded), strict \(strict)")
        }
    }
    @MainActor func testBrowserShieldBlocksAndCleans() async throws {
        _ = try await WebShield.load() // WebKit accepts every rule
        XCTAssertEqual(WebShield.cleaned(URL(string: "https://a.org/x?utm_source=n&id=4%2B1&fbclid=z")!)?.absoluteString, "https://a.org/x?id=4%2B1"); XCTAssertEqual(WebShield.cleaned(URL(string: "https://a.org/?gclid=1")!)?.absoluteString, "https://a.org/")
        XCTAssertNil(WebShield.cleaned(URL(string: "https://a.org/x?id=4")!)); XCTAssertNil(WebShield.cleaned(URL(string: "https://a.org/")!))
        let b = Browser(); XCTAssertFalse(b.web.configuration.websiteDataStore.isPersistent); let old = b.web
        b.address = "https://paypa1.com/login"; b.go(); for _ in 0..<100 where b.stopped == nil { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertNotNil(b.stopped); XCTAssertNil(b.web.url); b.forget(); XCTAssertFalse(b.web === old); XCTAssertNil(b.stopped); XCTAssertFalse(b.started); XCTAssertEqual(b.address, "")
    }
}
