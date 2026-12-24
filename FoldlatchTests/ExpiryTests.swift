import XCTest
@testable import Foldlatch

/// End dates are read correctly from passports, ID cards, licences and cards, and reminders never say what's due.
final class ExpiryTests: XCTestCase {
    func ymd(_ d: Date?) -> String? { d.map { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; let x = c.dateComponents([.year, .month, .day], from: $0); return "\(x.year!)-\(x.month!)-\(x.day!)" } }

    func testPassportLinesAreCheckedAndMended() {
        let page = "PASSPORT\nUTOPIA\nP<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<\nL898902C36UTO7408122F3204153ZE184226B<<<<<10"
        let f = ExpiryReader.find(page); XCTAssertEqual(f?.kind, .passport); XCTAssertEqual(ymd(f?.date), "2032-4-15")
        // An O read for a 0 is mended; a wrong check digit is refused.
        XCTAssertEqual(ymd(ExpiryReader.find(page.replacingOccurrences(of: "F3204153", with: "F32O4153"))?.date), "2032-4-15")
        XCTAssertNil(ExpiryReader.machineReadable(page.replacingOccurrences(of: "F3204153", with: "F3204158").components(separatedBy: "\n")))
    }
    func testIDCardLines() {
        let card = "I<UTOD231458907<<<<<<<<<<<<<<<\n8508013F2906302UTO<<<<<<<<<<<<\nERIKSSON<<ANNA<MARIA<<<<<<<<<<"
        let f = ExpiryReader.find(card); XCTAssertEqual(f?.kind, .idCard); XCTAssertEqual(ymd(f?.date), "2029-6-30")
    }
    func testPrintedDatesNextToTheirWords() {
        XCTAssertEqual(ymd(ExpiryReader.find("DRIVING LICENCE\n4a. 01.03.2020\n4b. 28.02.2030", monthFirst: false)?.date), "2030-2-28")
        XCTAssertEqual(ExpiryReader.find("DRIVING LICENCE\n4b. 28.02.2030")?.kind, .licence)
        XCTAssertEqual(ymd(ExpiryReader.find("Date of expiry\n12 MAR 2031")?.date), "2031-3-12")
        XCTAssertEqual(ymd(ExpiryReader.find("EXP 2031-11-05")?.date), "2031-11-5")
        XCTAssertEqual(ymd(ExpiryReader.find("Valid until 04/07/2030", monthFirst: true)?.date), "2030-4-7")
        XCTAssertEqual(ymd(ExpiryReader.find("Valid until 04/07/2030", monthFirst: false)?.date), "2030-7-4")
        XCTAssertEqual(ymd(ExpiryReader.find("VALID THRU 09/29")?.date), "2029-9-30", "a card runs to the end of its month")
        XCTAssertNil(ExpiryReader.find("Born 12.08.1974\nIssued 01.03.2020"), "dates without an end word are left alone")
        XCTAssertNil(ExpiryReader.find("EXPIRES 31.02.2030", monthFirst: false), "a day that doesn't exist")
    }
    func testRemindersArePlannedAndSayNothing() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let now = cal.date(from: .init(year: 2027, month: 1, day: 1, hour: 12))!
        var a = PrivateRecord.blank(.identity); a.title = "Passport"; a.expires = cal.date(from: .init(year: 2027, month: 3, day: 1))
        var b = PrivateRecord.blank(.card); b.expires = cal.date(from: .init(year: 2026, month: 12, day: 1))
        var c = PrivateRecord.blank(.identity); c.expires = cal.date(from: .init(year: 2027, month: 2, day: 1)); c.archived = true
        let p = ExpiryReminders.plan([a, b, c], now: now, calendar: cal)
        XCTAssertEqual(p.map(\.days), [30, 7, 0], "90 days before has passed; past and archived dates are skipped")
        XCTAssertTrue(p.allSatisfy { $0.id.hasPrefix(ExpiryReminders.prefix) && $0.at > now })
        for d in [0, 1, 30] { let t = ExpiryReminders.body(d); XCTAssertFalse(t.localizedCaseInsensitiveContains("passport")); XCTAssertFalse(t.localizedCaseInsensitiveContains("vault")); XCTAssertFalse(t.localizedCaseInsensitiveContains("foldlatch")) }
        XCTAssertEqual(ExpiryReminders.body(1), "A date you saved is in 1 day. Open the app to see it.")
        let many = (0..<40).map { n -> PrivateRecord in var r = PrivateRecord.blank(.note); r.expires = cal.date(byAdding: .day, value: 100 + n, to: now); return r }
        XCTAssertEqual(ExpiryReminders.plan(many, now: now, calendar: cal).count, ExpiryReminders.cap, "iOS keeps at most 64")
    }
}

/// Breached sites are matched on the phone from the public list, and only when the breach came after the last password change.
final class BreachWatchTests: XCTestCase {
    func testBreachesAreMatchedAfterTheLastChange() throws {
        let json = """
        [{"Name":"Shop","Title":"Shop","Domain":"shop.example","BreachDate":"2026-01-01","AddedDate":"2026-06-01T00:00:00Z","IsVerified":true,"IsFabricated":false,"IsSpamList":false,"IsRetired":false,"DataClasses":["Email addresses","Passwords"]},
         {"Name":"Old","Title":"Old","Domain":"old.example","BreachDate":"2019-01-01","AddedDate":"2019-02-01T00:00:00Z","IsVerified":true,"DataClasses":["Passwords"]},
         {"Name":"Emails","Title":"Emails","Domain":"mail.example","BreachDate":"2026-01-01","AddedDate":"2026-06-01T00:00:00Z","IsVerified":true,"DataClasses":["Email addresses"]},
         {"Name":"Fake","Title":"Fake","Domain":"fake.example","BreachDate":"2026-01-01","AddedDate":"2026-06-01T00:00:00Z","IsVerified":true,"IsFabricated":true,"DataClasses":["Passwords"]}]
        """
        let list = try BreachWatch.parse(Data(json.utf8)); XCTAssertEqual(list.map(\.Domain), ["shop.example", "old.example"], "no fabricated or password-free breaches")
        func login(_ site: String, changed: String?) -> PrivateRecord {
            var r = PrivateRecord.blank(.login); r.set("Website", "https://" + site); r.set("Password", "x-very-long-pass-1"); // gitleaks:allow (a made-up test password)
            r.updatedAt = ISO8601DateFormatter().date(from: "2020-01-01T00:00:00Z")!
            if let changed { r.history = [.init(label: "Password", value: "old", date: ISO8601DateFormatter().date(from: changed)!)] }
            return r
        }
        let stale = login("www.shop.example", changed: nil), fresh = login("shop.example", changed: "2026-07-01T00:00:00Z"), sub = login("eu.shop.example", changed: "2025-01-01T00:00:00Z"), old = login("old.example", changed: nil), other = login("notshop.example", changed: nil)
        let m = BreachWatch.match([stale, fresh, sub, old, other], list)
        XCTAssertEqual(Set(m.keys), [stale.id, sub.id]); XCTAssertEqual(m[stale.id], "Shop")
        XCTAssertEqual(SecretCheck.run([stale], breached: [stale.id]).found[.breached], [stale.id])
    }
}
