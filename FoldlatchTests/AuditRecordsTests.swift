import XCTest
@testable import Foldlatch

/// Imports lose nothing, dates mean what they say, and a breach stays on show until the password itself changes.
final class AuditRecordsTests: XCTestCase {
    private func at(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }
    private func csv(_ s: String) throws -> [PrivateRecord] { try RecordImport.read(Data(s.utf8)) }
    private func json(_ o: Any) throws -> Data { try JSONSerialization.data(withJSONObject: o) }
    private func breaches() throws -> [BreachWatch.Breach] {
        try BreachWatch.parse(Data(#"[{"Name":"Shop","Title":"Shop","Domain":"shop.example","BreachDate":"2026-01-01","AddedDate":"2026-06-01T00:00:00Z","IsVerified":true,"DataClasses":["Passwords"]}]"#.utf8))
    }
    private func login(_ password: String = "first-made-up-one") -> PrivateRecord { var r = PrivateRecord.blank(.login); r.title = "Shop"; r.set("Website", "https://shop.example"); r.set("Password", password); r.updatedAt = at("2020-01-01T00:00:00Z"); return r }

    // MARK: Breaches

    func testOnlyANewPasswordClearsABreach() throws {
        let list = try breaches(), old = login(); XCTAssertEqual(BreachWatch.match([old], list).count, 1)
        var named = old; named.title = "My shop"; named.set("Notes", "hello"); named.updatedAt = .now
        let kept = named.remembering(old); XCTAssertEqual(kept.passwordChanged, old.updatedAt); XCTAssertEqual(BreachWatch.match([kept], list).count, 1, "a new title isn’t a new password")
        var again = kept; again.favorite = true; XCTAssertEqual(BreachWatch.match([again.remembering(kept)], list).count, 1)
        var fresh = kept; fresh.set("Password", "second-made-up-one"); let done = fresh.remembering(kept); XCTAssertTrue(BreachWatch.match([done], list).isEmpty); XCTAssertEqual(done.history?.first?.value, "first-made-up-one")
        var said = kept; said.passwordChanged = .now; XCTAssertTrue(BreachWatch.match([said.remembering(kept)], list).isEmpty, "someone who says it was changed is believed")
    }
    func testAFirstPasswordCountsFromTheDayItWasAdded() {
        let empty = login(""), now = at("2026-08-01T00:00:00Z"); var r = empty; r.set("Password", "made-up"); XCTAssertEqual(r.remembering(empty, now: now).passwordChanged, now)
        var gone = r; gone.set("Password", ""); XCTAssertNil(gone.remembering(r, now: now).passwordChanged)
    }
    func testRecordsFromBeforeStillOpen() throws {
        var o = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(login())) as? [String: Any]); XCTAssertNil(o["passwordChanged"]); o["passwordChanged"] = nil
        let back = try JSONDecoder().decode(PrivateRecord.self, from: json(o)); XCTAssertEqual(BreachWatch.changed(back), back.updatedAt)
    }

    // MARK: Imports

    func testImportedPasswordsAreAsOldAsTheFileSays() throws {
        let list = try breaches()
        let plain = try csv("name,url,username,password\nShop,https://shop.example,ana,made-up\n")[0]; XCTAssertEqual(plain.passwordChanged, .distantPast); XCTAssertEqual(BreachWatch.match([plain], list).count, 1, "an unknown date must not hide a breach")
        func warden(_ more: [String: Any]) throws -> PrivateRecord { var l: [String: Any] = ["username": "ana", "password": "made-up", "uris": [["uri": "https://shop.example"]]]; l.merge(more) { $1 }; return try RecordImport.read(json(["items": [["type": 1, "name": "Shop", "creationDate": "2024-02-03T04:05:06.789Z", "login": l]]]))[0] }
        XCTAssertEqual(try warden([:]).passwordChanged, at("2024-02-03T04:05:06Z")); XCTAssertEqual(try warden(["passwordRevisionDate": "2026-07-01T00:00:00.000Z"]).passwordChanged, at("2026-07-01T00:00:00Z"))
        XCTAssertTrue(BreachWatch.match([try warden(["passwordRevisionDate": "2026-07-01T00:00:00.000Z"])], list).isEmpty)
        let ahead = try XCTUnwrap(warden(["passwordRevisionDate": "2999-01-01T00:00:00Z"]).passwordChanged); XCTAssertLessThanOrEqual(ahead, .now, "a date in the future would hide every breach")
    }
    func testBitwardenTableKeepsAddressesAndDetails() throws {
        let r = try csv("folder,favorite,type,name,notes,fields,reprompt,login_uri,login_username,login_password,login_totp\nWork,1,login,Git,note,\"PIN: 1234\nHint: a: b\nplain line\",0,\"https://a.org/x,y,https://b.org\",ana,made-up,JBSWY3DPEHPK3PXP\n,,note,Memo,secret note,\"key: value\",0,,,,\n")
        XCTAssertEqual(r.map(\.kind), [.login, .note]); XCTAssertEqual(r[0].fields.filter { $0.style == .url }.map(\.value), ["https://a.org/x,y", "https://b.org"], "a comma inside an address stays")
        XCTAssertEqual(r[0].value("PIN"), "1234"); XCTAssertTrue(r[0].fields.contains { $0.value == "b\nplain line" && $0.secret }); XCTAssertEqual(r[0].tags, ["Work"]); XCTAssertEqual(r[0].favorite, true)
        XCTAssertEqual(r[1].value("Note"), "secret note"); XCTAssertEqual(r[1].value("Key") + r[1].value("key"), "value"); XCTAssertFalse(r[0].fields.contains { $0.label.lowercased() == "reprompt" })
    }
    func testEmailsSecondNamesAndUnknownColumnsAreKept() throws {
        let p = try csv("type,name,url,email,username,password,note,totp,createTime,modifyTime,vault\nlogin,Shop,\"https://a.org, https://b.org\",me@x.org,,made-up,,,1700000000,1700000000,Personal\nlogin,Two,https://c.org,me@x.org,ana,made-up,,,1,1,Personal\n")
        XCTAssertEqual(p[0].value("Username"), "me@x.org"); XCTAssertEqual(p[0].fields.filter { $0.style == .url }.count, 2); XCTAssertEqual(p[0].tags, ["Personal"]); XCTAssertFalse(p[0].fields.contains { $0.value == "1700000000" })
        XCTAssertEqual(p[1].value("Username"), "ana"); XCTAssertEqual(p[1].value("Email"), "me@x.org")
        let d = try csv("username,username2,title,password,url,otpUrl,Recovery phrase\nme,alt@x.org,Shop,made-up,https://a.org,otpauth://totp/x?secret=JBSWY3DPEHPK3PXP,blue fox\n")[0]
        XCTAssertTrue(d.fields.contains { $0.value == "alt@x.org" }); XCTAssertNotNil(OneTimeCode(d.value("One-time code"))); let odd = try XCTUnwrap(d.fields.first { $0.value == "blue fox" }); XCTAssertTrue(odd.secret, "what we don’t know is kept hidden"); XCTAssertTrue(odd.label.localizedCaseInsensitiveContains("recovery"))
        XCTAssertThrowsError(try csv("colour,size\nred,4\n")) // not a password file
    }
    func testCardsInATableBecomeCards() throws {
        let r = try csv("name,url,additional_urls,username,password,note,cardholdername,cardnumber,cvc,pin,expirydate,zipcode,folder,type\nMy Visa,,,,,,Ana,4111111111111111,123,4321,04/28,1000,,credit_card\n")[0]
        XCTAssertEqual(r.kind, .card); XCTAssertEqual(["Name on card", "Number", "Security code", "PIN", "Expires"].map(r.value), ["Ana", "4111111111111111", "123", "4321", "04/28"]); XCTAssertEqual(r.expires, PaymentTools.expiry("04/28")); XCTAssertTrue(r.fields.contains { $0.value == "1000" }); XCTAssertNil(r.passwordChanged)
    }
    func testOnePasswordCardsUseOurNames() throws {
        func f(_ id: String, _ title: String, _ type: String, _ v: Any) -> [String: Any] { ["id": id, "title": title, "value": [type: v]] }
        let fields = [f("cardholder", "cardholder name", "string", "Ana"), f("ccnum", "number", "creditCardNumber", "4111111111111111"), f("cvv", "verification number", "concealed", "123"), f("expiry", "expiry date", "monthYear", 202804), f("x", "bank phone", "string", "555")]
        let file: [String: Any] = ["accounts": [["vaults": [["items": [["categoryUuid": "002", "overview": ["title": "Visa"], "details": ["sections": [["fields": fields]]]]]]]]]]
        let r = try XCTUnwrap(RecordImport.onePassword(json(file)).first); XCTAssertEqual(["Name on card", "Number", "Security code", "Expires"].map(r.value), ["Ana", "4111111111111111", "123", "04/2028"]); XCTAssertEqual(r.value("Bank phone"), "555")
    }

    // MARK: Codes

    func testTransferSaysWhatItLeftAndNamesTheSite() throws {
        func f(_ n: UInt8, _ d: [UInt8]) -> [UInt8] { [n << 3 | 2, UInt8(d.count)] + d }; func v(_ n: UInt8, _ x: UInt8) -> [UInt8] { [n << 3, x] }
        let secret = Array("Hello!1234".utf8), name = f(2, Array("Shop:ana".utf8))
        let bytes = f(1, f(1, secret) + name + v(4, 1) + v(6, 2)) + f(1, f(1, secret) + v(6, 1)) + f(1, f(1, secret) + v(4, 4) + v(6, 2)) // one good, one counter-based, one MD5
        var c = URLComponents(string: "otpauth-migration://offline")!; c.queryItems = [.init(name: "data", value: Data(bytes).base64EncodedString())]
        let b = try XCTUnwrap(CodeMigration.batch(c.string!)); XCTAssertEqual(b.codes.count, 1); XCTAssertEqual(b.left, 2); XCTAssertEqual(b.codes[0].issuer, "Shop"); XCTAssertEqual(b.codes[0].account, "ana")
        XCTAssertEqual(CodeSetup("otpauth://totp/Label:ana?secret=JBSWY3DPEHPK3PXP&issuer=Real")?.issuer, "Real"); XCTAssertNil(CodeMigration.batch("https://a.org"))
    }
    func testAnUnreadableOldCodeDoesNotBlockOtherChanges() {
        var old = login(); old.set("One-time code", "steam://nonsense"); var r = old; r.title = "New name"; XCTAssertFalse(r.badCode(since: old)); XCTAssertTrue(r.badCode(since: nil))
        r.set("One-time code", "also nonsense!"); XCTAssertTrue(r.badCode(since: old)); r.set("One-time code", "JBSWY3DPEHPK3PXP"); XCTAssertFalse(r.badCode(since: old)); r.set("One-time code", ""); XCTAssertFalse(r.badCode(since: old))
    }

    // MARK: Cards and dates

    func testCardDates() {
        for e in ["2028-04", "2028/04", "4/28"] { XCTAssertEqual(PaymentTools.expiry(e), PaymentTools.expiry("04/28"), e) }; for e in ["2028-13", "2028-00", "28-2028-04-01-9"] { XCTAssertNil(PaymentTools.expiry(e), e) }
        let april = PaymentTools.expiry("04/28"), may = PaymentTools.expiry("05/28"), mine = at("2027-01-01T12:00:00Z")
        func end(_ typed: String, _ was: String, _ date: Date?, _ had: Date?) -> Date? { PaymentTools.end(typed: typed, was: was, date: date, had: had) }
        XCTAssertEqual(end("04/28", "", nil, nil), april, "a new card"); XCTAssertEqual(end("05/28", "04/28", april, april), may); XCTAssertNil(end("04/28", "04/28", nil, april), "turned off stays off"); XCTAssertNil(end("04/28", "04/28", nil, nil))
        XCTAssertEqual(end("04/28", "04/28", mine, april), mine); XCTAssertEqual(end("05/28", "04/28", mine, april), mine)
    }
    func testScannedNumbersBesideOtherDigits() {
        XCTAssertEqual(PaymentTools.read("4111 1111 1111 1111 04 28").number, "4111111111111111"); XCTAssertEqual(PaymentTools.read("4111 1111 1111 1111 123").number, "4111111111111111"); XCTAssertEqual(PaymentTools.read("3782 822463 10005 1234").number, "378282246310005"); XCTAssertEqual(PaymentTools.read("4111111111111111").number, "4111111111111111")
        for t in ["Call 0800 123 456 7890", "4111 1111 1111 1112 04 28", "Account 1234 5678 9012 3456 7890", ""] { XCTAssertNil(PaymentTools.read(t).number, t) }
    }
    func testEndDatesKeepTheirDayEverywhere() throws {
        let page = "P<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<\nL898902C36UTO7408122F3204153ZE184226B<<<<<10"
        for z in ["Pacific/Auckland", "Pacific/Kiritimati", "Pacific/Pago_Pago", "Asia/Kolkata", "Europe/London"] {
            var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: z)!
            func day(_ t: String) -> [Int?] { let x = ExpiryReader.find(t, monthFirst: false, calendar: c).map { c.dateComponents([.year, .month, .day], from: $0.date) }; return [x?.year, x?.month, x?.day] }
            XCTAssertEqual(day(page), [2032, 4, 15], z); XCTAssertEqual(day("Valid until 04/07/2030"), [2030, 7, 4], z); XCTAssertEqual(day("VALID THRU 09/29"), [2029, 9, 30], z); XCTAssertEqual(day("EXPIRES 31.02.2030"), [nil, nil, nil], z)
        }
    }

    // MARK: Strength and sites

    func testWordsRunTogetherAreNeverStrong() {
        for p in ["manchesterunited", "Manchesterunited1!", "liverpoolfc1892", "correcthorsebatterystaple", "thequickbrownfoxjumps"] { XCTAssertNotEqual(PasswordStrength.of(p), .strong, p) }
        for _ in 0..<200 { XCTAssertEqual(PasswordStrength.of(PasswordMaker.make(.init())), .strong); for w in 4...6 { XCTAssertNotEqual(PasswordStrength.of(PasswordMaker.make(.init(memorable: true, words: w))), .weak) } }
        for rules in [nil, "minlength: 12; allowed: lower;", "required: lower; required: digit; maxlength: 14;"] as [String?] { for _ in 0..<50 { let p = PasswordRules.make(rules); XCTAssertNotEqual(PasswordStrength.of(p), .weak, p) } }
    }
    func testLookalikeSitesAreShownInTheirPlainForm() throws {
        let fake = try XCTUnwrap(AutoFillBox.host("https://xn--pple-43d.com")); XCTAssertEqual(AutoFillBox.shown(fake), "xn--pple-43d.com"); XCTAssertEqual(AutoFillBox.shown("\u{430}pple.com"), "xn--pple-43d.com")
        XCTAssertEqual(AutoFillBox.shown("apple.com"), "apple.com"); XCTAssertTrue(AutoFillBox.shown("m\u{FC}nchen.de").allSatisfy(\.isASCII))
    }

    // MARK: Saved from other apps

    func testAPasskeyOrUsernameDoesNotClearABreach() throws {
        let list = try breaches(); var old = login(); old.set("Username", "ana"); XCTAssertNil(old.passwordChanged)
        let k = Passkey(site: "shop.example", user: "ana", handle: Data([1]))
        let joined = VaultStore.merging([old], [.init(host: "shop.example", username: "ana", password: "", title: nil, session: "1", pending: false, updates: nil, passkey: k)])
        XCTAssertEqual(joined.count, 1); XCTAssertEqual(joined[0].passkeys, [k]); XCTAssertEqual(BreachWatch.match(joined, list).count, 1, "a passkey isn’t a new password")
        var nameless = login(); nameless.set("Username", ""); let named = VaultStore.merging([nameless], [.init(host: "shop.example", username: "ana", password: nameless.value("Password"), title: nil, session: "1", pending: false, updates: nil)])
        XCTAssertEqual(named.count, 1); XCTAssertEqual(named[0].value("Username"), "ana"); XCTAssertEqual(BreachWatch.match(named, list).count, 1)
        let changed = VaultStore.merging([old], [.init(host: "shop.example", username: "ana", password: "brand-new-made-up", title: nil, session: "1", pending: false, updates: old.id)]); XCTAssertTrue(BreachWatch.match(changed, list).isEmpty, "a new password does clear it")
    }

    // MARK: Recently Deleted

    private var root = URL.temporaryDirectory
    override func setUpWithError() throws { root = URL.temporaryDirectory.appending(path: UUID().uuidString); try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }
    @MainActor private func vault() throws -> (VaultStore, KeyManager) {
        let id = try Identity(), m = KeyManager(root: root, iterations: 1000), (s, _) = try m.create(pin: "135790", inboxPublicKey: id.agreement().publicKey.rawRepresentation); return (try VaultStore(root: m.root, session: s, identity: id), m)
    }
    /// A login with everything other screens look for.
    private func full() -> PrivateRecord {
        var r = login("password"); r.set("Username", "ana"); r.set("One-time code", "JBSWY3DPEHPK3PXP"); r.expires = .now.addingTimeInterval(40 * 86_400); r.passkeys = [Passkey(site: "shop.example", user: "ana", handle: Data([1]))]; r.history = [.init(label: "Password", value: "older", date: at("2019-01-01T00:00:00Z"))]; return r
    }
    @MainActor func testADeletedRecordCountsNowhere() throws {
        let (v, m) = try vault(), r = full(), list = try breaches(); try v.save(r); var c = PrivateRecord.blank(.card); c.set("Number", "4111111111111111"); try v.save(c)
        XCTAssertEqual(VaultStore.logins(v.index.records).count, 1); XCTAssertEqual(VaultStore.cards(v.index.records).count, 1); XCTAssertEqual(PasskeysView.entries(v.index.records).count, 1); XCTAssertFalse(SecretCheck.run(v.index.records).found.isEmpty)
        try v.deleteRecord(r.id); try v.deleteRecord(c.id)
        XCTAssertTrue(v.records.isEmpty); XCTAssertEqual(Set(v.trashedRecords.map(\.id)), [r.id, c.id]); let all = v.index.records; XCTAssertEqual(all.count, 2)
        XCTAssertTrue(VaultStore.logins(all).isEmpty); XCTAssertTrue(VaultStore.cards(all).isEmpty); XCTAssertTrue(PasskeysView.entries(all).isEmpty); XCTAssertTrue(ExpiryReminders.plan(all).isEmpty); XCTAssertTrue(VaultStore.dated(all).isEmpty)
        XCTAssertTrue(SecretCheck.run(all, leaked: [r.id], breached: [r.id]).found.isEmpty); XCTAssertNil(SecretCheck.run(all).score); XCTAssertTrue(BreachWatch.match(all, list).isEmpty)
        let again = try VaultStore(root: m.root, session: v.session); XCTAssertEqual(again.trashedRecords.count, 2, "still there after closing the vault")
        try again.restoreRecords([r.id]); let back = try XCTUnwrap(again.records.first); XCTAssertEqual(back.id, r.id); XCTAssertEqual(back.value("Password"), "password"); XCTAssertEqual(back.passkeys, r.passkeys); XCTAssertEqual(back.history, r.history); XCTAssertEqual(VaultStore.logins(again.index.records).count, 1)
    }
    @MainActor func testDeletedForGoodAfterThirtyDaysOrWhenAsked() throws {
        let (v, m) = try vault(), a = full(); var b = full(), kept = full(); b.id = UUID(); b.title = "B"; kept.id = UUID(); kept.title = "Kept"; for r in [a, b, kept] { try v.save(r) }
        try v.deleteRecord(a.id); try v.deleteRecord(b.id); try v.update { $0.breached = [a.id: "Shop"] }
        try v.deleteRecordsForever([a.id, kept.id]); XCTAssertEqual(v.records.map(\.id), [kept.id], "only what is in Recently Deleted can go for good"); XCTAssertEqual(v.trashedRecords.map(\.id), [b.id]); XCTAssertNil(v.index.breached)
        XCTAssertEqual(v.index.activity?.last { $0.kind == .deleted }?.detail, "1 record"); let n = v.index.activity?.count
        try v.deleteRecordsForever([]); try v.deleteRecordsForever([UUID()]); XCTAssertEqual(v.index.activity?.count, n, "nothing deleted, nothing noted")
        v.purge(now: .now.addingTimeInterval(29 * 86_400)); XCTAssertEqual(v.trashedRecords.count, 1); v.purge(now: .now.addingTimeInterval(31 * 86_400)); XCTAssertTrue(v.trashedRecords.isEmpty); XCTAssertEqual(v.records.count, 1)
        let again = try VaultStore(root: m.root, session: v.session); XCTAssertEqual(again.index.records.map(\.id), [kept.id])
    }
    @MainActor func testWhatArrivesLaterDoesNotTouchADeletedRecord() throws {
        let (v, _) = try vault(); var r = full(); r.passkeys = nil; try v.save(r); try v.deleteRecord(r.id); let gone = v.index.records
        let out = VaultStore.merging(gone, [.init(host: "shop.example", username: "ana", password: "new-made-up", title: nil, session: "1", pending: false, updates: r.id)]); XCTAssertEqual(out.count, 2); XCTAssertTrue(out.contains(gone[0])); XCTAssertEqual(out.filter { $0.trashedAt == nil }.count, 1)
        let same = VaultStore.merging(gone, [.init(host: "shop.example", username: "ana", password: "password", title: nil, session: "1", pending: false, updates: nil)]); XCTAssertEqual(same.count, 2, "signing up again makes a new login")
        XCTAssertEqual(try v.add([r]), 1, "bringing it in again isn’t skipped because of the deleted one"); XCTAssertEqual(try v.add([r]), 0)
    }
    func testDaysLeft() {
        var r = full(); let t = at("2026-01-01T00:00:00Z"); r.trashedAt = t; for (d, left) in [(0.0, 30), (0.5, 30), (1, 29), (29.5, 1), (40, 0)] { XCTAssertEqual(DeletedRecordsView.left(r, now: t.addingTimeInterval(d * 86_400)), left) }
    }

    // MARK: Changing a password on the site

    func testOnlyTheSavedPublicSiteIsOpened() {
        func site(_ s: String, _ password: String = "made-up") -> String? { var r = login(password); r.set("Website", s); return PasswordChange.site(r)?.absoluteString }
        XCTAssertEqual(site("https://www.shop.example/login?token=secret#x"), "https://www.shop.example/"); XCTAssertEqual(site("shop.example"), "https://shop.example/"); XCTAssertEqual(site("http://shop.example:8080/a"), "https://shop.example/", "never unencrypted"); XCTAssertEqual(site("https://shop.example:8443"), "https://shop.example:8443/")
        XCTAssertEqual(site("https://ana:pw@shop.example/"), "https://shop.example/", "a saved name or password isn’t sent"); XCTAssertEqual(site("https://\u{430}pple.com"), "https://xn--pple-43d.com/")
        for s in ["", "javascript:alert(1)", "file:///etc/passwd", "ftp://shop.example", "http://192.168.1.1", "https://localhost", "https://printer.local", "https://[::1]/", "hello"] { XCTAssertNil(site(s), s) }
        XCTAssertNil(site("https://shop.example", ""), "no password to change"); XCTAssertNil(PasswordChange.site(.blank(.card)))
    }
    func testTheChangePageIsUsedOnlyWhenItIsReal() async throws {
        let home = URL(string: "https://shop.example/")!, page = "https://shop.example/.well-known/change-password"
        func go(_ change: Int?, _ none: Int?) async -> String { await PasswordChange.page(home) { u in guard let n = u.lastPathComponent == "change-password" ? change : none else { throw URLError(.timedOut) }; return n }.absoluteString }
        var got = await go(200, 404); XCTAssertEqual(got, page)
        for (a, b) in [(404, 404), (500, 404), (200, 200), (nil, 404), (200, nil), (nil, nil)] as [(Int?, Int?)] { got = await go(a, b); XCTAssertEqual(got, home.absoluteString, "\(String(describing: a)) \(String(describing: b))") }
        let fake = URL(string: "https://xn--pple-43d.com/")!; got = await PasswordChange.page(fake) { _ in XCTFail("a dangerous site isn’t asked"); return 200 }.absoluteString; XCTAssertEqual(got, fake.absoluteString)
    }
}
