import AuthenticationServices
import CryptoKit
import XCTest
@testable import Foldlatch

final class ToolTests: XCTestCase {
    private func sheet(_ words: [(String, CGPoint)] = [], color: UIColor = .white) -> CGImage {
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true
        return UIGraphicsImageRenderer(size: .init(width: 1200, height: 800), format: f).image { c in color.setFill(); c.fill(.init(x: 0, y: 0, width: 1200, height: 800)); for (t, p) in words { (t as NSString).draw(at: p, withAttributes: [.font: UIFont.boldSystemFont(ofSize: 70), .foregroundColor: UIColor.black]) } }.cgImage!
    }
    private func pixels(_ i: CGImage) -> [UInt8] { var d = [UInt8](repeating: 0, count: i.width * i.height * 4); let c = CGContext(data: &d, width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: i.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!; c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height)); return d }

    // MARK: Filling in cards

    func testCardDetailsAreWhatFormsAskFor() {
        for (typed, want) in [("12/29", "12/29"), ("12/2029", "12/29"), ("2029-12", "12/29"), ("2029-12-31", "12/29"), ("1-30", "01/30")] { XCTAssertEqual(AutoFillBox.details(.init(id: UUID(), title: "V", name: "", number: "1", expires: typed, code: "")).first { $0.label == "Expiry date" }?.value, want, typed) }
        let c = AutoFillBox.Card(id: UUID(), title: "Visa", name: " Ana Lima ", number: "4242 4242-4242 4242", expires: "07/31", code: "123"), d = AutoFillBox.details(c)
        XCTAssertEqual(d.map(\.label), ["Card number", "Name on card", "Expiry date", "Expiry month", "Expiry year", "Security code"]); XCTAssertEqual(d.map(\.value), ["4242424242424242", "Ana Lima", "07/31", "07", "2031", "123"])
        XCTAssertEqual(d.filter(\.secret).map(\.label), ["Card number", "Security code"]); XCTAssertEqual(AutoFillBox.lastFour(c), "4242")
        XCTAssertEqual(AutoFillBox.details(.init(id: UUID(), title: "V", name: "", number: "4242424242424242", expires: "soon", code: "")).map(\.label), ["Card number", "Expiry date"], "an expiry it can't read is offered as typed; empty details are left out")
        XCTAssertNil(AutoFillBox.expiry("13/29")); XCTAssertNil(AutoFillBox.expiry("12"))
    }
    func testOnlyAllowedCardsReachAutoFill() throws {
        func card(_ n: String, _ f: (inout PrivateRecord) -> Void = { _ in }) -> PrivateRecord { var r = PrivateRecord.blank(.card); r.title = n; r.set("Number", "4242424242424242"); r.set("Security code", "123"); f(&r); return r }
        var login = PrivateRecord.blank(.login); login.set("Password", "x")
        let got = VaultStore.cards([card("Shown"), card("Hidden") { $0.autofill = false }, card("Old") { $0.archived = true }, card("Short") { $0.set("Number", "1234") }, login])
        XCTAssertEqual(got.map(\.title), ["Shown"])
        let key = Data.random(32), sealed = try XCTUnwrap(JSONEncoder().encode(got)); _ = sealed
        let d = try Seal.seal(Padding.wrap(JSONEncoder().encode(got)), SymmetricKey(data: key), aad: Data("foldlatch/1/autofill-cards".utf8))
        XCTAssertEqual(try AutoFillBox.openCards(d, key), got); XCTAssertThrowsError(try AutoFillBox.openCards(d, Data.random(32)), "another key opens nothing")
        XCTAssertNil(d.range(of: Data("4242424242424242".utf8)), "the number is never stored readable")
    }

    // MARK: Moving between password apps

    func testEverythingSurvivesAMoveAndBack() throws {
        var login = PrivateRecord.blank(.login); login.title = "Shop"; login.set("Website", "https://shop.com"); login.set("Username", "ana"); login.set("Password", "p\"w,\n€"); login.set("One-time code", "GEZDGNBVGY3TQOJQ"); login.set("Notes", "line one\nline two"); login.fields.append(.init(label: "Hint", value: "blue", secret: true)); login.fields.append(.init(label: "Hint", value: "second")); login.tags = ["home"]; login.favorite = true; login.passkeys = [Passkey(site: "shop.com", user: "ana", handle: Data([1, 2]))]
        var card = PrivateRecord.blank(.card); card.title = "Visa"; card.set("Number", "4242424242424242"); card.set("Security code", "123"); card.set("Expires", "12/29")
        var wifi = PrivateRecord.blank(.wifi); wifi.title = "Home"; wifi.set("Network", "Fold"); wifi.set("Password", "crane"); var note = PrivateRecord.blank(.note); note.title = "Idea"; note.set("Note", "words"); var bank = PrivateRecord.blank(.bank); bank.title = "Bank"; bank.set("IBAN", "GB00")
        let sent = CredentialTransfer.write([login, card, wifi, note, bank], name: "Ana", .v1), over = try JSONDecoder().decode(ASExportedCredentialData.self, from: JSONEncoder().encode(sent)), got = CredentialTransfer.read(over); XCTAssertEqual(got.from, "Foldlatch"); XCTAssertEqual(got.passkeys, 1); XCTAssertEqual(got.left, 0); XCTAssertEqual(got.records.count, 5)
        let l = got.records[0]; for f in ["Website", "Username", "Password", "Notes"] { XCTAssertEqual(l.value(f), login.value(f), f) }; XCTAssertEqual(l.fields.filter { $0.label == "Hint" }.map(\.value), ["blue", "second"]); XCTAssertTrue(l.fields.first { $0.label == "Hint" }!.secret); XCTAssertEqual(l.tags, ["home"]); XCTAssertEqual(l.favorite, true); XCTAssertNotEqual(l.id, login.id)
        XCTAssertEqual(OneTimeCode(l.value("One-time code")), OneTimeCode("GEZDGNBVGY3TQOJQ")); XCTAssertEqual(l.passkeys?.first?.key, login.passkeys![0].key); XCTAssertEqual(l.passkeys?.first?.id, login.passkeys![0].id)
        XCTAssertEqual(got.records[1].value("Number"), "4242424242424242"); XCTAssertEqual(got.records[1].value("Security code"), "123"); XCTAssertEqual(got.records[2].value("Password"), "crane"); XCTAssertEqual(got.records[3].value("Note"), "words"); XCTAssertTrue(got.records[4].fields.contains { $0.value == "GB00" }, "nothing may be dropped, whatever kind it was")
    }
    /// People are told to delete the old app afterwards, so a second password or a birth date can't go missing quietly.
    func testNothingIsOverwrittenOnTheWayIn() throws {
        func f(_ s: String) -> ASImportableEditableField { .init(id: nil, fieldType: .string, value: s) }
        let i = ASImportableItem(id: Data([1]), created: .now, lastModified: .now, title: "Shop", credentials: [.basicAuthentication(.init(userName: f("ana"), password: f("one"))), .basicAuthentication(.init(userName: f("ben"), password: f("two"))), .generatedPassword(.init(password: "three")), .totp(.init(secret: Data([1, 2, 3]), period: 30, digits: 6, userName: nil, algorithm: .sha1)), .totp(.init(secret: Data([4, 5, 6]), period: 30, digits: 6, userName: nil, algorithm: .sha1))])
        let r = CredentialTransfer.read(.init(accounts: [.init(id: Data([1]), userName: "", email: "", collections: [], items: [i])], formatVersion: .v1, exporterRelyingPartyIdentifier: "x", exporterDisplayName: "Other", timestamp: .now)), l = try XCTUnwrap(r.records.first)
        XCTAssertEqual(l.value("Username"), "ana"); XCTAssertEqual(l.value("Password"), "one"); XCTAssertEqual(l.fields.filter { $0.label == "Another password" }.map(\.value), ["two", "three"]); XCTAssertTrue(l.fields.filter { $0.label == "Another password" }.allSatisfy(\.secret)); XCTAssertEqual(l.fields.filter { $0.label == "Another username" }.map(\.value), ["ben"]); XCTAssertEqual(l.fields.filter { $0.label == "Another one-time code" }.count, 1)
        let pass = ASImportableItem(id: Data([2]), created: .now, lastModified: .now, title: "Passport", credentials: [.passport(.init(issuingCountry: f("PT"), passportType: f("P"), passportNumber: f("X1"), nationalIdentificationNumber: f("77"), nationality: f("Portuguese"), fullName: f("Ana"), birthDate: f("1990-01-02"), birthPlace: f("Lisbon"), sex: f("F"), issueDate: f("2020-01-01"), expiryDate: f("2030-01-01"), issuingAuthority: f("SEF")))])
        let q = CredentialTransfer.read(.init(accounts: [.init(id: Data([1]), userName: "", email: "", collections: [], items: [pass])], formatVersion: .v1, exporterRelyingPartyIdentifier: "x", exporterDisplayName: "Other", timestamp: .now)), had = Set(try XCTUnwrap(q.records.first).fields.map(\.value)); for v in ["PT", "P", "X1", "77", "Portuguese", "Ana", "1990-01-02", "Lisbon", "F", "2020-01-01", "2030-01-01", "SEF"] { XCTAssertTrue(had.contains(v), v) }
    }
    func testBadIncomingThingsAreCountedNotTrusted() {
        let bad = ASImportableItem(id: Data([1]), created: .now, lastModified: .now, title: "x\u{202E}y", credentials: [.passkey(.init(credentialID: Data([1]), relyingPartyIdentifier: "a.com", userName: "u", userDisplayName: "u", userHandle: Data(), key: Data([9, 9]))), .totp(.init(secret: Data([1]), period: 0, digits: 99, userName: nil, algorithm: .sha1)), .basicAuthentication(.init(userName: nil, password: .init(id: nil, fieldType: .concealedString, value: "pw")))])
        let r = CredentialTransfer.read(.init(accounts: [.init(id: Data([1]), userName: "", email: "", collections: [], items: [bad])], formatVersion: .v1, exporterRelyingPartyIdentifier: "x", exporterDisplayName: "Other\u{202E}", timestamp: .now)); XCTAssertEqual(r.left, 2); XCTAssertEqual(r.passkeys, 0); XCTAssertEqual(r.records.count, 1); XCTAssertFalse(r.records[0].title.contains("\u{202E}")); XCTAssertFalse(r.from.contains("\u{202E}"))
    }
    func testSetupLinksReadBackTheSame() { for n in 1...64 { let c = OneTimeCode(secret: Data.random(n), hash: [.sha1, .sha256, .sha512][n % 3], digits: 6 + n % 3, period: 30 + n % 2 * 30); XCTAssertEqual(OneTimeCode(c.link(issuer: "A & B: C", account: "ana+x@y.org")), c); XCTAssertEqual(CodeSetup(c.link(issuer: "A & B", account: "ana"))?.issuer, "A & B") } }

    // MARK: Marked copies

    func testAMarkCrossesTheWholeCopy() throws {
        for color in [UIColor.white, .black, .systemRed] {
            let page = sheet(color: color); var m = CopyMark(); m.purpose = "Rental application"; let out = try XCTUnwrap(m.draw(on: page, seed: 7)); XCTAssertEqual(out.width, 1200); XCTAssertEqual(out.height, 800)
            m.purpose = ""; m.grey = true; let a = pixels(out), plain = pixels(page); var hit = 0
            for gy in 0..<4 { for gx in 0..<4 { var changed = false; for y in stride(from: gy * 200, to: gy * 200 + 200, by: 2) { for x in stride(from: gx * 300, to: gx * 300 + 300, by: 2) { let i = (y * 1200 + x) * 4, l = Int(a[i]) + Int(a[i + 1]) + Int(a[i + 2]), first = Int(a[0]) + Int(a[1]) + Int(a[2]); if abs(l - first) > 40 { changed = true } } }; if changed { hit += 1 } } }
            XCTAssertEqual(hit, 16, "every part of the page must carry the words"); XCTAssertNotEqual(a, plain)
        }
        var m = CopyMark(); m.purpose = "Bank"; XCTAssertEqual(pixels(m.draw(on: sheet(), seed: 3)!), pixels(m.draw(on: sheet(), seed: 3)!)); XCTAssertNotEqual(pixels(m.draw(on: sheet(), seed: 3)!), pixels(m.draw(on: sheet(), seed: 4)!)); XCTAssertTrue(m.line.hasPrefix("Only for Bank, "))
        let g = pixels(m.draw(on: sheet(color: .systemRed), seed: 1)!); XCTAssertLessThan(abs(Int(g[0]) - Int(g[1])), 40, "black and white must take the colour out")
    }

    // MARK: Is it really you?

    func testBothPhonesAgreeAndNobodyElseCan() {
        for _ in 0..<200 {
            let s = Data.random(32), a = KnownPerson(name: "Ben", secret: s, showed: true), b = KnownPerson(name: "Ana", secret: KnownPerson.secret(KnownPerson.text(s))!, showed: false), t = Date(timeIntervalSince1970: .random(in: 1.7e9...2.5e9))
            XCTAssertEqual(a.theirs(t), b.mine(t)); XCTAssertEqual(b.theirs(t), a.mine(t)); XCTAssertNotEqual(a.mine(t), a.theirs(t)); XCTAssertEqual(a.mine(t).count, 3); XCTAssertNotEqual(a.mine(t), a.mine(t.addingTimeInterval(60))); XCTAssertNotEqual(KnownPerson.words(Data.random(32), showing: true, at: t), a.mine(t))
        }
        XCTAssertEqual(Set(KnownPerson.words).count, KnownPerson.words.count); XCTAssertGreaterThan(KnownPerson.words.count, 240)
        for bad in ["", "foldlatch-person:", "foldlatch-person:abcd", "https://a.com", "foldlatch-card:" + Data.random(32).base64URL] { XCTAssertNil(KnownPerson.secret(bad)) }
    }

    // MARK: What a picture gives away

    func testPlaceCluesAreFound() {
        typealias K = MediaTools.Clue.Kind; let want: [(String, K?)] = [("Oak Street", .street), ("221B Baker St", .street), ("Rua Augusta", .street), ("Hauptstraße 5", .street), ("AB12 CDE", .plate), ("7XYZ123", .plate), ("Corner Bakery", .sign), ("12", nil), ("--", nil), ("street", .sign)]
        for (t, k) in want { XCTAssertEqual(MediaTools.clue(t)?.kind, k, t) }
        let found = MediaTools.clues(sheet([("Oak Street", .init(x: 100, y: 120)), ("AB12 CDE", .init(x: 500, y: 520))])); XCTAssertTrue(found.contains { $0.kind == .street }); XCTAssertTrue(found.contains { $0.kind == .plate }); XCTAssertTrue(MediaTools.clues(sheet()).filter { $0.kind != .scene }.isEmpty)
    }

    // MARK: Hiding where a photo was taken

    func testSignsAndPlatesAreFoundWhereTheyAre() {
        for (t, want) in [("Oak Street", true), ("AB12 CDE", true), ("Corner Bakery", true), ("Please keep this door closed at all times thank you", false), ("12", false)] { XCTAssertEqual(MediaTools.names(place: t), want, t) }
        XCTAssertTrue(MediaTools.recognisable(["skyscraper"])); XCTAssertTrue(MediaTools.recognisable(["beach"])); XCTAssertFalse(MediaTools.recognisable(["cat", "window"]))
        let f = MediaTools.details(sheet([("Oak Street", .init(x: 100, y: 120)), ("AB12 CDE", .init(x: 700, y: 600))])), boxes = f[.places] ?? []
        XCTAssertEqual(boxes.count, 2, "\(boxes)")
        XCTAssertTrue(boxes.contains { $0.maxX < 0.5 && $0.maxY < 0.5 }, "the street name, top left"); XCTAssertTrue(boxes.contains { $0.minX > 0.5 && $0.minY > 0.5 }, "the plate, bottom right")
        XCTAssertNil(f[.background], "with nobody in the picture there is nothing to keep sharp, so the choice isn't offered")
    }
    func testBackgroundBlurLeavesNoDetail() {
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true
        let stripes = UIGraphicsImageRenderer(size: .init(width: 1200, height: 800), format: f).image { c in for x in stride(from: 0, to: 1200, by: 6) { (x / 6 % 2 == 0 ? UIColor.black : .white).setFill(); c.fill(.init(x: x, y: 0, width: 6, height: 800)) } }.cgImage!
        let r = PhotoRenderer(stripes); var e = PhotoEdit(); let plain = r.picture(e)!; e.veil = true; let veiled = r.picture(e)!
        XCTAssertEqual([veiled.width, veiled.height], [1200, 800], "the same size as before")
        func spread(_ i: CGImage) -> Double {
            let p = pixels(i), row = stride(from: 400 * i.width * 4, to: 401 * i.width * 4, by: 4).map { Double(p[$0]) }, m = row.reduce(0, +) / Double(row.count)
            return (row.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(row.count)).squareRoot()
        }
        XCTAssertGreaterThan(spread(plain), 100); XCTAssertLessThan(spread(veiled), 8, "fine detail like writing or window frames is gone")
        e.veil = false; XCTAssertEqual(r.picture(e).map(pixels), pixels(plain), "turning it off gives the photo back")
        // Where the mask says a person is, the picture stays exactly as it was.
        let left = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 600, height: 800))
        let kept = PhotoRenderer.context.createCGImage(PhotoRenderer.veil(CIImage(cgImage: stripes), size: CGSize(width: 1200, height: 800), keep: left), from: CGRect(x: 0, y: 0, width: 1200, height: 800))!
        let k = pixels(kept), s = pixels(stripes); func at(_ x: Int) -> Int { (400 * 1200 + x) * 4 }
        XCTAssertEqual(stride(from: 20, to: 560, by: 7).map { k[at($0)] }, stride(from: 20, to: 560, by: 7).map { s[at($0)] }, "the person's side is untouched")
        let right = stride(from: 700, to: 1180, by: 1).map { Int(k[at($0)]) }; XCTAssertLessThan(right.max()! - right.min()!, 40, "the rest is blurred")
    }
}
