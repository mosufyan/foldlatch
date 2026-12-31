import XCTest

@MainActor final class FlowTests: XCTestCase {
    let app = XCUIApplication()
    static let pin = "135790", decoy = "864209"
    override func setUp() { continueAfterFailure = false }
    override func tearDown() { if let r = testRun, r.failureCount > 0 { shot("99-failed-\(name.filter(\.isLetter).suffix(14))"); print(app.debugDescription) } }
    func shot(_ n: String) { let a = XCTAttachment(screenshot: app.screenshot()); a.name = n; a.lifetime = .keepAlways; add(a) }
    func start(_ extra: [String] = ["-reset", "-seed"]) { app.launchArguments = ["-uitest"] + extra; app.launch() }
    @discardableResult func wait(_ e: XCUIElement, _ t: Double = 12, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement { XCTAssertTrue(e.waitForExistence(timeout: t), "missing \(e)", file: file, line: line); return e }
    func type(_ p: String) { for c in p { wait(app.buttons[String(c)]).tap() }; app.buttons["Continue"].tap() }
    @discardableResult func onboard() -> String {
        wait(app.buttons["Make my vault"]); shot("01-welcome"); app.buttons["Make my vault"].tap()
        type("123456"); wait(app.staticTexts["That one is easy to guess. Try something less regular."])
        type(Self.pin); wait(app.staticTexts["Once more"]); type(Self.pin)
        wait(app.staticTexts["Your recovery key"], 20); shot("02-recovery")
        let key = app.staticTexts.allElementsBoundByIndex.map(\.label).first { $0.filter { $0 == "-" }.count == 13 || $0.count > 120 }!
        let box = app.textFields["recovery-check"]; if !box.isHittable { app.swipeUp() }
        box.tap(); box.typeText(String(key.filter { $0 != " " && $0 != "-" }.suffix(4)))
        app.swipeUp(); wait(app.buttons["I’ve saved it"]).tap()
        if app.buttons["Not now"].waitForExistence(timeout: 2) { shot("02-face"); app.buttons["Not now"].tap() } // only when a face is enrolled
        wait(app.navigationBars["Library"]); return key
    }
    func settings(_ row: String) { tab("Settings"); let b = app.buttons[row].firstMatch; for _ in 0..<5 where !b.exists || !b.isHittable { app.swipeUp() }; b.tap() }
    func tab(_ n: String) {
        if n == "Settings" { tab("Library"); let g = app.navigationBars.buttons["Settings"].firstMatch; if !g.waitForExistence(timeout: 2) { tab("Library") }; wait(g).tap(); return }
        let t = app.tabBars.buttons[n].firstMatch; (t.exists ? t : app.buttons[n].firstMatch).tap() }
    func lock() { tab("Library"); wait(app.navigationBars["Library"]); app.buttons["Lock"].firstMatch.tap(); wait(app.staticTexts["Enter your PIN"]) }

    func testRecoveryKeyCanBeSavedAsPDF() {
        start(["-reset"]); wait(app.buttons["Make my vault"]).tap(); type(Self.pin); wait(app.staticTexts["Once more"]); type(Self.pin)
        wait(app.staticTexts["Your recovery key"], 20); wait(app.buttons["save-key"]).tap()
        wait(app.staticTexts["Save your key as a file?"]); shot("k1-warning"); app.buttons["Save or print"].tap()
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 10) || app.collectionViews.cells["Save to Files"].waitForExistence(timeout: 5)); shot("k2-share")
        let close = app.buttons["Close"].firstMatch; wait(close).tap(); XCTAssertTrue(app.cells["Save to Files"].waitForNonExistence(timeout: 5), "the share sheet must close"); XCTAssertTrue(app.buttons["save-key"].isHittable); shot("k3-back")
    }
    func testLibraryViewerSearchAndTrash() {
        start(); onboard(); loaded(30)
        let photos = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Photo,'")); _ = photos.element(boundBy: 6).waitForExistence(timeout: 30); shot("03-library")
        albums(); app.staticTexts["Lisbon"].firstMatch.tap(); wait(app.navigationBars["Lisbon"]); shot("04-album"); app.navigationBars.buttons.element(boundBy: 0).tap(); wait(app.buttons["All"]).tap()
        wait(photos.firstMatch); _ = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'lease.txt'")).firstMatch.waitForExistence(timeout: 30)
        sleep(1); photos.element(boundBy: 7).tap(); wait(app.buttons["Favourite"]); let shown = wait(app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'photo-photo'")).firstMatch).identifier.dropFirst(6); XCTAssertFalse(app.staticTexts["document-text"].exists); shot("05-viewer")
        app.buttons["Favourite"].tap(); wait(app.buttons["Remove favourite"]); app.buttons.matching(identifier: "More").allElementsBoundByIndex.last { $0.isHittable }?.tap(); wait(app.buttons["Details"]).tap(); wait(app.navigationBars["Details"]); XCTAssertEqual(app.textFields["Name"].value as? String, String(shown)); shot("06-details"); app.buttons["Cancel"].tap()
        app.buttons["Trash"].firstMatch.tap(); wait(app.navigationBars["Library"])
        albums(); let bin = app.buttons["place-Recently Deleted"]; for _ in 0..<5 where !bin.isHittable { app.swipeUp() }; bin.tap(); wait(app.navigationBars["Recently Deleted"]); shot("07-trash"); app.navigationBars.buttons.element(boundBy: 0).tap()
        tab("Search"); let f = wait(app.searchFields.firstMatch); f.tap(); f.typeText("lease"); wait(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'lease.txt'")).firstMatch); shot("08-search")
    }
    /// The erase PIN wipes everything and the app opens as if new, even after it's closed and opened again.
    func testEmergencyErase() {
        start(); onboard(); loaded(30); settings("Emergency erase")
        let now = wait(app.secureTextFields["Current PIN"]); now.tap(); now.typeText(Self.pin); let a = app.secureTextFields["Erase PIN"]; a.tap(); a.typeText("520741"); let b = app.secureTextFields["Repeat erase PIN"]; b.tap(); b.typeText("520741")
        app.buttons["Set erase PIN"].tap(); wait(app.staticTexts["Your erase PIN is set"], 20); shot("e1-erase-set")
        lock(); type("975310"); wait(app.staticTexts["That PIN didn’t match."])
        type("520741"); wait(app.buttons["Make my vault"], 20); shot("e2-erased")
        app.terminate(); start([]); wait(app.buttons["Make my vault"], 20)
        onboard(); wait(app.navigationBars["Library"], 30); XCTAssertFalse(app.staticTexts["Lisbon"].waitForExistence(timeout: 3), "nothing from before is left")
    }
    func testWrongPINDecoyAndDisguise() {
        start(); onboard(); settings("Decoy vault")
        let now = wait(app.secureTextFields["Current PIN"]); now.tap(); now.typeText(Self.pin); let a = app.secureTextFields["Decoy PIN"]; a.tap(); a.typeText(Self.decoy); let b = app.secureTextFields["Repeat decoy PIN"]; b.tap(); b.typeText(Self.decoy)
        app.buttons["Create decoy vault"].tap(); wait(app.staticTexts["Your decoy vault is ready"], 20); shot("10-decoy")
        lock(); shot("11-lock"); type("975310"); wait(app.staticTexts["That PIN didn’t match."]); shot("12-wrong")
        for _ in 0..<3 { type("975310"); sleep(1) }
        type(Self.decoy); wait(app.navigationBars["Library"], 20); XCTAssertFalse(app.staticTexts["Lisbon"].waitForExistence(timeout: 2)); shot("13-decoy-library")
        tab("Settings"); wait(app.navigationBars["Settings"]); for t in ["Decoy vault", "Break-in log", "Recovery key", "Backup and space"] { let b = app.buttons[t].firstMatch; for _ in 0..<4 where !b.exists { app.swipeUp() }; XCTAssertTrue(b.exists, "the decoy must look the same: \(t)") }; shot("14-decoy-settings")
        // The decoy PIN must not reset the count: this is the fifth wrong PIN.
        lock(); type("975310"); wait(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Try again in'")).firstMatch); sleep(31)
        type(Self.pin); loaded(20)
        settings("Disguise"); cover("calculator"); shot("15-disguise")
        tab("Library"); app.buttons["Lock"].firstMatch.tap(); wait(app.buttons["÷"]); for k in ["8", "×", "7", "="] { app.buttons[k].tap() }; wait(app.staticTexts["56"]); shot("16-calculator")
        app.buttons["C"].tap(); for c in Self.pin { app.buttons[String(c)].tap() }; app.buttons["="].tap(); loaded(20)
        settings("Disguise"); cover("notes"); tab("Library"); app.buttons["Lock"].firstMatch.tap(); let f = wait(app.textFields["notes-search"]); shot("16-notes")
        app.buttons["New note"].tap(); let note = wait(app.textFields["note-text"]); note.tap(); note.typeText("Groceries\nMilk, eggs"); app.buttons["Done"].tap(); wait(app.staticTexts["Groceries"]); shot("16-notes-list")
        f.tap(); f.typeText(Self.pin + "\n"); loaded(20)
        settings("Disguise"); cover("stopwatch"); tab("Library"); app.buttons["Lock"].firstMatch.tap(); wait(app.buttons["Start"]).tap(); sleep(2); app.buttons["Lap"].tap(); shot("16-stopwatch")
        app.descendants(matching: .any)["stopwatch-time"].press(forDuration: 1.6); type(Self.pin); loaded(20)
        appearance("Light"); settings("Disguise"); cover("calculator"); tab("Library"); app.buttons["Lock"].firstMatch.tap(); wait(app.buttons["÷"]); for k in ["9", "÷", "4", "="] { app.buttons[k].tap() }; wait(app.staticTexts["2.25"]); shot("16-calculator-light")
        app.buttons["C"].tap(); for c in Self.pin { app.buttons[String(c)].tap() }; app.buttons["="].tap(); loaded(20)
        appearance("Dark"); settings("Disguise"); cover("notes"); tab("Library"); app.buttons["Lock"].firstMatch.tap(); wait(app.staticTexts["Groceries"]); shot("16-notes-dark")
        let f2 = app.textFields["notes-search"]; f2.tap(); f2.typeText(Self.pin + "\n"); loaded(20)
        appearance("Automatic"); settings("Disguise"); cover("none")
    }
    func appearance(_ a: String) { tab("Settings"); let p = app.buttons["appearance"].firstMatch; for _ in 0..<3 where !p.isHittable { app.swipeDown() }; wait(p).tap(); wait(app.buttons[a].firstMatch).tap() }
    /// Picks a cover. iOS then says the icon changed.
    func cover(_ c: String) { let b = app.buttons["cover-\(c)"]; for _ in 0..<4 where !b.isHittable { app.swipeUp() }; b.tap(); let ok = app.alerts.buttons["OK"]; if ok.waitForExistence(timeout: 4) { ok.tap() } }
    func testRecordsAlbumPINAndEveryScreen() {
        start(); let key = onboard(); loaded(30); tab("Records"); wait(app.buttons["Add"]).tap(); wait(app.buttons["Login"]).tap()
        let t = wait(app.textFields["Title"]); t.tap(); t.typeText("Bank"); let p = app.textFields["Password"]; p.tap(); p.typeText("hunter2"); app.buttons["Save"].tap()
        wait(app.staticTexts["Bank"]).tap(); XCTAssertFalse(app.staticTexts["hunter2"].exists); wait(app.buttons["Show"]).tap(); wait(app.staticTexts["hunter2"]); shot("20-record")
        tab("Tools"); wait(app.navigationBars["Tools"]); let web = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Private browser'")).firstMatch; for _ in 0..<5 where !web.exists || !web.isHittable { app.swipeUp() }; web.tap(); wait(app.navigationBars["Browser"]); shot("21-browser"); app.navigationBars.buttons.element(boundBy: 0).tap()
        tab("Library"); albums(); app.staticTexts["Papers"].firstMatch.tap(); wait(app.buttons["Album options"]).tap(); wait(app.buttons["Set a PIN"]).tap()
        // The first album PIN asks for the recovery key, which is the only other way in if the PIN is forgotten. A wrong one is refused.
        let k = key.replacingOccurrences(of: " ", with: ""), box = wait(app.textFields["album-key"]); shot("22a-recovery-first")
        box.tap(); box.typeText("AAAA-BBBB"); app.buttons["album-key-go"].tap(); wait(app.alerts.firstMatch).buttons.firstMatch.tap()
        box.tap(); box.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12) + k); app.buttons["album-key-go"].tap()
        let f = wait(app.alerts.secureTextFields.firstMatch, 20); f.typeText("482160"); app.alerts.buttons["Set"].tap(); wait(app.staticTexts["This album has its own PIN"], 30); shot("22-album-gate")
        // A wrong PIN keeps it shut, the right one opens it.
        type("111111"); wait(app.staticTexts["That PIN didn’t match."], 20); sleep(2)
        type("482160"); wait(app.staticTexts["An empty sheet"], 30)
        // Forgotten: shut again, then the recovery key removes the PIN and opens the album.
        app.buttons["Album options"].tap(); wait(app.buttons["Close album"]).tap(); wait(app.staticTexts["This album has its own PIN"]); wait(app.buttons["album-forgot"]).tap()
        let again = wait(app.textFields["album-key"]); shot("22b-forgot"); again.tap(); again.typeText(k); app.buttons["album-key-go"].tap(); wait(app.staticTexts["An empty sheet"], 30)
        app.buttons["Album options"].tap(); wait(app.buttons["Set a PIN"]); XCTAssertFalse(app.buttons["Remove PIN"].exists, "the PIN is gone"); shot("22c-rescued")
        // The recovery key is known now, so a new PIN is asked for straight away.
        app.buttons["Set a PIN"].tap(); let g = wait(app.alerts.secureTextFields.firstMatch); g.typeText("482160"); app.alerts.buttons["Set"].tap(); wait(app.staticTexts["This album has its own PIN"], 30)
        type("482160"); wait(app.staticTexts["An empty sheet"], 30); app.navigationBars.buttons.element(boundBy: 0).tap()
        tab("Settings"); shot("23-settings")
        for (row, title) in [("Change PIN", "Change PIN"), ("Break-in log", "Break-in log"), ("Private sharing", "Private sharing"), ("Backup and space", "Backup and space"), ("Recovery key", "Recovery key"), ("How Foldlatch protects you", "Protection"), ("Crash reports", "Crash reports")] { settings(row); wait(app.navigationBars[title]); shot("24-\(title)"); app.navigationBars.buttons.element(boundBy: 0).tap(); wait(app.navigationBars["Settings"]) }
    }
    /// Photos go into a PIN album from the Library and come out again, and a locked album can only be deleted, for good, from its own menu.
    func testPINAlbumMovesAndDeletingALockedAlbum() {
        start(["-reset", "-seed"]); let key = onboard().replacingOccurrences(of: " ", with: ""); loaded(30); sleep(6); albums(); wait(app.buttons["album-Lisbon"], 20).tap()
        wait(app.buttons["Album options"]).tap(); wait(app.buttons["Set a PIN"]).tap(); let box = wait(app.textFields["album-key"]); wait(app.buttons["album-key-new"]); shot("lk0-key-or-new")
        box.tap(); box.typeText(key); app.buttons["album-key-go"].tap(); let f = wait(app.alerts.secureTextFields.firstMatch, 30); f.typeText("482160"); app.alerts.buttons["Set"].tap(); wait(app.staticTexts["This album has its own PIN"], 40); shot("lk1-locked")
        // Cancelled first: nothing is lost, and the album is still shut.
        wait(app.buttons["album-gate-menu"]).tap(); wait(app.buttons["album-erase"]); shot("lk2-menu"); app.buttons["album-erase"].tap(); wait(app.alerts["Delete this album forever?"]); shot("lk3-warning"); app.alerts.buttons["Cancel"].tap(); wait(app.staticTexts["This album has its own PIN"])
        type("482160"); let inside = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Photo,'")).firstMatch; wait(inside, 30); shot("lk4-open")
        // One photo comes out of it from the viewer.
        let before = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Photo,'")).count; inside.tap(); wait(app.buttons["More"].firstMatch); tapFront("More"); wait(app.buttons["Move to album"]).tap(); wait(app.buttons["No album"]).tap(); sleep(3)
        app.terminate(); start([]); wait(app.staticTexts["Enter your PIN"], 30); type(Self.pin); loaded(40); albums(); wait(app.buttons["album-Lisbon"], 20).tap(); wait(app.staticTexts["This album has its own PIN"], 20); type("482160"); wait(inside, 30)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Photo,'")).count, before - 1, "one photo left the album, the others are still readable")
        app.buttons["Album options"].tap(); wait(app.buttons["Close album"]).tap(); wait(app.staticTexts["This album has its own PIN"])
        app.buttons["album-gate-menu"].tap(); wait(app.buttons["album-erase"]).tap(); wait(app.alerts["Delete this album forever?"]).buttons["Delete forever"].tap()
        // The phone's passcode comes first, which a walkthrough can't type. Backing out of it leaves the album as it was. AlbumSealTests covers the deleting.
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard"), asks = system.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Passcode for'")).firstMatch
        wait(asks, 20); whole("lk5-passcode-first"); system.coordinate(withNormalizedOffset: .init(dx: 0.095, dy: 0.1)).tap(); sleep(2)
        if !app.staticTexts["This album has its own PIN"].exists { app.activate() }; if app.staticTexts["Enter your PIN"].waitForExistence(timeout: 3) { type(Self.pin); loaded(40); albums(); wait(app.buttons["album-Lisbon"], 20).tap() }
        wait(app.staticTexts["This album has its own PIN"], 20); type("482160"); wait(inside, 30)
    }
    func testLocksWhenLeavingAndLockout() {
        start(); onboard(); XCUIDevice.shared.press(.home); sleep(1); app.activate(); wait(app.staticTexts["Enter your PIN"])
        for _ in 0..<5 { type("975310"); sleep(1) }
        wait(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Try again in'")).firstMatch); shot("30-lockout")
        app.terminate(); start([]); wait(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Try again in'")).firstMatch)
        type(Self.pin); XCTAssertFalse(app.navigationBars["Library"].waitForExistence(timeout: 2)); sleep(30); type(Self.pin); wait(app.navigationBars["Library"], 20)
    }
    /// Widgets, Siri and Control Centre all arrive this way. None may get past the lock, and the request is carried out after it.
    func testWidgetLinksMeetTheLock() {
        start(); onboard(); loaded(30); lock(); let phone = XCUIDevice.shared.system // app.open would start the app again
        phone.open(URL(string: "foldlatch://import")!); wait(app.staticTexts["Enter your PIN"]); XCTAssertFalse(app.navigationBars["Library"].exists); XCTAssertFalse(app.navigationBars["Photos"].exists); shot("40-link-locked")
        type(Self.pin); let picker = app.buttons["Cancel"].firstMatch; wait(picker, 25); sleep(2); shot("41-link-picker"); picker.tap(); wait(app.navigationBars["Library"])
        phone.open(URL(string: "foldlatch://nonsense?x=%00../..")!); wait(app.navigationBars["Library"]); phone.open(URL(string: "foldlatch://lock")!); sleep(1); shot("42-link-lock")
    }
    /// The same screens at the largest text size, in light mode and on its side.
    func testHugeTextAndLandscape() {
        start(["-reset", "-seed", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]); defer { XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.appearance = .light; onboard(); loaded(30); shot("50-huge-library"); tab("Settings"); shot("51-huge-settings"); tab("Library"); app.buttons["Lock"].firstMatch.tap(); wait(app.staticTexts["Enter your PIN"]); shot("52-huge-lock")
        XCUIDevice.shared.orientation = .landscapeLeft; sleep(1); shot("53-side-lock"); type(Self.pin); loaded(20); shot("54-side-library")
    }
    func fill(_ label: String, _ text: String) { let f = app.descendants(matching: .any).matching(identifier: "field-\(label)").firstMatch; for _ in 0..<14 where !f.exists || !f.isHittable { nudge(up: !f.exists || f.frame.midY > app.frame.midY / 2) }; f.tap(); f.typeText(text) }
    /// Scrolls a little. A full swipe can carry a field past the top, where the list drops it.
    func nudge(up: Bool) { let a = app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: up ? 0.42 : 0.28)), b = app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: up ? 0.28 : 0.42)); a.press(forDuration: 0.05, thenDragTo: b) }
    func testSecretsFromStartToFinish() {
        start(["-reset"]); onboard(); tab("Records"); wait(app.staticTexts["Passwords, keys and notes"]); shot("60-records-empty")
        app.buttons["Add"].tap(); shot("61-kinds"); wait(app.buttons["Login"]).tap(); let t = wait(app.textFields["Title"]); t.tap(); t.typeText("GitHub"); fill("Website", "https://github.com"); fill("Username", "ana")
        app.buttons["Make a strong one"].firstMatch.tap(); let made = wait(app.staticTexts["generated"]).label; XCTAssertGreaterThanOrEqual(made.count, 20); shot("62-generator"); app.buttons["Use"].tap()
        fill("One-time code", "GEZDGNBVGY3TQOJQ"); shot("63-editor"); app.buttons["Save"].tap(); let row = wait(app.staticTexts["GitHub"]); sleep(1); row.tap(); if !app.navigationBars["GitHub"].waitForExistence(timeout: 8) { row.tap() }; wait(app.navigationBars["GitHub"], 20)
        XCTAssertFalse(app.staticTexts[made].exists); shot("64-hidden"); app.buttons["Show"].firstMatch.tap(); wait(app.staticTexts[made]); shot("65-shown"); XCUIDevice.shared.press(.home); app.activate()
        if app.staticTexts["Enter your PIN"].waitForExistence(timeout: 5) { type(Self.pin) }; tab("Records"); XCTAssertFalse(app.staticTexts[made].exists)
        if app.navigationBars["GitHub"].exists { app.navigationBars.buttons.element(boundBy: 0).tap() }
        for (kind, name) in [("API key", "Payments"), ("Secure note", "Garage"), ("Login", "Old shop")] { wait(app.buttons["Add"]).tap(); wait(app.buttons[kind]).tap(); let t = wait(app.textFields["Title"]); t.tap(); t.typeText(name); if kind == "Login" { fill("Password", "qwerty1") } else if kind == "API key" { fill("API key", "sk-test-1") }; app.buttons["Save"].tap(); wait(app.staticTexts[name]) }
        shot("66-records"); app.staticTexts["Password check"].firstMatch.tap(); wait(app.staticTexts["Easy to guess"]); XCTAssertTrue(app.descendants(matching: .any)["score-ring"].exists); shot("67-check"); app.navigationBars.buttons.element(boundBy: 0).tap()
        tab("Search"); let f = wait(app.searchFields.firstMatch); f.tap(); f.typeText("payments"); wait(app.staticTexts["Payments"]); shot("68-search-records")
    }
    /// Needs the local server: `npm run dev` in server/. The printed link is then opened in a browser.
    func testShareByLink() {
        start(["-reset"]); onboard(); tab("Records"); wait(app.buttons["Add"]).tap(); wait(app.buttons["API key"]).tap(); let t = wait(app.textFields["Title"]); t.tap(); t.typeText("Payments"); fill("API key", "sk-test-4471"); app.buttons["Save"].tap(); wait(app.staticTexts["Payments"]).tap()
        let b = app.buttons["Share by link"]; for _ in 0..<4 where !b.exists || !b.isHittable { app.swipeUp() }; b.tap(); let e = wait(app.descendants(matching: .any).matching(identifier: "link-email").firstMatch); shot("70-link"); e.tap(); e.typeText("ben@example.com"); app.swipeUp()
        XCTAssertFalse(app.switches["Also ask for a password"].exists, "a record can't go without a password"); let pw = wait(app.textFields["link-password"]); XCTAssertGreaterThan((pw.value as? String ?? "").count, 12, "and one is already suggested"); pw.tap(); pw.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: (pw.value as? String ?? "").count + 2)); pw.typeText("password"); wait(app.staticTexts["link-password-weak"].exists ? app.staticTexts["link-password-weak"] : app.descendants(matching: .any)["link-password-weak"].firstMatch); XCTAssertFalse(app.buttons["Seal and make the link"].isEnabled); shot("70-weak"); pw.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 10)); pw.typeText("maple river 4471"); app.swipeUp()
        wait(app.buttons["Seal and make the link"]).tap(); wait(app.staticTexts["Sealed"], 20); print("LINK \(app.staticTexts["link-text"].label)")
        // Right after sealing, the password is there to send on its own.
        for _ in 0..<3 where !app.buttons["link-password-send"].exists { app.swipeUp() }; wait(app.buttons["link-password-send"]); XCTAssertTrue(app.staticTexts["maple river 4471"].exists); shot("71-sealed"); app.buttons["Done"].tap()
        app.navigationBars.buttons.element(boundBy: 0).tap(); wait(app.buttons["More"]).tap(); wait(app.buttons["Links you’ve shared"]).tap(); wait(app.staticTexts["ben@example.com"]); sleep(1)
        // In the history it stays hidden until Face ID or the passcode.
        wait(app.buttons["link-password-show"]); XCTAssertFalse(app.staticTexts["maple river 4471"].exists); shot("72-links")
        XCTAssertTrue(app.descendants(matching: .any)["share-dashboard"].exists); XCTAssertTrue(app.staticTexts["link shared"].exists)
    }
    /// Searches until the item is ready, since words in new photos take a moment to be read, and opens it.
    private func open(_ query: String, _ label: String) {
        let hit = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch; tab("Search"); let f = wait(app.searchFields.firstMatch)
        for _ in 0..<8 { f.tap(); let clear = f.buttons["Clear text"]; if clear.exists { clear.tap(); f.tap() }; f.typeText(query + "\n"); if hit.waitForExistence(timeout: 6) { break } }
        wait(hit).tap(); wait(app.buttons["Close"], 20)
    }
    private func share(_ way: String) { wait(app.buttons["viewer-share"], 20).tap(); wait(app.buttons[way]).tap(); wait(app.navigationBars[way]) }
    private func flip(_ s: XCUIElement) {
        // The tab bar floats over the end of a page, and would take the tap.
        let bar = app.tabBars.firstMatch; for _ in 0..<4 where bar.exists && bar.isHittable && s.frame.maxY > bar.frame.minY - 8 { app.swipeUp(velocity: 400); sleep(1) }
        s.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
    }
    private func anything(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
    /// The place is offered only for something that has one, and is left out unless it's turned on.
    func testSendPrivatelyLeavesThePlaceOut() {
        start(); onboard(); loaded(30); open("receipt", "Photo,"); share("Send privately"); let sw = app.switches["send-place"]; reach(sw); XCTAssertEqual(sw.value as? String, "0", "left out unless they say so")
        XCTAssertTrue(app.staticTexts["The place is left out of the copy you send. Yours keeps it."].exists); flip(sw); wait(app.staticTexts["They’ll be able to see where it was taken."]); XCTAssertEqual(sw.value as? String, "1"); shot("sp1-on"); tapFront("Cancel")
        // It isn't remembered for the next time.
        share("Send privately"); reach(sw); XCTAssertEqual(sw.value as? String, "0"); tapFront("Cancel"); gone(app.navigationBars["Send privately"]); tapFront("Close")
        open("lease", "lease.txt"); share("Send privately"); XCTAssertFalse(sw.waitForExistence(timeout: 5), "a text file has no place"); shot("sp2-none")
    }
    func testCopyTheWords() {
        start(); onboard(); loaded(30); open("receipt", "Photo,"); tapFront("More"); wait(app.buttons["Copy the words"]).tap(); let t = wait(app.textViews["words-text"], 30)
        XCTAssertTrue((t.value as? String ?? "").contains("4471"), "read: \(t.value ?? "")"); let copy = wait(app.buttons["words-copy"]); XCTAssertEqual(copy.label, "Copy all"); copy.tap(); wait(app.buttons["Copied for 1 minute"]); shot("cw1-copied"); app.buttons["Done"].firstMatch.tap(); gone(t)
    }
    /// Word and RTF files are laid out as pages in the viewer, and their words can be copied.
    func testOfficeFilesOpenInTheViewer() {
        start(["-reset", "-seed", "-office"]); onboard(); loaded(30)
        for (query, file, words) in [("moving", "moving.docx", "van at nine"), ("allotment", "allotment.rtf", "garlic in November")] {
            open(query, file); wait(anything("office-page"), 60); XCTAssertFalse(anything("office-failed").exists); sleep(1); shot("of-\(query)")
            tapFront("More"); wait(app.buttons["Copy the words"]).tap(); let t = wait(app.textViews["words-text"], 30); XCTAssertTrue((t.value as? String ?? "").contains(words), "read: \(t.value ?? "")"); app.buttons["Done"].firstMatch.tap(); gone(t); tapFront("Close")
        }
    }
    /// The card shows when a backup is due, leads to Backup, and stays away once hidden, even after the app is closed.
    func testBackupReminder() {
        let card = anything("backup-reminder"); start(); onboard(); loaded(30); sleep(6); XCTAssertFalse(card.exists, "a new vault isn't nagged")
        start(["-reset", "-seed", "-backupdue"]); onboard(); loaded(30); wait(card, 40); XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Time for a backup'")).firstMatch.exists); shot("br1-card")
        app.buttons["backup-reminder-open"].tap(); wait(app.navigationBars["Backup and space"]); back(); wait(card); app.buttons["backup-reminder-hide"].tap(); gone(card); shot("br2-hidden")
        app.terminate(); start([]); wait(app.staticTexts["Enter your PIN"], 20); type(Self.pin); loaded(30); sleep(2); XCTAssertFalse(card.exists, "still hidden")
    }
    /// Runs, repeats, pairs, keypad lines and dates are refused when the vault is made.
    func testEasyPINsAreRefused() {
        start(["-reset"]); wait(app.buttons["Make my vault"]).tap()
        for p in ["111111", "112233", "123321", "258046", "147258", "010190"] { type(p); wait(app.staticTexts["That one is easy to guess. Try something less regular."]); sleep(1); XCTAssertFalse(app.staticTexts["Once more"].exists, "\(p) was taken") }
        shot("wp1-refused"); type(Self.pin); wait(app.staticTexts["Once more"])
    }
    // MARK: Every screen that is new or changed, photographed for review.
    func testNewScreensLight() { newScreens("nl") }
    func testNewScreensDark() { newScreens("nd", dark: true) }
    func testNewScreensHuge() { newScreens("nh", extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]) }
    func testNewScreensHugeDark() { newScreens("nx", dark: true, extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]) }
    private func newScreens(_ k: String, dark: Bool = false, extra: [String] = []) {
        func far(_ e: XCUIElement) { reach(e, 25) }
        func up(_ e: XCUIElement) { for _ in 0..<14 where !e.exists || !e.isHittable { app.swipeDown(velocity: 700) }; wait(e) }
        XCUIDevice.shared.appearance = dark ? .dark : .light; defer { XCUIDevice.shared.appearance = .light }
        start(["-reset", "-seed", "-shared", "-sharedmore", "-breached", "-office", "-backupdue"] + extra); onboard(); loaded(60); wait(anything("backup-reminder"), 60); sleep(1); shot("\(k)01-backup-card")
        open("receipt", "Photo,"); share("Send privately"); far(app.switches["send-place"]); shot("\(k)02-send-privately"); tapFront("Cancel"); wait(app.buttons["viewer-share"])
        tapFront("More"); wait(app.buttons["Copy the words"]); shot("\(k)03-viewer-more"); app.buttons["Copy the words"].tap(); wait(app.textViews["words-text"], 30); sleep(1); shot("\(k)04-words"); app.buttons["Done"].firstMatch.tap(); gone(app.textViews["words-text"])
        share("Share by link"); let pw = app.textFields["link-password"]; far(pw); replace(pw, "password"); let weak = anything("link-password-weak"); wait(weak); shot("\(k)05-link-weak")
        let ask = app.switches["Also ask for a password"]; up(ask); flip(ask); wait(app.staticTexts["Send without a password?"]); shot("\(k)06-link-asks"); leaveDialog("Keep it on", "Turn off the password"); tapFront("Cancel"); gone(app.navigationBars["Share by link"]); tapFront("Close")
        open("moving", "moving.docx"); wait(anything("office-page"), 60); sleep(1); shot("\(k)07-word-file"); tapFront("Close")
        tab("Records"); let check = app.staticTexts["Password check"].firstMatch; far(check); check.tap(); wait(app.navigationBars["Password check"]); let watch = app.switches["breach-watch"]; far(watch); flip(watch); sleep(2); let hit = app.staticTexts["forum.example"].firstMatch; up(hit); shot("\(k)08-password-check")
        hit.tap(); wait(app.staticTexts["Forum was breached"]); shot("\(k)09-breach-notice"); let delete = app.buttons["Delete record"]; far(delete); delete.tap(); wait(app.staticTexts["It waits in Recently Deleted for 30 days."]); shot("\(k)10-delete-record"); app.buttons["Delete"].firstMatch.tap(); wait(app.navigationBars["Password check"]); back()
        wait(app.navigationBars["Records"]); app.buttons["More"].firstMatch.tap(); let trash = app.buttons["Recently Deleted"]
        // In very large text the menu itself scrolls.
        for _ in 0..<6 where !trash.exists || !trash.isHittable { app.coordinate(withNormalizedOffset: .init(dx: 0.4, dy: 0.55)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: .init(dx: 0.4, dy: 0.2))); sleep(1) }
        wait(trash).tap(); wait(app.buttons["Put back forum.example"]); shot("\(k)11-recently-deleted"); back()
        tab("Tools"); let pdf = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'PDF'")).firstMatch; far(pdf); let bar = app.tabBars.firstMatch; for _ in 0..<4 where bar.exists && pdf.frame.maxY > bar.frame.minY - 8 { app.swipeUp(velocity: 400); sleep(1) }; pdf.tap()
        pick(2); app.buttons["Next"].tap(); wait(app.textFields["pdf-name"], 30); sleep(2); wait(app.buttons["Save"]).tap(); wait(app.buttons["pdf-save-now"]); sleep(1); shot("\(k)12-pdf-save"); let red = app.textFields["pdf-redact"]; far(red); red.tap(); red.typeText("Zebra\n"); shot("\(k)13-pdf-words"); app.buttons["pdf-save-now"].tap()
        wait(app.alerts["Some words weren’t found"], 60); shot("\(k)14-pdf-not-found")
    }
    /// A photo may go without a password, but only after a yes. Nothing is sealed here, so no server is needed.
    func testPhotoLinkAsksBeforeDroppingThePassword() {
        start(["-reset", "-seed"]); onboard(); loaded(30); let photos = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Photo,'")); _ = photos.element(boundBy: 8).waitForExistence(timeout: 30); app.swipeUp(); wait(photos.firstMatch); sleep(2); photos.element(boundBy: 0).tap()
        wait(app.buttons["viewer-share"], 20).tap(); wait(app.buttons["Share by link"]).tap(); let e = wait(app.descendants(matching: .any)["link-email"].firstMatch); e.tap(); e.typeText("ben@example.com, ana@example.com"); wait(app.staticTexts["Once for each person."])
        let sw = app.switches["Also ask for a password"], pw = app.textFields["link-password"], go = app.buttons["Seal and make the link"]; reach(sw); XCTAssertEqual(sw.value as? String, "1", "a password is on by default"); XCTAssertTrue(pw.exists)
        sw.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap(); wait(app.staticTexts["Send without a password?"]); shot("vp1-asks"); XCTAssertEqual(sw.value as? String, "1", "still on until they say so")
        app.buttons["Turn off the password"].firstMatch.tap(); gone(pw); XCTAssertEqual(sw.value as? String, "0"); reach(go); XCTAssertTrue(go.isEnabled, "a photo may go without one"); shot("vp2-off")
        // On again brings a strong one back, and an easy one is refused for a photo too.
        for _ in 0..<3 where !sw.isHittable { app.swipeDown(velocity: 400) }; sw.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap(); wait(pw); XCTAssertGreaterThan((pw.value as? String ?? "").count, 12)
        replace(pw, "password"); wait(app.descendants(matching: .any)["link-password-weak"].firstMatch); XCTAssertFalse(go.exists && go.isEnabled, "an easy password makes no link"); shot("vp3-weak")
        wait(app.buttons["Make one that’s easy to say"]).tap(); gone(app.descendants(matching: .any)["link-password-weak"].firstMatch); reach(go); XCTAssertTrue(go.isEnabled)
    }
    /// A photo shared by link from the viewer: the sheet stays, and ends on the link. Needs the local server, as above.
    func testViewerLinkKeepsItsSheet() { linkFromViewer(["-reset", "-seed"]) }
    private func linkFromViewer(_ args: [String]) {
        start(args); onboard(); loaded(30); let photos = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Photo,'")); _ = photos.element(boundBy: 8).waitForExistence(timeout: 30); app.swipeUp(); wait(photos.firstMatch); sleep(2); photos.element(boundBy: 0).tap()
        wait(app.buttons["viewer-share"], 20).tap(); wait(app.buttons["Share by link"]).tap(); let e = wait(app.descendants(matching: .any).matching(identifier: "link-email").firstMatch); e.tap(); e.typeText("ben@example.com"); app.swipeUp(); shot("vl1-form")
        wait(app.buttons["Seal and make the link"]).tap(); shot("vl2-sealing"); XCTAssertEqual(app.state, .runningForeground, "the app stays open while it seals")
        wait(app.staticTexts["Sealed"], 40); shot("vl3-sealed"); XCTAssertTrue(app.staticTexts["link-text"].label.contains("#"))
        // A change to the vault leaves the viewer on the photo being looked at: two along, not back at the first.
        wait(app.buttons["Done"]).tap(); sleep(1); app.swipeLeft(); sleep(1); app.swipeLeft(); sleep(1); let day = app.navigationBars.staticTexts.firstMatch.label
        wait(app.buttons["Favourite"]).tap(); wait(app.buttons["Remove favourite"]); sleep(1); XCTAssertEqual(app.navigationBars.staticTexts.firstMatch.label, day, "still on the same photo"); XCTAssertTrue(app.buttons["Remove favourite"].exists); shot("vl4-favourite")
        app.buttons["Remove favourite"].tap(); wait(app.buttons["Favourite"]); wait(app.buttons["Close"]).tap(); wait(app.buttons["Collections"])
    }
    func reach(_ e: XCUIElement, _ tries: Int = 6) { for _ in 0..<tries where !e.exists || !e.isHittable { app.swipeUp(velocity: 600) }; wait(e) }
    /// Goes round again if something is left: in very large text the end of a long word is out of sight, so the first tap lands in its middle.
    func replace(_ f: XCUIElement, _ text: String) {
        for _ in 0..<4 where f.value as? String != text { f.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5)).tap(); f.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: (f.value as? String ?? "").count + 2)); f.typeText(text) }
        XCTAssertEqual(f.value as? String, text)
    }
    private func entry(_ name: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch }
    private func record(_ title: String, _ fields: [(String, String)]) { wait(app.buttons["Add"].firstMatch).tap(); wait(app.buttons["Login"]).tap(); let t = wait(app.textFields["Title"]); t.tap(); t.typeText(title); for (k, v) in fields { fill(k, v) }; app.buttons["Save"].tap(); wait(app.staticTexts[title]) }
    private var binEmpty: XCUIElement { app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'The trash is empty'")).firstMatch }
    /// A deleted record leaves the list, Search and the codes at once, comes back whole, and can be deleted for good.
    func testRecordsRecentlyDeleted() {
        func delete() { let row = app.staticTexts["Paperboat"].firstMatch; reach(row); row.tap(); reach(app.buttons["Delete record"]); app.buttons["Delete record"].tap(); wait(app.staticTexts["It waits in Recently Deleted for 30 days."]); shot("rd1-asks"); app.buttons["Delete"].firstMatch.tap(); wait(app.navigationBars["Records"]); gone(app.staticTexts["Paperboat"]) }
        func bin() { app.buttons["More"].firstMatch.tap(); wait(app.buttons["Recently Deleted"]).tap(); wait(app.navigationBars["Recently Deleted"]) }
        func search(finds: Bool) {
            tab("Search"); let f = wait(app.searchFields.firstMatch); f.tap(); let clear = f.buttons["Clear text"]; if clear.exists { clear.tap(); f.tap() }; f.typeText("paperboat\n")
            if finds { wait(app.staticTexts["Paperboat"]) } else { wait(app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'No Results'")).firstMatch); XCTAssertFalse(app.staticTexts["Paperboat"].exists) }
            tab("Records"); wait(app.navigationBars["Records"])
        }
        start(["-reset"]); onboard(); tab("Records"); bin(); wait(binEmpty); back()
        record("Paperboat", [("Username", "ana"), ("Password", "lantern-crane-river-42"), ("One-time code", "GEZDGNBVGY3TQOJQ")])
        let codes = entry("Two-factor codes"); XCTAssertTrue(wait(codes).label.contains("1 account"), codes.label); search(finds: true)
        delete(); XCTAssertFalse(codes.label.contains("account"), "its codes are gone too: \(codes.label)"); search(finds: false)
        bin(); wait(app.buttons["Put back Paperboat"]); XCTAssertFalse(app.staticTexts["lantern-crane-river-42"].exists, "only names show"); shot("rd2-bin"); app.buttons["Put back Paperboat"].tap(); wait(binEmpty); back()
        wait(app.staticTexts["Paperboat"]); XCTAssertTrue(codes.label.contains("1 account"), "back with its codes"); search(finds: true)
        delete(); bin(); wait(app.buttons["Delete Paperboat forever"]).tap(); wait(app.staticTexts["This can’t be undone."]); shot("rd3-forever"); wait(app.buttons["Delete forever"].firstMatch).tap(); wait(binEmpty); back(); search(finds: false)
    }
    /// The button opens the private browser at the saved site. Without a connection it still gets there: shop.example answers nobody.
    func testChangePasswordOnTheSite() {
        start(["-reset"]); onboard(); tab("Records"); record("Paperboat", [("Website", "https://shop.example"), ("Password", "qwerty1")])
        // An easy password says so at the top of the login, with the button beside it.
        app.staticTexts["Paperboat"].firstMatch.tap(); wait(app.staticTexts["Easy to guess"]); let go = wait(app.buttons["change-on-site"].firstMatch); shot("cp1-notice"); XCTAssertFalse(app.buttons["breach-done"].exists, "nothing about a breach when there was none"); go.tap()
        wait(app.navigationBars["Browser"], 30); let a = wait(app.textFields["Search or enter an address"]); let shown = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in MainActor.assumeIsolated { (a.value as? String ?? "").contains("shop.example") || self.app.staticTexts["Opening shop.example"].exists } }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [shown], timeout: 20), .completed, "it goes to the saved site"); shot("cp2-browser"); if app.alerts.firstMatch.waitForExistence(timeout: 3) { app.alerts.buttons.firstMatch.tap() }; back(); wait(app.navigationBars["Paperboat"]); back()
        // Nothing to open without a site.
        record("Lanternfish", [("Password", "qwerty1")]); app.staticTexts["Lanternfish"].firstMatch.tap(); wait(app.staticTexts["Easy to guess"]); XCTAssertFalse(app.buttons["change-on-site"].exists)
    }
    /// A login on the breached list says so, from the Guide's Try it as well, until its owner says the password was changed.
    func testBreachNotice() {
        start(["-reset", "-seed", "-breached"]); onboard(); loaded(30); tab("Tools"); wait(app.buttons["guide"]).tap(); let page = app.buttons["guide-breach"]; reach(page, 14); page.tap(); wait(app.buttons["how-it-works"]).tap(); sleep(1); reach(app.buttons["Try it"].firstMatch); app.buttons["Try it"].firstMatch.tap()
        wait(app.navigationBars["Password check"]); XCTAssertFalse(app.staticTexts["Site was breached"].exists, "nothing is looked up until it’s turned on"); let watch = app.switches["breach-watch"]; reach(watch); flip(watch)
        let hit = app.staticTexts["forum.example"].firstMatch; for _ in 0..<4 where !hit.exists || !hit.isHittable { app.swipeDown(velocity: 500); sleep(1) }; wait(hit, 20); wait(app.staticTexts["Site was breached"]); shot("bn1-check"); hit.tap()
        wait(app.navigationBars["forum.example"]); wait(app.staticTexts["Forum was breached"]); wait(app.buttons["change-on-site"].firstMatch); shot("bn2-login"); app.buttons["breach-done"].tap(); gone(app.staticTexts["Forum was breached"]); XCTAssertFalse(app.buttons["breach-done"].exists)
        back(); wait(app.navigationBars["Password check"]); gone(app.staticTexts["Site was breached"]); shot("bn3-cleared")
    }
    func testSharedVaultAndPeopleScreens() {
        start(["-reset", "-seed", "-shared"]); onboard(); tab("Records"); wait(app.staticTexts["Home Wi-Fi"], 25); app.buttons["More"].firstMatch.tap(); wait(app.buttons["Shared vaults"]).tap(); shot("80-shared"); wait(app.staticTexts["Family"]).tap(); wait(app.staticTexts["Can edit"], 15); sleep(1); shot("81-family")
        settings("Private sharing"); wait(app.buttons["Show my code"]); shot("82-people"); app.buttons["Show my code"].tap(); wait(app.images["Your code"]); shot("83-code"); app.navigationBars.buttons.element(boundBy: 0).tap(); app.navigationBars.buttons.element(boundBy: 0).tap()
        settings("Siri and AI assistants"); wait(app.staticTexts["Turn Siri away"]); shot("84-siri")
    }
    func testExpiring() {
        start(["-reset", "-seed", "-expiry"]); onboard(); loaded(30); tab("Records")
        let entry = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Expiring'")).firstMatch; for _ in 0..<3 where !entry.isHittable { app.swipeUp() }; wait(entry); XCTAssertTrue(entry.label.contains("Passport")); shot("e0-records"); entry.tap()
        wait(app.navigationBars["Expiring"]); wait(app.staticTexts["Passport"]); XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Ends in 2'")).firstMatch.exists); shot("e1-list")
        let look = app.buttons["Look through my documents"]; for _ in 0..<3 where !look.isHittable { app.swipeUp() }; look.tap()
        wait(app.staticTexts["Found in your documents"], 30); wait(app.staticTexts["Driving licence"]); shot("e2-found")
        app.buttons["Remind me"].firstMatch.tap(); gone(app.staticTexts["Found in your documents"]); for _ in 0..<3 { app.swipeDown() }
        wait(app.staticTexts["Driving licence"]); shot("e3-added")
        addUIInterruptionMonitor(withDescription: "notifications") { a in a.buttons["Allow"].exists ? (a.buttons["Allow"].tap(), true).1 : false }
        let sw = app.switches["expiry-remind"]; sw.switches.firstMatch.exists ? sw.switches.firstMatch.tap() : sw.tap()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard"); if springboard.buttons["Allow"].waitForExistence(timeout: 5) { springboard.buttons["Allow"].tap() }
        app.staticTexts["Coming up"].firstMatch.tap(); sleep(1); XCTAssertEqual(sw.value as? String, "1"); shot("e4-remind")
    }
    /// Trusted contact from a checked chat, a private voice note, and breach alerts in the password check.
    func testSafetyExtras() {
        chat(["-chatchecked", "-passkeys"]); let ana = app.buttons["talk-Ana"]; wait(ana, 30); ana.tap(); wait(app.buttons["chat-more"]).tap()
        let make = app.buttons["trust-make"]; for _ in 0..<4 where !make.isHittable { app.swipeUp() }; wait(make); XCTAssertTrue(make.isEnabled); shot("x1-trust-section"); make.tap()
        wait(app.staticTexts["Time to refuse"]); XCTAssertTrue(app.navigationBars["Trusted contact"].exists); shot("x2-trust-setup"); app.buttons["Cancel"].firstMatch.tap(); wait(make); app.buttons["Done"].firstMatch.tap(); back()
        tab("Library"); loaded(30); app.buttons["Add"].firstMatch.tap(); wait(app.buttons["Voice note"]).tap(); wait(app.staticTexts["Private voice note"]); shot("x3-voice"); app.buttons["Cancel"].firstMatch.tap()
        tab("Records"); let check = app.staticTexts["Password check"].firstMatch; for _ in 0..<3 where !check.isHittable { app.swipeUp() }; check.tap()
        let watch = app.switches["breach-watch"]; for _ in 0..<4 where !watch.isHittable { app.swipeUp() }; wait(watch); XCTAssertEqual(watch.value as? String, "0", "off until they choose it"); shot("x4-breach")
    }
    /// The Library behaves like Photos: newest at the bottom, pinch to zoom, collections below, swipe a photo down to close it.
    /// The map switch: Apple's detailed map by default, and the map drawn on the phone when it's turned off. Both show the photos.
    func testMapDetailedAndPrivate() {
        start(["-reset", "-seed"]); onboard(); tab("Library"); loaded(); albums()
        let map = app.buttons["pinned-Map"]; wait(map).tap(); wait(app.navigationBars["Map"]); wait(app.buttons["map-bunch"].firstMatch, 30); sleep(4); shot("m1-detailed")
        back(); tab("Settings"); let sw = app.switches["detailed-map"]; for _ in 0..<8 where !sw.exists || !sw.isHittable { app.swipeUp() }
        wait(sw); XCTAssertEqual(sw.value as? String, "1", "the detailed map is on unless turned off"); shot("m2-setting-on"); sw.switches.firstMatch.tap(); XCTAssertEqual(sw.value as? String, "0"); sleep(1); shot("m3-setting-off")
        tab("Library"); albums(); for _ in 0..<4 where !map.isHittable { app.swipeDown() }; wait(map).tap(); wait(app.navigationBars["Map"]); wait(app.buttons["map-bunch"].firstMatch, 20); sleep(1); shot("m4-private")
        app.buttons["map-bunch"].firstMatch.tap(); wait(app.buttons["Done"]); app.buttons["Done"].tap(); back()
        tab("Settings"); for _ in 0..<8 where !sw.exists || !sw.isHittable { app.swipeUp() }; wait(sw).switches.firstMatch.tap(); XCTAssertEqual(sw.value as? String, "1")
    }
    func testPhotosLibrary() {
        start(["-reset", "-seed"]); onboard(); tab("Library"); let tiles = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Photo,'")); wait(tiles.firstMatch, 30); sleep(3); shot("l1-library")
        var grid: XCUIElement { tiles.element(boundBy: 1) }
        grid.pinch(withScale: 0.45, velocity: -1.5); sleep(1); shot("l2-zoomed-out")
        grid.pinch(withScale: 0.45, velocity: -1.5); sleep(1); shot("l3-tiny")
        grid.pinch(withScale: 2.6, velocity: 1.5); sleep(1); grid.pinch(withScale: 2.6, velocity: 1.5); sleep(1); grid.pinch(withScale: 2.6, velocity: 1.5); sleep(1); shot("l4-zoomed-in")
        grid.pinch(withScale: 0.6, velocity: -1); sleep(1)
        app.buttons["Months"].tap(); sleep(2); shot("l4b-months")
        let card = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'period-'")).firstMatch
        card.press(forDuration: 1.2); wait(app.buttons["Automatic photo"]); shot("l4e-cover-menu"); app.buttons["Automatic photo"].tap(); sleep(2); shot("l4f-cover-auto")
        card.press(forDuration: 1.2); wait(app.buttons["Choose a few photos…"]).tap(); let pick = app.buttons.matching(identifier: "cover-choice"); wait(pick.firstMatch); pick.element(boundBy: 0).tap(); pick.element(boundBy: 1).tap(); if pick.count > 2 { pick.element(boundBy: 2).tap() }; shot("l4g-cover-picker"); app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Use '")).firstMatch.tap(); sleep(2); shot("l4h-cover-few")
        card.press(forDuration: 1.2); wait(app.buttons["Colour"]).tap(); sleep(1); app.buttons["Years"].tap(); sleep(2); shot("l4c-years")
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'period-'")).firstMatch.tap(); sleep(2); shot("l4d-back-to-all")
        app.buttons["Collections"].tap(); sleep(2); shot("l5-collections")
        let videos = app.buttons["place-Videos"]; for _ in 0..<6 where !videos.isHittable { app.swipeUp() }; wait(videos); shot("l5b-collections-lower"); videos.tap()
        wait(app.navigationBars["Videos"]); sleep(1); shot("l6-videos"); back()
        let map = app.buttons["pinned-Map"]; for _ in 0..<4 where !map.isHittable { app.swipeDown() }; wait(map).tap(); wait(app.navigationBars["Map"]); let bunch = app.buttons["map-bunch"].firstMatch; wait(bunch, 20); sleep(1); shot("l6b-map")
        app.buttons.matching(identifier: "map-bunch").firstMatch.pinch(withScale: 1.6, velocity: 2); sleep(1); shot("l6c-map-closer"); wait(app.buttons.matching(identifier: "map-bunch").firstMatch).tap(); wait(app.buttons["Done"]); sleep(1); shot("l6d-map-photos"); app.buttons["Done"].tap(); back()
        app.buttons["All"].tap(); sleep(2)
        let tile = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Photo,'")).firstMatch; wait(tile).tap(); wait(app.buttons["Close"]); sleep(1); shot("l7-viewer")
        let pic = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)); pic.press(forDuration: 0.05, thenDragTo: app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
        gone(app.buttons["Close"]); shot("l8-closed")
    }
    func testTravelMode() {
        start(["-reset", "-seed", "-passkeys"]); let key = onboard(); tab("Library"); loaded(30)
        settings("Travel mode"); wait(app.navigationBars["Travel mode"]); shot("t0-setup")
        let f = wait(app.textFields["travel-key"]); f.tap(); f.typeText("AAAA-BBBB"); app.buttons["Set up travel mode"].tap(); wait(app.alerts.firstMatch).buttons.firstMatch.tap()
        f.tap(); f.press(forDuration: 1.1); if app.menuItems["Select All"].waitForExistence(timeout: 2) { app.menuItems["Select All"].tap() }; f.typeText(XCUIKeyboardKey.delete.rawValue + key.replacingOccurrences(of: " ", with: ""))
        app.buttons["Set up travel mode"].tap(); wait(app.staticTexts["Albums to leave behind"], 20); shot("t1-choose")
        app.switches.matching(NSPredicate(format: "label BEGINSWITH 'Lisbon'")).firstMatch.switches.firstMatch.tap()
        let recs = app.switches.matching(NSPredicate(format: "label BEGINSWITH 'Passwords and records'")).firstMatch; for _ in 0..<3 where !recs.isHittable { app.swipeUp() }; recs.switches.firstMatch.tap()
        let go = app.buttons["Leave them behind"].firstMatch; for _ in 0..<3 where !go.isHittable { app.swipeUp() }; go.tap()
        wait(app.sheets.buttons["Leave them behind"].firstMatch.exists ? app.sheets.buttons["Leave them behind"].firstMatch : app.buttons.matching(identifier: "Leave them behind").element(boundBy: 1)).tap()
        wait(app.alerts.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Done.'")).firstMatch, 30); shot("t2-done"); app.alerts.buttons["OK"].tap()
        wait(app.staticTexts["Left behind"]); shot("t3-away")
        tab("Library"); albums(); gone(app.staticTexts["Lisbon"]); XCTAssertTrue(app.staticTexts["Papers"].exists); shot("t4-albums")
        tab("Records"); let pk = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Passkeys'")).firstMatch; wait(pk); XCTAssertFalse(pk.label.contains("2 passkeys"), "the logins left too"); shot("t5-records")
        settings("Travel mode"); let b = wait(app.textFields["travel-key"]); b.tap(); b.typeText(key.replacingOccurrences(of: " ", with: ""))
        let back = app.buttons["Bring them back"]; for _ in 0..<3 where !back.isHittable { app.swipeUp() }; back.tap()
        wait(app.alerts.staticTexts["Everything is back."], 30); app.alerts.buttons["OK"].tap(); shot("t6-back")
        tab("Library"); albums(); wait(app.staticTexts["Lisbon"]); XCTAssertLessThan(app.staticTexts["Lisbon"].frame.minX, app.staticTexts["Papers"].frame.minX, "back in its old place"); shot("t7-albums-back")
    }
    func testPasskeys() {
        start(["-reset", "-seed", "-passkeys"]); onboard(); tab("Records")
        let entry = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Passkeys'")).firstMatch; wait(entry, 30); XCTAssertTrue(entry.label.contains("2 passkeys")); shot("p0-records"); entry.tap()
        wait(app.navigationBars["Passkeys"]); wait(app.staticTexts["bank.example"]); wait(app.staticTexts["shop.example"]); shot("p1-list")
        let f = app.searchFields.firstMatch; for _ in 0..<2 where !f.exists { app.swipeDown() }; f.tap(); f.typeText("shop"); sleep(1); XCTAssertFalse(app.staticTexts["bank.example"].exists); shot("p2-search")
        app.staticTexts["shop.example"].firstMatch.tap(); wait(app.staticTexts["Passkey"]); shot("p3-login"); app.navigationBars.buttons.element(boundBy: 0).tap()
        let clear = app.searchFields.firstMatch.buttons["Clear text"]; if clear.waitForExistence(timeout: 3) { clear.tap() }; XCTAssertTrue(app.staticTexts["1 of 2"].exists || app.staticTexts["2 passkeys"].exists)
        let bank = wait(app.staticTexts["bank.example"]); bank.press(forDuration: 1.2); wait(app.buttons["Delete passkey"]).tap(); wait(app.sheets.buttons["Delete passkey"].firstMatch.exists ? app.sheets.buttons["Delete passkey"].firstMatch : app.buttons["Delete passkey"].firstMatch).tap()
        gone(app.staticTexts["bank.example"]); wait(app.staticTexts["shop.example"]); shot("p4-deleted")
    }
    func testCardsAndBanking() {
        start(["-reset"]); onboard(); tab("Records"); wait(app.staticTexts["Cards and banking"]).tap(); wait(app.buttons["Add a card"]); shot("90-cards-empty"); app.buttons["Add a card"].tap()
        fill("Name on card", "Ana Silva"); fill("Number", "4111111111111112"); wait(app.staticTexts["Check this number. A digit looks wrong."]); app.typeText(XCUIKeyboardKey.delete.rawValue + "1"); fill("Expires", "04/29"); fill("PIN", "4321"); shot("91-card-editor")
        for _ in 0..<4 where !app.textFields["Title"].isHittable { app.swipeDown() }; let t = app.textFields["Title"]; t.tap(); t.typeText("Everyday"); app.buttons["Save"].tap()
        wait(app.buttons["Add"]).tap(); wait(app.buttons["Bank account"]).tap(); let u = wait(app.textFields["Title"]); u.tap(); u.typeText("Savings"); fill("Account number", "12345678901"); app.buttons["Save"].tap()
        let card = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Everyday'")).firstMatch; wait(card); wait(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Savings'")).firstMatch); shot("92-cards"); XCTAssertFalse(app.debugDescription.contains("41111111")); card.tap(); wait(app.buttons["Edit"]); shot("93-card")
    }
    func tool(_ n: String) { let b = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", n)).firstMatch; for _ in 0..<5 where !b.exists || !b.isHittable { app.swipeUp() }; let bar = app.tabBars.firstMatch; if bar.exists, b.frame.maxY > bar.frame.minY - 8 { app.swipeUp(velocity: 400); sleep(1) }; b.tap() }
    /// Waits until something has left the screen.
    /// The vault has opened on the Library: its Years · Months · All · Collections bar is there, and so are photos.
    func loaded(_ t: Double = 30) { wait(app.buttons["Collections"], t); _ = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Photo,'")).firstMatch.waitForExistence(timeout: t) }
    /// Albums live under Collections, as in Photos.
    func albums() { wait(app.buttons["Collections"], 20).tap(); sleep(1) }
    func gone(_ e: XCUIElement, _ t: TimeInterval = 10) { XCTAssertTrue(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: e)], timeout: t) == .completed, "still showing") }
    func back() { app.navigationBars.buttons.element(boundBy: 0).tap() }
    func testToolsAndQuickCover() {
        start(["-reset"]); onboard(); tab("Tools"); wait(app.navigationBars["Tools"]); shot("a0-tools"); tool("Link"); let f = wait(app.descendants(matching: .any).matching(identifier: "check-text").firstMatch); f.tap(); f.typeText("https://paypa1.com/login"); app.buttons["Check"].tap(); wait(app.staticTexts["Don’t open this"]); shot("a1-link"); XCTAssertFalse(app.buttons["Open in the private browser"].exists); back()
        tool("Message"); let m = wait(app.descendants(matching: .any).matching(identifier: "check-text").firstMatch); m.tap(); m.typeText("Your parcel is held. Pay the fee at http://bit.ly/x1 and share the OTP"); app.buttons["Check"].tap(); wait(app.staticTexts["Don’t open this"]); shot("a2-message"); back()
        tool("Who can get in"); wait(app.navigationBars["Who can get in"]); shot("a3-access"); back(); tool("Can you get back in"); shot("a4-recovery"); back(); tool("A call or message"); wait(app.staticTexts["Stop and hang up"]); shot("a5-call"); back(); tool("Someone is threatening"); wait(app.staticTexts["Don’t pay"]); shot("a6-threat"); back()
        settings("Slow down big changes"); wait(app.buttons["Slow down big changes"]).tap(); wait(app.buttons["Start the one-hour wait"]); shot("a7-slow"); back(); settings("Change PIN"); wait(app.buttons["Start the one-hour wait"]); back()
        settings("Quick cover"); let s = app.switches["Lock when I turn the phone over"]; wait(s); s.switches.firstMatch.tap(); let t = wait(app.switches["Then show something ordinary"]); t.switches.firstMatch.tap(); wait(app.buttons["Try it"]); shot("a8-cover-settings"); for _ in 0..<3 where !app.buttons["Try it"].isHittable { app.swipeUp() }; app.buttons["Try it"].tap()
        let a = wait(app.descendants(matching: .any).matching(identifier: "cover-address").firstMatch); XCTAssertFalse(app.tabBars.firstMatch.exists); sleep(4); shot("a9-cover"); a.press(forDuration: 1.5); wait(app.staticTexts["Enter your PIN"])
    }
    func testTwoFactorCodesAndPasswordSettings() {
        start(["-reset"]); onboard(); tab("Records"); wait(app.staticTexts["Two-factor codes"]).tap(); wait(app.buttons["Scan a QR code"]); shot("b0-codes-empty"); app.buttons["Add"].tap(); wait(app.buttons["Type a setup key"]).tap(); let k = wait(app.textFields["Key from the site"]); k.tap(); k.typeText("GEZDGNBVGY3TQOJQ"); app.buttons["Next"].tap()
        wait(app.buttons["Make a new login"]); shot("b1-add-code"); app.buttons["Make a new login"].tap(); wait(app.buttons["Done"]); shot("b2-code-saved"); app.buttons["Done"].tap(); wait(app.buttons["Two-factor code"]); shot("b3-codes")
        app.launchArguments = ["-uitest"]; app.open(URL(string: "otpauth://totp/Shop:ana?secret=GEZDGNBVGY3TQOJQ&issuer=Shop")!); wait(app.staticTexts["Enter your PIN"], 20); type(Self.pin); wait(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Shop")).firstMatch, 20); shot("b4-code-link"); app.buttons["Cancel"].tap(); settings("Passwords and codes"); wait(app.navigationBars["Passwords and codes"]); shot("b5-autofill")
    }
    /// Every studio screen, driven as a person would.
    func testPhotoStudio() {
        start(); onboard(); loaded(30); let photos = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Photo,'")); _ = photos.element(boundBy: 8).waitForExistence(timeout: 30); XCTAssertTrue(app.navigationBars.buttons["Take a photo or video"].exists); app.swipeUp(); wait(photos.firstMatch); sleep(2); photos.element(boundBy: 0).tap(); wait(app.buttons["Edit"]).tap()
        wait(app.descendants(matching: .any)["editor-photo"], 20); shot("c0-editor"); app.buttons["Improve automatically"].tap(); wait(app.sliders["slider-Exposure"]).adjust(toNormalizedSliderPosition: 0.65); XCTAssertTrue(app.buttons["Undo"].isEnabled); shot("c1-adjust")
        for t in ["looks", "crop", "hide", "mend", "mark", "area", "curve", "colours"] {
            let b = app.buttons["tool-\(t)"]; if ["area", "curve", "colours"].contains(t) { drag(0.9, 0.93, 0.1, 0.93); sleep(1) }; wait(b).tap()
            switch t { case "looks": wait(app.buttons["look-dusk"]).tap(); XCTAssertTrue(app.buttons["look-dusk"].isSelected); case "crop": app.buttons["Turn"].tap(); app.buttons["Square"].tap(); app.buttons["Mirror"].tap(); case "hide": app.buttons["Find private details"].tap(); wait(app.buttons["hide-places"], 30).tap(); sleep(1); shot("c2-hide-signs"); XCTAssertFalse(app.buttons["hide-background"].exists, "no people, so no background choice"); drag(0.35, 0.3, 0.6, 0.4); case "mend": app.descendants(matching: .any)["editor-photo"].tap(); case "mark": drag(0.3, 0.45, 0.7, 0.5); case "area": app.buttons["Add an area"].tap(); case "curve": drag(0.5, 0.78, 0.45, 0.74); default: app.sliders["slider-Hue"].adjust(toNormalizedSliderPosition: 0.8) }
            sleep(1); shot("c2-\(t)")
        }
        app.buttons["Undo"].tap(); app.buttons["Redo"].tap(); app.buttons["Save"].tap(); wait(app.buttons["Save as a copy"]).tap(); wait(app.buttons["Favourite"], 30); shot("c3-saved"); app.buttons["Close"].tap(); wait(app.navigationBars["Library"])
    }
    func drag(_ x: Double, _ y: Double, _ u: Double, _ v: Double) { app.coordinate(withNormalizedOffset: .init(dx: x, dy: y)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: .init(dx: u, dy: v))) }
    /// The one that can be touched, when a screen underneath has a button with the same name.
    func tapFront(_ t: String) { let q = app.buttons.matching(identifier: t); wait(q.firstMatch); (q.allElementsBoundByIndex.last { $0.isHittable } ?? q.firstMatch).tap() }
    func pick(_ n: Int) { let p = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Photo,'")); wait(p.element(boundBy: n - 1), 30); for k in 0..<n { p.element(boundBy: k).tap() } }
    func testCollageAndFileTools() {
        start(); onboard(); loaded(30); sleep(6); tab("Tools"); shot("d0-tools"); tool("Collage"); pick(5); app.buttons["Next"].tap(); wait(app.descendants(matching: .any)["piece-0"], 20); shot("d1-collage"); app.buttons["Layout"].tap(); wait(app.buttons["Layout 3"]).tap(); shot("d2-layout"); app.buttons["Shape"].tap(); app.buttons["Story"].tap(); app.buttons["Style"].tap(); app.buttons["Night"].tap(); app.sliders["slider-Corners"].adjust(toNormalizedSliderPosition: 0.5); shot("d3-style")
        app.buttons["Words"].tap(); let f = app.textFields["collage-caption"]; f.tap(); f.typeText("Lisbon, just us\n"); app.descendants(matching: .any)["piece-1"].tap(); wait(app.buttons["Swap"]); shot("d4-piece"); app.buttons["Edit photo"].tap(); wait(app.descendants(matching: .any)["editor-photo"], 20); tapFront("Done"); sleep(2); wait(app.buttons["Swap"]); tapFront("Done"); tapFront("Save"); wait(app.staticTexts["It’s in your vault"], 40); shot("d5-made"); tapFront("Done"); back()
        tool("PDF"); pick(3); app.buttons["Next"].tap(); wait(app.textFields["pdf-name"], 20); sleep(2); shot("d6-pdf"); app.buttons["Page 1 options"].tap(); wait(app.buttons["Hide something"]).tap(); wait(app.descendants(matching: .any)["pdf-page"], 20); drag(0.3, 0.4, 0.7, 0.5); shot("d7-pdf-hide"); tapFront("Done"); wait(app.buttons["Save"]).tap(); wait(app.buttons["pdf-save-now"]).tap(); gone(app.textFields["pdf-name"], 30); back()
        tool("Smaller copies"); pick(2); app.buttons["Next"].tap(); wait(app.buttons["Make 2 smaller copies"]).tap(); wait(app.buttons["Done"], 30); shot("d8-smaller"); app.buttons["Done"].tap(); wait(app.navigationBars["Smaller copies"])
    }
    func testPDFSignCropAndLock() {
        start(); onboard(); loaded(30); sleep(6); tab("Tools"); tool("PDF"); pick(2); app.buttons["Next"].tap(); wait(app.textFields["pdf-name"], 20); sleep(2)
        app.buttons["Page 1 options"].tap(); wait(app.buttons["Fill and sign"]).tap(); wait(app.descendants(matching: .any)["sign-page"], 20)
        app.buttons["sign-add-signature"].tap(); let pad = wait(app.descendants(matching: .any)["signature-pad"])
        for (a, b) in [((0.15, 0.6), (0.4, 0.3)), ((0.4, 0.3), (0.6, 0.65)), ((0.6, 0.65), (0.85, 0.35))] { pad.coordinate(withNormalizedOffset: .init(dx: a.0, dy: a.1)).press(forDuration: 0.05, thenDragTo: pad.coordinate(withNormalizedOffset: .init(dx: b.0, dy: b.1))) }
        shot("p1-signature"); app.buttons["signature-add"].tap(); wait(app.descendants(matching: .any)["mark-signature"])
        app.buttons["sign-add-words"].tap(); let w = wait(app.alerts.textFields.firstMatch); w.typeText("Ana Lima"); app.buttons["Add"].tap(); wait(app.descendants(matching: .any)["mark-words"])
        app.buttons["sign-add-date"].tap(); XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "mark-words").count, 2)
        app.buttons["Larger"].tap(); shot("p2-signed"); app.buttons["sign-done"].tap()
        app.buttons["Page 1 options"].tap(); wait(app.buttons["Crop"]).tap(); let c = wait(app.descendants(matching: .any)["crop-corner-3"], 20); c.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: .init(dx: 0.6, dy: 0.55))); shot("p3-crop"); app.buttons["crop-done"].tap()
        sleep(1); shot("p4-pages"); wait(app.buttons["Save"]).tap(); wait(app.buttons["pdf-out-pages"]).tap(); app.switches["pdf-numbers"].tap()
        let m = app.textFields["pdf-watermark"]; m.tap(); m.typeText("For the lease only\n")
        let red = wait(app.textFields["pdf-redact"]); red.tap(); red.typeText("Lisbon, 4471\n"); app.switches["pdf-redact-details"].coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap(); XCTAssertTrue(app.switches["pdf-clean"].exists); shot("p4b-privacy"); app.swipeUp()
        let lock = wait(app.switches["pdf-locks"]); lock.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap(); wait(app.secureTextFields["pdf-password"]); XCTAssertFalse(app.buttons["pdf-save-now"].isEnabled, "no saving with an empty password")
        wait(app.buttons["pdf-suggest"]).tap(); sleep(1)
        shot("p5-save"); XCTAssertTrue(app.buttons["pdf-save-now"].isEnabled); app.buttons["pdf-save-now"].tap()
        // "Lisbon" is only the album’s name, not on these pages, so that is said before anything is saved.
        let alert = wait(app.alerts["Some words weren’t found"], 60); XCTAssertTrue(alert.staticTexts.matching(NSPredicate(format: "label CONTAINS '“Lisbon”'")).firstMatch.exists); XCTAssertFalse(app.staticTexts["2 files saved to your vault"].exists); shot("p5b-not-found"); alert.buttons["Save anyway"].tap(); wait(app.staticTexts["2 files saved to your vault"], 60); shot("p6-saved"); wait(app.navigationBars["PDF"], 30)
    }
    /// A word that isn't on the pages is named before anything is saved. Going back keeps what was typed, and saving anyway still works.
    func testPDFWordsNotFound() {
        start(); onboard(); loaded(30); sleep(6); tab("Tools"); tool("PDF"); pick(2); app.buttons["Next"].tap(); wait(app.textFields["pdf-name"], 20); sleep(2)
        wait(app.buttons["Save"]).tap(); let red = app.textFields["pdf-redact"]; reach(red); red.tap(); red.typeText("Zebra\n"); app.buttons["pdf-save-now"].tap()
        let alert = wait(app.alerts["Some words weren’t found"], 60); XCTAssertTrue(alert.staticTexts.matching(NSPredicate(format: "label CONTAINS '“Zebra”'")).firstMatch.exists); shot("pn1-not-found"); XCTAssertFalse(app.staticTexts["Saved to your vault"].exists, "nothing is saved yet")
        alert.buttons["Go back"].tap(); reach(red); XCTAssertEqual(red.value as? String, "Zebra", "what was typed is still there"); shot("pn2-back"); app.buttons["pdf-save-now"].tap()
        wait(app.alerts["Some words weren’t found"], 60).buttons["Save anyway"].tap(); wait(app.staticTexts["Saved to your vault"], 60); wait(app.navigationBars["PDF"], 30)
    }
    /// Cancel asks only when something would be lost, and Keep editing keeps it.
    func testLeavingStudioToolsWithChanges() {
        func cancel() { tapFront("Cancel") }
        func asks(_ n: String) { cancel(); wait(app.staticTexts["Leave without saving?"]); shot("ls-\(n)"); wait(app.buttons["Discard changes"].firstMatch) }
        func untouched(_ bar: String) { cancel(); XCTAssertFalse(app.buttons["Discard changes"].waitForExistence(timeout: 2), "\(bar): nothing changed, so nothing is asked"); wait(app.navigationBars[bar]) }
        start(); onboard(); loaded(30); sleep(6); tab("Tools"); tool("PDF")
        pick(2); app.buttons["Next"].tap(); let name = wait(app.textFields["pdf-name"], 20); sleep(2); untouched("PDF")
        pick(2); app.buttons["Next"].tap(); wait(name, 20); sleep(2); app.buttons["Page 1 options"].tap(); wait(app.buttons["Turn"]).tap(); sleep(1); asks("pdf"); stay(); XCTAssertTrue(name.exists, "still here"); asks("pdf-2"); app.buttons["Discard changes"].firstMatch.tap(); wait(app.navigationBars["PDF"]); back()
        tool("Collage"); pick(3); app.buttons["Next"].tap(); wait(app.buttons["scene-cork"], 60); sleep(2); untouched("Collage")
        pick(3); app.buttons["Next"].tap(); wait(app.buttons["scene-cork"], 60).tap(); sleep(2); asks("collage"); stay(); XCTAssertTrue(app.buttons["scene-cork"].exists); asks("collage-2"); app.buttons["Discard changes"].firstMatch.tap(); wait(app.navigationBars["Collage"]); back()
        tool("Clip"); pick(3); app.buttons["Next"].tap(); wait(app.buttons["clip-style-0"]).tap(); wait(app.buttons["clip-piece-2"], 30); sleep(2); app.buttons["Motion"].tap(); app.buttons["Slide"].tap(); sleep(1); asks("story"); stay(); XCTAssertTrue(app.buttons["clip-piece-2"].exists); asks("story-2"); app.buttons["Discard changes"].firstMatch.tap(); gone(app.buttons["clip-piece-2"])
    }
    /// Keep editing. Where iOS shows the question as a bubble it has no such button, and a tap outside means the same.
    private func stay() { leaveDialog("Keep editing", "Discard changes") }
    private func leaveDialog(_ keep: String, _ other: String) { let k = app.buttons[keep].firstMatch; if k.exists { k.tap() } else { app.coordinate(withNormalizedOffset: app.keyboards.firstMatch.exists ? .init(dx: 0.02, dy: 0.5) : .init(dx: 0.5, dy: 0.95)).tap() }; gone(app.buttons[other]) }
    /// Uses the Foldlatch website, which has photos and videos, so it needs the internet.
    func testBrowserSavesPhotosByPicture() {
        start(); onboard(); tab("Tools"); wait(app.navigationBars["Tools"]); tool("Private browser"); wait(app.navigationBars["Browser"])
        let a = app.textFields["Search or enter an address"]; a.tap(); a.typeText("http://neverssl.com\n")
        wait(app.staticTexts["This page isn’t encrypted"], 30); XCTAssertFalse(app.buttons["Open it anyway"].exists, "unencrypted pages are never opened"); shot("w0-unencrypted"); app.buttons["Go back"].tap()
        a.tap(); a.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 80) + "vault.mohammedsufyan.com\n"); wait(app.webViews.firstMatch, 30); sleep(8); app.buttons["browser-save-media"].tap()
        let items = app.buttons.matching(identifier: "page-item"); wait(items.element(boundBy: 3), 30); sleep(6); shot("w1-grid")
        XCTAssertTrue(app.buttons["page-album"].label.contains("From the web"))
        XCTAssertTrue(app.navigationBars.staticTexts.matching(NSPredicate(format: "label CONTAINS 'photo' OR label CONTAINS 'video'")).firstMatch.exists)
        let kinds = app.segmentedControls["page-kind"]; if kinds.exists { kinds.buttons.element(boundBy: 2).tap(); sleep(1); shot("w1-videos"); XCTAssertTrue(items.firstMatch.label.hasPrefix("Video")); kinds.buttons.element(boundBy: 0).tap() }
        for k in 0..<3 { items.element(boundBy: k).tap(); XCTAssertTrue(items.element(boundBy: k).isSelected, "the one that was tapped is the one chosen") }; shot("w2-chosen")
        wait(app.buttons["Save 3 items"]).tap(); gone(app.buttons["page-save"], 180); shot("w3-saved")
        app.buttons["browser-save-media"].tap(); wait(items.element(boundBy: 0), 30); XCTAssertTrue(app.buttons["page-album"].label.contains("From the web"), "remembers where things go"); app.buttons["Cancel"].tap()
        tab("Library"); albums(); let web = app.staticTexts["From the web"].firstMatch; reach(web); web.tap(); wait(app.navigationBars["From the web"]); let kept = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Video' OR label BEGINSWITH 'Photo'")); wait(kept.element(boundBy: 2), 20); XCTAssertEqual(kept.count, 3, "all three are in the vault"); shot("w4-kept")
    }
    private func openFilm(_ more: [String] = []) {
        start(["-reset", "-browserfilm"] + more); onboard(); tab("Tools"); wait(app.navigationBars["Tools"]); tool("Private browser"); wait(app.navigationBars["Browser"])
        wait(app.webViews.buttons["Start film"], 60).tap(); wait(app.buttons["browser-video"], 20).tap()
        wait(app.buttons["player-play"], 20)
    }
    private func whole(_ n: String) { let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); a.name = n; a.lifetime = .keepAlways; add(a) }
    /// Every control is on screen, reachable and clear of the others.
    private func laidOut(_ ids: [String], _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        let screen = app.windows.firstMatch.frame
        var seen: [(String, CGRect)] = []
        for id in ids {
            let e = app.buttons[id]
            XCTAssertTrue(e.waitForExistence(timeout: 5), "\(what): \(id) missing", file: file, line: line)
            let f = e.frame
            XCTAssertTrue(screen.insetBy(dx: -1, dy: -1).contains(f), "\(what): \(id) off screen at \(f) in \(screen)", file: file, line: line)
            XCTAssertTrue(e.isHittable, "\(what): \(id) can't be tapped", file: file, line: line)
            for (o, g) in seen { XCTAssertFalse(f.insetBy(dx: 1, dy: 1).intersects(g), "\(what): \(id) overlaps \(o)", file: file, line: line) }
            seen.append((id, f))
        }
    }
    private var playerKeys: [String] { ["player-close", "player-mute", "player-back", "player-play", "player-forward", "player-talk", "player-speed"] + (UIDevice.current.userInterfaceIdiom == .phone ? ["player-rotate"] : []) }
    private func turn(to o: UIDeviceOrientation) {
        XCUIDevice.shared.orientation = o
        let wide = o.isLandscape
        for _ in 0..<20 { let f = app.windows.firstMatch.frame; if (f.width > f.height) == wide { break }; usleep(250_000) }
        usleep(800_000)
        let f = app.windows.firstMatch.frame; XCTAssertEqual(f.width > f.height, wide, "the app turned")
    }
    /// The newest screens at the largest text size, light and dark: everything can still be read and reached.
    func testNewScreensInHugeText() {
        let huge = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]; defer { XCUIDevice.shared.appearance = .dark }
        XCUIDevice.shared.appearance = .light; start(["-reset", "-browserfilm"] + huge); onboard(); tab("Tools"); let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Private browser'")).firstMatch
        // The page is several times as long at this size.
        for _ in 0..<25 where !row.exists || !row.isHittable || row.frame.maxY > app.tabBars.firstMatch.frame.minY - 8 { app.swipeUp(velocity: 700) }; row.tap(); wait(app.webViews.buttons["Start film"], 60).tap(); wait(app.buttons["browser-video"], 20).tap(); wait(app.buttons["player-play"], 20); whole("h1-player")
        app.buttons["player-talk"].tap(); wait(app.buttons["audio-hi"]); whole("h2-languages"); app.buttons["audio-hi"].tap(); for _ in 0..<8 where !app.buttons["subtitles-hi"].isHittable { app.swipeUp() }; app.buttons["subtitles-hi"].tap(); whole("h3-subtitles")
        let last = app.buttons["spoken-ja"]; for _ in 0..<8 where !last.isHittable || last.frame.maxY > app.buttons["talk-done"].frame.minY { app.swipeUp(velocity: 500) }; XCTAssertTrue(last.isHittable, "the last language can be reached"); whole("h4-end"); app.buttons["talk-done"].tap()
        if app.buttons["Play"].waitForExistence(timeout: 2) { app.buttons["player-play"].tap() }; wait(app.staticTexts["player-subtitle"], 20); whole("h5-subtitle"); app.terminate()
        start(["-reset", "-seed"] + huge); let key = onboard().replacingOccurrences(of: " ", with: ""); loaded(30); sleep(6); albums(); let a = app.buttons["album-Lisbon"]; for _ in 0..<8 where !a.exists || !a.isHittable { app.swipeUp() }; a.tap()
        wait(app.buttons["Album options"]).tap(); let set = wait(app.buttons["Set a PIN"]); for _ in 0..<4 where !set.isHittable { app.swipeUp() }; set.tap(); wait(app.navigationBars["Recovery key first"]); whole("h6-key-light")
        let box = app.textFields["album-key"]; for _ in 0..<8 where !box.exists || !box.isHittable { app.swipeUp() }; box.tap(); box.typeText(key); let go = app.buttons["album-key-go"]; for _ in 0..<8 where !go.exists || !go.isHittable { app.windows.firstMatch.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5)).press(forDuration: 0.05, thenDragTo: app.windows.firstMatch.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.2))) }; XCUIDevice.shared.appearance = .dark; sleep(3); whole("h7-key-dark"); go.tap()
        let f = wait(app.alerts.secureTextFields.firstMatch, 30); f.typeText("482160"); app.alerts.buttons["Set"].tap(); wait(app.staticTexts["This album has its own PIN"], 40); whole("h8-gate")
    }
    func testBrowserVideoPlayerAndLanguages() {
        defer { XCUIDevice.shared.orientation = .portrait }
        openFilm()
        laidOut(playerKeys, "portrait"); whole("v1-player")
        app.buttons["player-forward"].tap(); app.buttons["player-back"].tap()
        app.buttons["player-play"].tap(); wait(app.buttons["Play"]); app.buttons["player-play"].tap(); wait(app.buttons["Pause"])
        app.buttons["player-mute"].tap(); wait(app.buttons["Sound on"])
        app.buttons["player-speed"].tap(); wait(app.buttons["1.5×"]).tap(); wait(app.buttons["player-speed"])
        XCTAssertEqual(app.buttons["player-speed"].value as? String, "1.5×")
        app.buttons["player-talk"].tap(); wait(app.buttons["audio-off"]); XCTAssertTrue(app.buttons["audio-off"].isSelected); XCTAssertTrue(app.buttons["subtitles-off"].isSelected)
        XCTAssertFalse(app.buttons["player-play"].exists, "the player waits behind the languages")
        app.buttons["audio-hi"].tap(); XCTAssertTrue(app.buttons["audio-hi"].isSelected); XCTAssertTrue(app.buttons["subtitles-off"].isSelected, "subtitles are chosen on their own")
        app.buttons["subtitles-hi"].tap(); XCTAssertTrue(app.buttons["subtitles-hi"].isSelected)
        laidOut(["audio-off", "audio-hi", "audio-en", "subtitles-off", "subtitles-hi", "subtitles-en", "spoken-off", "talk-done"], "languages")
        whole("v2-languages")
        app.buttons["talk-done"].tap()
        // The clip may have run out by now. Playing it again starts the translation again too.
        if app.buttons["Play"].waitForExistence(timeout: 2) { app.buttons["player-play"].tap() }
        wait(app.staticTexts["player-subtitle"], 20); whole("v3-subtitle")
        turn(to: .landscapeLeft); laidOut(playerKeys, "landscape"); whole("v4-landscape")
        app.buttons["player-talk"].tap(); wait(app.buttons["subtitles-hi"]); laidOut(["audio-off", "audio-hi", "subtitles-off", "subtitles-hi", "spoken-off", "talk-done"], "landscape languages"); whole("v5-languages-landscape")
        app.buttons["audio-off"].tap(); app.buttons["subtitles-off"].tap(); app.buttons["talk-done"].tap()
        turn(to: .landscapeRight); laidOut(playerKeys, "other landscape")
        if UIDevice.current.userInterfaceIdiom == .phone {
            app.buttons["player-rotate"].tap()
            for _ in 0..<20 where app.windows.firstMatch.frame.width > app.windows.firstMatch.frame.height { usleep(250_000) }
            XCTAssertLessThan(app.windows.firstMatch.frame.width, app.windows.firstMatch.frame.height, "the rotate button turns the player upright")
        }
        turn(to: .portrait)
        wait(app.buttons["player-close"]).tap(); wait(app.navigationBars["Browser"])
    }
    func testBrowserVideoKeptInThePage() {
        defer { XCUIDevice.shared.orientation = .portrait }
        openFilm(["-browserpage"])
        laidOut(playerKeys, "page portrait"); whole("w1-page"); filled("page portrait")
        app.buttons["player-play"].tap(); wait(app.buttons["Play"]); app.buttons["player-play"].tap(); wait(app.buttons["Pause"])
        app.buttons["player-forward"].tap(); app.buttons["player-mute"].tap(); wait(app.buttons["Sound on"])
        if UIDevice.current.userInterfaceIdiom == .phone { app.buttons["player-rotate"].tap() } else { turn(to: .landscapeLeft) }
        for _ in 0..<20 where app.windows.firstMatch.frame.width < app.windows.firstMatch.frame.height { usleep(250_000) }
        XCTAssertGreaterThan(app.windows.firstMatch.frame.width, app.windows.firstMatch.frame.height, "the rotate button turns the player sideways")
        usleep(800_000); laidOut(playerKeys, "page landscape"); whole("w2-page-landscape"); filled("page landscape")
        app.buttons["player-close"].tap()
        turn(to: .portrait); wait(app.navigationBars["Browser"]); whole("w3-page-back")
        XCTAssertTrue(app.webViews.buttons["Start film"].exists)
    }
    /// None of the page shows around the video at the screen's edges.
    private func filled(_ what: String) {
        guard let img = XCUIScreen.main.screenshot().image.cgImage else { return XCTFail("no picture") }
        let ctx = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let w = CGFloat(img.width), h = CGFloat(img.height)
        for (x, y) in [(w * 0.3, 6), (w * 0.3, h - 7), (6, h * 0.3), (w - 7, h * 0.3)] {
            ctx.draw(img, in: CGRect(x: -x, y: -y, width: w, height: h))
            let px = ctx.data!.assumingMemoryBound(to: UInt8.self), r = Int(px[0]), g = Int(px[1]), b = Int(px[2])
            XCTAssertFalse(r > 110 && abs(r - g) < 6 && abs(g - b) < 6, "\(what): the page shows at \(x), \(y)")
            XCTAssertFalse(r > 200 && g < 80, "\(what): the site's header shows at \(x), \(y)")
        }
    }
    func testBrowserScrubShowsWhereItGoes() {
        defer { XCUIDevice.shared.orientation = .portrait }
        openFilm()
        let bar = wait(app.descendants(matching: .any)["player-position"])
        let before = app.descendants(matching: .any)["player-position"].value as? String
        bar.coordinate(withNormalizedOffset: .init(dx: 0.05, dy: 0.5)).press(forDuration: 0.2, thenDragTo: bar.coordinate(withNormalizedOffset: .init(dx: 0.8, dy: 0.5)))
        sleep(1)
        XCTAssertNotEqual(app.descendants(matching: .any)["player-position"].value as? String, before)
        app.terminate()
        openFilm(["-holdscrub"])
        wait(app.images["player-preview"], 20); whole("y1-preview")
        turn(to: .landscapeLeft); wait(app.images["player-preview"], 20); whole("y2-preview-landscape")
    }
    /// Plays a real YouTube video. Skipped unless TEST_RUNNER_YOUTUBE names one.
    func testBrowserYouTubeLive() throws {
        guard let id = ProcessInfo.processInfo.environment["YOUTUBE"] else { throw XCTSkip("Only with TEST_RUNNER_YOUTUBE") }
        defer { XCUIDevice.shared.orientation = .portrait }
        start(["-reset", "-livesite=https://m.youtube.com/watch?v=\(id)", "-browserfilm", "-browserpage"]); onboard(); tab("Tools"); wait(app.navigationBars["Tools"]); tool("Private browser"); wait(app.navigationBars["Browser"])
        sleep(8); whole("z0-youtube")
        let web = app.webViews.firstMatch
        for _ in 0..<6 where !app.buttons["browser-video"].exists { web.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.2)).tap(); _ = app.buttons["browser-video"].waitForExistence(timeout: 4) }
        wait(app.buttons["browser-video"], 10).tap(); wait(app.buttons["player-play"], 20); sleep(4)
        laidOut(playerKeys, "youtube portrait"); whole("z1-youtube")
        app.buttons["player-talk"].tap(); wait(app.buttons["subtitles-hi"]).tap(); app.buttons["talk-done"].tap()
        let sub = app.staticTexts["player-subtitle"]
        XCTAssertTrue(sub.waitForExistence(timeout: 30), app.staticTexts["talk-problem"].exists ? app.staticTexts["talk-problem"].label : "no subtitle")
        whole("z2-youtube-subtitles")
        turn(to: .landscapeLeft); laidOut(playerKeys, "youtube landscape"); whole("z3-youtube-landscape")
    }
    func testBrowserTranslationProblem() {
        openFilm(["-talkfails"])
        app.buttons["player-talk"].tap(); wait(app.buttons["audio-hi"]).tap()
        wait(app.staticTexts["talk-problem"], 20); XCTAssertTrue(app.buttons["audio-off"].isSelected)
        wait(app.buttons["talk-retry"]); whole("x1-problem")
        app.buttons["talk-done"].tap(); wait(app.buttons["talk-dismiss"]); laidOut(["talk-retry", "talk-dismiss"], "problem over the player"); whole("x2-problem-player")
        app.buttons["talk-dismiss"].tap(); XCTAssertFalse(app.staticTexts["talk-problem"].exists)
    }
    func testBreakInNoticeOpensTheLog() {
        start(); onboard(); settings("Break-in log"); let t = wait(app.switches["Record failed attempts"]); t.coordinate(withNormalizedOffset: .init(dx: 0.9, dy: 0.5)).tap()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons.matching(identifier: "Allow"); if allow.firstMatch.waitForExistence(timeout: 5) { allow.firstMatch.tap() }
        sleep(2); shot("b0-on"); XCTAssertEqual(t.value as? String, "1", "recording is on"); lock(); type("975310"); sleep(3); type(Self.pin)
        wait(app.alerts["Someone tried to open your vault"], 20); shot("b1-notice"); app.alerts.buttons["See who tried"].tap()
        wait(app.staticTexts["Wrong PIN"], 20); shot("b2-log")
        // The simulator has no front camera, so the log must say why there is no photo.
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'No photo:'")).firstMatch.exists)
        app.buttons["Done"].tap(); wait(app.navigationBars["Library"])
    }
    /// The viewer offers the encrypted ways to share first, and the plain copy says what it is.
    func testViewerSharesPrivatelyFirst() {
        start(); onboard(); loaded(30); let photos = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Photo,'")); _ = photos.element(boundBy: 8).waitForExistence(timeout: 30); app.swipeUp(); wait(photos.firstMatch); sleep(2); photos.element(boundBy: 0).tap()
        wait(app.buttons["viewer-share"], 20).tap(); wait(app.buttons["Share by link"]); XCTAssertTrue(app.buttons["Send privately"].exists); shot("v1-share-menu")
        // An unencrypted copy waits for the phone's passcode, which a walkthrough can't type.
        app.buttons["Export a plain copy"].tap(); sleep(4); shot("v2-passcode-first"); XCTAssertFalse(app.staticTexts["Export 1 item"].exists, "no plain copy before the passcode")
    }
    func testToolSearch() {
        start(); onboard(); loaded(30); tab("Tools"); let f = wait(app.searchFields.firstMatch); f.tap(); f.typeText("compress")
        wait(app.staticTexts["Smaller copies"]); XCTAssertTrue(app.staticTexts["Video"].exists); XCTAssertFalse(app.staticTexts["QR code"].exists); XCTAssertFalse(app.buttons["guide"].exists); shot("t1-search")
        f.typeText("zzz"); wait(app.staticTexts["No Results for “compresszzz”"].exists ? app.staticTexts["No Results for “compresszzz”"] : app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'No Results'")).firstMatch); shot("t2-none")
    }
    /// A break-in photo opens full screen, zooms, and can be kept in the vault.
    func testAttemptPhotoOpensLarge() {
        start(["-reset", "-seed", "-attemptphoto"]); onboard(); settings("Break-in log"); let t = wait(app.switches["Record failed attempts"]); t.coordinate(withNormalizedOffset: .init(dx: 0.9, dy: 0.5)).tap()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons.matching(identifier: "Allow"); if allow.firstMatch.waitForExistence(timeout: 5) { allow.firstMatch.tap() }
        sleep(2); lock(); type("975310"); sleep(3); type(Self.pin)
        wait(app.alerts["Someone tried to open your vault"], 20); app.alerts.buttons["See who tried"].tap()
        wait(app.buttons["attempt-photo"], 20).tap(); let big = wait(app.images["attempt-full"]); shot("b3-attempt-large")
        big.doubleTap(); sleep(1); shot("b4-attempt-zoomed")
        wait(app.buttons["attempt-keep"]).tap(); wait(app.buttons["Kept in your vault"], 15); shot("b5-attempt-kept")
        app.buttons["Close"].tap(); wait(app.buttons["attempt-photo"])
    }
    /// Captions, the soft collage background and subject areas are where people will look for them.
    func testResearchTools() {
        start(); onboard(); loaded(30); sleep(6); tab("Tools"); tool("Video")
        wait(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Video'")).firstMatch, 30).tap(); wait(app.buttons["vtool-trim"], 30); sleep(2)
        let cap = app.buttons["vtool-captions"]; for _ in 0..<3 where !cap.isHittable { app.scrollViews.firstMatch.swipeLeft() }; cap.tap(); wait(app.buttons["video-captions"]); shot("r1-captions")
        app.buttons["video-captions"].tap(); for t in ["Allow", "OK"] where app.alerts.buttons[t].firstMatch.waitForExistence(timeout: 3) { app.alerts.buttons[t].firstMatch.tap() }
        let s = springboard.alerts.buttons["Allow"].firstMatch; if s.waitForExistence(timeout: 3) { s.tap() }; sleep(8); shot("r2-captions-after")
        if app.alerts.firstMatch.exists { app.alerts.buttons.firstMatch.tap() }
        app.buttons["Cancel"].firstMatch.tap(); if app.buttons["Discard"].waitForExistence(timeout: 2) { app.buttons["Discard"].tap() }; sleep(1)
        tab("Tools"); tool("Collage"); let photos = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Photo'")); wait(photos.firstMatch, 30); for k in 0..<3 { photos.element(boundBy: k).tap() }; app.buttons["Next"].tap()
        wait(app.buttons["scene-table"], 60); app.buttons["Grid"].tap(); sleep(1); app.buttons["Style"].tap(); wait(app.buttons["collage-soft"]).tap(); sleep(3); shot("r3-soft")
    }
    var springboard: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.springboard") }
    /// The new Guide pages play their demos.
    func testGuideNewDemos() {
        start(); onboard(); loaded(30); tab("Tools"); wait(app.buttons["guide"]).tap(); wait(app.navigationBars["Guide"])
        for id in ["checkup", "activity"] { let b = app.buttons["guide-\(id)"]; for _ in 0..<14 where !b.exists || !b.isHittable { app.swipeUp(velocity: 700) }; b.tap(); wait(app.descendants(matching: .any)["demo"]); app.buttons["step-0"].tap()
            for k in 0..<3 { sleep(UInt32(k == 0 ? 2 : 3)); shot("g-\(id)-\(k)") }; app.navigationBars.buttons.element(boundBy: 0).tap(); wait(app.navigationBars["Guide"]) }
    }
    /// The security check-up, the activity record and Mark a copy's covers.
    func testCheckUpActivityAndMark() {
        start(); onboard(); loaded(30); sleep(4)
        settings("Security check-up"); wait(app.navigationBars["Security check-up"]); XCTAssertTrue(app.descendants(matching: .any)["check-recovery"].exists); shot("k1-checkup"); app.swipeUp(); shot("k2-checkup-more")
        app.navigationBars.buttons.element(boundBy: 0).tap(); settings("Activity"); wait(app.navigationBars["Activity"]); XCTAssertTrue(wait(app.staticTexts["This record is whole"]).exists); shot("k3-activity")
        app.switches["activity-notable"].coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap(); sleep(1); shot("k4-notable")
        tab("Tools"); tool("Mark a copy"); let p = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Photo,'")).firstMatch; wait(p, 15).tap(); if app.buttons["Next"].waitForExistence(timeout: 2) { app.buttons["Next"].tap() }
        let f = wait(app.textFields["mark-purpose"], 20); f.tap(); f.typeText("Lease, Oak Street\n"); app.switches["mark-reference"].coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap(); sleep(2); shot("k5-mark")
        app.swipeUp(); app.switches["mark-numbers"].coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap(); app.switches["mark-faces"].coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap(); sleep(3); shot("k6-mark-covers")
    }
    /// Each collage theme sets the photos into its scene, and a themed collage saves.
    func testCollageThemes() {
        start(); onboard(); loaded(30); sleep(6); tab("Tools"); tool("Collage")
        let photos = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Photo'")); wait(photos.firstMatch, 30); for k in 0..<5 { photos.element(boundBy: k).tap() }; app.buttons["Next"].tap()
        wait(app.buttons["scene-table"], 60); let w = app.textFields["collage-caption"]
        for (n, s) in ["table", "scrapbook", "cork", "film", "gallery"].enumerated() { app.buttons["scene-\(s)"].tap(); sleep(3); shot("c\(n)-\(s)") }
        app.buttons["scene-table"].tap(); app.buttons["Words"].tap(); wait(w).tap(); w.typeText("Lisbon, June\n"); app.buttons["Theme"].tap(); sleep(3); shot("c5-words")
        app.buttons["scene-shuffle"].tap(); sleep(3); shot("c6-shuffled"); app.buttons["piece-0"].tap(); sleep(1); shot("c7-picked")
        app.buttons["Save"].tap(); wait(app.staticTexts["It’s in your vault"], 90); shot("c8-saved")
    }
    /// Every video tool changes the picture, a frame saves as a photo, and the edited copy saves.
    func testVideoStudio() {
        start(); onboard(); loaded(30); sleep(6); tab("Tools"); tool("Video")
        wait(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Video'")).firstMatch, 30).tap(); wait(app.buttons["vtool-trim"], 30); sleep(3); shot("v0-trim")
        app.buttons["vtool-looks"].tap(); wait(app.buttons["vlook-dusk"]).tap(); sleep(2); shot("v1-looks")
        app.buttons["vtool-adjust"].tap(); sleep(1); shot("v2-adjust")
        app.buttons["vtool-crop"].tap(); app.buttons["9:16"].tap(); sleep(2); shot("v3-crop"); let bottom = app.otherElements["crop-bottom"].exists ? app.otherElements["crop-bottom"] : app.descendants(matching: .any)["crop-bottom"]; wait(bottom); let from = bottom.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)); from.press(forDuration: 0.1, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -90))); sleep(1); XCTAssertTrue(app.buttons["Custom"].exists); shot("v3b-free"); app.buttons["vtool-speed"].tap(); sleep(2); shot("v3c-cropped")
        app.buttons["vtool-speed"].tap(); app.buttons["2×"].tap(); XCTAssertTrue(app.staticTexts["Sped up. Voices keep their own pitch."].exists); shot("v4-speed")
        app.buttons["vtool-faces"].tap(); app.switches["video-faces"].switches.firstMatch.tap(); sleep(1); shot("v5-faces")
        app.buttons["vtool-text"].tap(); let w = app.textFields["video-words"]; w.tap(); w.typeText("Day one"); app.buttons["Label"].tap(); app.buttons["Top"].tap(); sleep(2); shot("v6-text")
        let sound = app.buttons["vtool-sound"]; for _ in 0..<3 where !sound.isHittable { app.buttons["vtool-text"].swipeLeft(); sleep(1) }; sound.tap(); app.buttons["Fade in"].tap(); sleep(1); shot("v7-sound")
        app.buttons["Play"].firstMatch.tap(); sleep(2); app.buttons["Pause"].firstMatch.tap(); sleep(1); shot("v8-played")
        app.buttons["video-save"].tap(); wait(app.buttons["Save this frame as a photo"]).tap(); wait(app.staticTexts["Saved to your library"], 30); shot("v9-frame")
        app.buttons["video-save"].tap(); wait(app.buttons["Save as a copy"]).tap(); wait(app.navigationBars["Edit a video"], 120)
    }
    func testClipsAndVideo() {
        start(); onboard(); loaded(30); sleep(8); tab("Tools"); tool("Clip"); let film = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Video'")).firstMatch; wait(film, 30).tap(); pick(3); app.buttons["Next"].tap(); wait(app.buttons["clip-style-0"]); shot("e0-clip-choice"); app.buttons["clip-style-0"].tap(); wait(app.buttons["clip-piece-3"], 30); sleep(2); shot("e1-story")
        for n in 0..<4 where app.buttons["clip-piece-\(n)"].label.hasPrefix("Video") { app.buttons["clip-piece-\(n)"].tap(); sleep(2); shot("e2-story-video"); app.buttons["Done"].tap() }
        app.buttons["clip-piece-1"].tap(); app.buttons["Earlier"].tap(); shot("e3-story-photo"); app.buttons["Done"].tap(); app.buttons["Motion"].tap(); app.buttons["Slide"].tap(); app.buttons["Title"].tap(); let t = app.textFields["clip-title"]; t.tap(); t.typeText("Our weekend\n"); sleep(1); shot("e4-story-title"); app.buttons["Sound"].tap(); wait(app.buttons["Record your voice"]); shot("e5-story-sound")
        app.buttons["Play the clip"].tap(); wait(app.navigationBars["Preview"], 60); sleep(2); shot("e6-preview"); tapFront("Done"); sleep(1); tapFront("Save"); wait(app.buttons["Save as video"]); shot("e7-save"); app.buttons["Save as video"].tap(); wait(app.staticTexts["It’s in your vault"], 90); shot("e8-made"); tapFront("Done"); wait(app.navigationBars["Clip"])
        pick(2); wait(film).tap(); app.buttons["Next"].tap(); wait(app.buttons["clip-style-1"]).tap(); wait(app.descendants(matching: .any)["piece-0"], 30); sleep(2); shot("e9-moving"); tapFront("Save"); wait(app.buttons["Save as GIF"]).tap(); wait(app.staticTexts["It’s in your vault"], 90); shot("e10-gif"); tapFront("Done"); wait(app.navigationBars["Clip"]); back()
        tool("Video"); wait(film, 20).tap(); wait(app.buttons["vtool-trim"], 20); sleep(2); shot("e11-video"); app.buttons["Save"].tap(); wait(app.buttons["Save as a copy"]).tap(); wait(app.navigationBars["Edit a video"], 60)
    }
    /// A video in the viewer plays with its own controls, zooms with a double-tap, and zooms back out.
    func testVideoZooms() {
        start(); onboard(); loaded(30); sleep(8); let v = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Video'")).firstMatch; _ = v.waitForExistence(timeout: 60); for _ in 0..<6 where !v.exists || !v.isHittable { app.swipeUp() }; wait(v).tap()
        let stage = wait(app.descendants(matching: .any)["video-stage"], 20); wait(app.buttons["video-play"]); sleep(1); shot("z0-video")
        app.buttons["video-play"].tap(); sleep(2); XCTAssertFalse(app.buttons["video-play"].exists, "playing hides the big play button")
        let spot = stage.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)); stage.pinch(withScale: 2.5, velocity: 2); sleep(1); shot("z1-zoomed"); spot.doubleTap(); sleep(1); spot.doubleTap(); sleep(1); shot("z2-closer")
        spot.doubleTap(); sleep(1); shot("z3-back"); XCTAssertTrue(app.buttons["Sound on"].exists); app.buttons["Sound on"].tap(); XCTAssertTrue(app.buttons["Sound off"].exists)
    }
    /// A Live Photo plays, shows what it holds, and can be turned into a still.
    func testLivePhoto() {
        // The library opens at the newest, and this one is older.
        start(); onboard(); loaded(30); sleep(8); let p = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Live Photo'")).firstMatch; for _ in 0..<6 where !p.exists || !p.isHittable { app.swipeDown() }; shot("l0-grid"); wait(p).tap()
        let live = app.buttons["live"]; wait(live); sleep(1); shot("l1-viewer"); live.tap(); usleep(900_000); shot("l2-playing"); wait(app.buttons["Live"], 10); app.images["photo-photo13.jpg"].press(forDuration: 1.5); wait(app.buttons["Live"], 5)
        tapFront("More"); wait(app.buttons["Details"]).tap(); let drop = app.buttons["Keep only the still"]; for _ in 0..<4 where !drop.exists || !drop.isHittable { app.swipeUp() }; shot("l3-details"); drop.tap(); sleep(1); XCTAssertFalse(live.exists)
    }
    /// The newer tools, and every place the logo is drawn.
    func testNewTools() {
        start(); onboard(); loaded(30); sleep(6); tab("Tools"); shot("n01-tools"); tool("Mark a copy"); shot("n02-mark-pick"); let p = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Photo,'")).firstMatch; if wait(p, 15).isHittable { p.tap() }; if app.buttons["Next"].waitForExistence(timeout: 2) { app.buttons["Next"].tap() }; sleep(3); shot("n03-mark"); app.buttons["Cancel"].firstMatch.tap(); sleep(1)
        tab("Tools"); if !app.navigationBars["Tools"].exists { back() }; tool("Is it really you?"); sleep(1); shot("n04-people"); back()
        tab("Records"); sleep(1); shot("n05-records");
    }

    // MARK: Chat. The other person is a real second vault, and everything goes through the relay (node server/dev/local.js).

    // MARK: Design tour: every main screen, photographed for review in light, dark and the largest text.
    func testTourLight() { tour("a") }
    func testTourDark() { tour("b", dark: true) }
    func testTourHuge() { tour("c", extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]) }
    private func tour(_ k: String, dark: Bool = false, extra: [String] = []) {
        XCUIDevice.shared.appearance = dark ? .dark : .light; defer { XCUIDevice.shared.appearance = .light }
        start(["-reset", "-seed", "-chat", "-chatchecked", "-passkeys", "-expiry", "-showall"] + extra); onboard(); tab("Library"); sleep(4); shot("\(k)01-library")
        app.buttons["Months"].tap(); sleep(2); shot("\(k)02-months"); app.buttons["Collections"].tap(); sleep(2); shot("\(k)03-collections"); app.swipeUp(); sleep(1); shot("\(k)04-collections-lower")
        let map = app.buttons["pinned-Map"]; for _ in 0..<4 where !map.isHittable { app.swipeDown() }; if map.waitForExistence(timeout: 5) { map.tap(); sleep(3); shot("\(k)05-map"); back() }
        app.buttons["All"].tap(); sleep(2); let photos = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Photo,'")); if photos.element(boundBy: 7).waitForExistence(timeout: 10) { photos.element(boundBy: 7).tap(); sleep(2); shot("\(k)06-viewer")
            if app.buttons["Edit"].waitForExistence(timeout: 5) { app.buttons["Edit"].tap(); sleep(3); shot("\(k)07-editor"); app.buttons["Cancel"].firstMatch.tap(); sleep(1) }
            if app.buttons["Close"].exists { app.buttons["Close"].tap() }; sleep(1) }
        tab("Records"); sleep(2); shot("\(k)08-records"); app.swipeUp(); sleep(1); shot("\(k)09-records-lower")
        tab("Chats"); sleep(3); shot("\(k)10-chats"); let ana = app.buttons["talk-Ana"]; if ana.waitForExistence(timeout: 20) { ana.tap(); sleep(3); shot("\(k)11-chat"); back() }
        tab("Tools"); sleep(2); shot("\(k)12-tools"); app.swipeUp(); sleep(1); shot("\(k)13-tools-lower")
        // A Guide page too: its film, caption and steps have to hold up in dark and at the largest text.
        for _ in 0..<4 { app.swipeDown(velocity: 2500) }; wait(app.buttons["guide"]).tap(); wait(app.buttons["guide-add"]).tap(); wait(app.descendants(matching: .any)["demo"]); sleep(3); shot("\(k)13a-guide"); app.buttons["how-it-works"].tap(); sleep(1); shot("\(k)13b-guide-steps"); app.navigationBars.buttons.element(boundBy: 0).tap(); sleep(1); app.navigationBars.buttons.element(boundBy: 0).tap(); sleep(1)
        tab("Search"); sleep(2); shot("\(k)14-search")
        tab("Settings"); sleep(2); shot("\(k)15-settings"); app.swipeUp(); sleep(1); shot("\(k)16-settings-lower")
        tab("Library"); app.buttons["Lock"].firstMatch.tap(); sleep(2); shot("\(k)17-lock")
    }
    private func chat(_ extra: [String] = []) { start(["-reset", "-seed", "-chat"] + extra); onboard(); tab("Chats") }
    /// Everything they sent looks and works as promised.
    func testChatReading() {
        chat(["-showall"]); let ana = app.buttons["talk-Ana"]; wait(ana, 30); wait(app.staticTexts["Sent you a video"], 40); sleep(3); shot("c01-list"); ana.tap(); wait(app.staticTexts["Good. Nobody else ever should."]); shot("c02-chat")
        let photo = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Photo, 10 seconds'")).firstMatch; for _ in 0..<4 where !photo.exists || !photo.isHittable { app.swipeDown() }; photo.tap(); wait(app.staticTexts["You have 10 seconds"]); shot("c03-door"); app.buttons["Open it"].tap(); wait(app.descendants(matching: .any)["secret-photo"], 15); sleep(1); shot("c04-seconds")
        XCTAssertTrue(app.descendants(matching: .any)["secret-photo"].waitForNonExistence(timeout: 14)); sleep(1); shot("c05-used"); XCTAssertFalse(photo.exists)
        for _ in 0..<4 { app.swipeUp() }; let film = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Video, Opens once'")).firstMatch; wait(film).tap(); app.buttons["Open it"].tap(); wait(app.descendants(matching: .any)["secret-film"], 15); sleep(1); shot("c06-film"); app.buttons["Close"].firstMatch.tap(); sleep(1)
        let keep = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Photo, Stays'")).firstMatch; for _ in 0..<3 where !keep.exists || !keep.isHittable { app.swipeDown() }; keep.tap(); wait(app.descendants(matching: .any)["secret-photo"], 15); app.buttons["Close"].firstMatch.tap(); sleep(2); shot("c07-kept"); back()
        app.buttons["Ana"].firstMatch.tap(); wait(app.descendants(matching: .any)["status"]); sleep(1); shot("c08-status")
    }
    /// Writing, sending with each choice, reacting, stickers, taking back, and being told about a recording.
    func testChatSending() {
        chat(["-showall"]); let ana = app.buttons["talk-Ana"]; wait(ana, 30); wait(app.staticTexts["Sent you a video"], 40); ana.tap(); let box = app.descendants(matching: .any)["message"].firstMatch; wait(box).tap(); box.typeText("ping"); app.buttons["Send"].tap(); wait(app.staticTexts["pong"], 15); wait(app.staticTexts["Seen"], 15)
        app.staticTexts["pong"].press(forDuration: 0.8); wait(app.buttons["React with ❤️"]); shot("c10-marks"); app.buttons["React with ❤️"].tap(); sleep(1)
        app.buttons["Stickers"].tap(); wait(app.buttons["Folded"]).tap(); wait(app.buttons["sticker-heart"]); sleep(1); shot("c11-stickers"); app.buttons["sticker-heart"].tap(); sleep(2)
        app.buttons["Share something"].tap(); wait(app.buttons["From your vault"]).tap(); let p = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Photo,'")); wait(p.element(boundBy: 1), 15).tap(); app.buttons["Next"].tap(); wait(app.buttons["way-once"], 15); sleep(1); shot("c12-send")
        app.buttons["way-keep"].tap(); sleep(1); shot("c13-keep"); app.buttons["way-brief"].tap(); app.buttons["Send to Ana"].tap(); wait(app.alerts["Before you send a photo"]); shot("c14-honest"); app.buttons["I understand"].tap(); wait(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Opened'")).firstMatch, 30); sleep(1); shot("c15-sent")
        box.tap(); box.typeText("record on"); app.buttons["Send"].tap(); wait(app.descendants(matching: .any)["recording-banner"], 15); sleep(1); shot("c16-recording")
        app.buttons["Share something"].tap(); app.buttons["From your vault"].tap(); wait(p.element(boundBy: 2), 15).tap(); app.buttons["Next"].tap(); wait(app.buttons["Send to Ana"]); sleep(1); app.buttons["Send to Ana"].tap(); wait(app.staticTexts["Ana’s screen is being recorded"]); shot("c17-warn"); app.buttons["Don’t send"].tap(); app.navigationBars.buttons["Cancel"].firstMatch.tap(); wait(app.buttons["Cancel"].firstMatch).tap()
        let ping = app.staticTexts["ping"]; for _ in 0..<5 where !ping.exists || !ping.isHittable { app.swipeDown() }; ping.press(forDuration: 0.8); wait(app.buttons["Take back"]).tap(); wait(app.staticTexts["You took this back"]); shot("c18-taken")
        app.buttons["person"].tap(); wait(app.descendants(matching: .any)["words"]); shot("c19-person"); do { let b = app.buttons["Take back everything I sent"]; for _ in 0..<6 where !b.exists || !b.isHittable { app.swipeUp(velocity: 600) }; b.tap() }; wait(app.buttons["Take back everything"]).tap(); sleep(2); shot("c20-all"); app.buttons["person"].tap(); let end = app.buttons["End this chat"]; for _ in 0..<3 where !end.isHittable { app.swipeUp() }; shot("c21-ways-out"); end.tap(); wait(app.buttons["Take back everything, then end"]).tap(); wait(app.staticTexts["Talk to one person, privately"], 15)
    }
    /// With the screenshot shield on, as on a real phone: tapping opens, and holding brings up the reactions and "Take back".
    func testChatTouchesUnderTheShield() {
        let hold = 1.0 // the menu comes after 0.3 seconds; a very busy Mac needs longer than that to notice
        chat([]); let ana = app.buttons["talk-Ana"]; wait(ana, 30); wait(app.staticTexts["Sent you a video"], 40); ana.tap(); let mine = app.staticTexts["Good. Nobody else ever should."]; wait(app.descendants(matching: .any)["message"].firstMatch); sleep(2); for _ in 0..<6 where !mine.exists || !mine.isHittable { app.swipeDown(velocity: 500) }; wait(mine)
        sleep(1); shot("c70-before-hold"); mine.press(forDuration: hold); wait(app.buttons["Take back"]); app.buttons["Cancel"].firstMatch.tap()
        let photo = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Photo, 10 seconds'")).firstMatch; photo.press(forDuration: hold); wait(app.buttons["React with ❤️"]); XCTAssertFalse(app.buttons["Take back"].exists, "it isn't mine"); app.buttons["Cancel"].firstMatch.tap(); photo.tap(); wait(app.staticTexts["You have 10 seconds"]); app.buttons["Not now"].tap()
        let box = app.descendants(matching: .any)["message"].firstMatch; wait(box).tap(); box.typeText("ping"); app.buttons["Send"].tap(); wait(app.staticTexts["pong"], 15); app.staticTexts["pong"].press(forDuration: hold); wait(app.buttons["React with ❤️"]).tap(); wait(app.staticTexts["Reactions ❤️"]); gone(app.buttons["React with ❤️"]); app.staticTexts["ping"].press(forDuration: hold); wait(app.buttons["Take back"]).tap(); wait(app.staticTexts["You took this back"], 15)
    }
    /// From an empty list to a first chat, with the rules, the code and the question who it is.
    func testChatBeginning() {
        chat(["-showall", "-chatempty"]); wait(app.staticTexts["Talk to one person, privately"]); sleep(1); shot("c30-empty"); app.buttons["Invite someone"].tap(); wait(app.buttons["I agree"]); shot("c31-rules"); app.buttons["I agree"].tap(); let first = app.textFields["first-name"]; if first.waitForExistence(timeout: 5) { shot("c31b-name"); first.tap(); first.typeText("Sam"); app.buttons["Continue"].tap() }; wait(app.descendants(matching: .any)["invite-code"], 15); shot("c32-invite"); wait(app.staticTexts["Ana answered"], 20); app.buttons["Done"].tap()
        wait(app.buttons["talk-Ana"]).tap(); wait(app.staticTexts["Is this Ana?"]); shot("c33-answer"); shot("c33b-words"); app.buttons["The words match, start chatting"].tap(); wait(app.descendants(matching: .any)["message"].firstMatch); XCTAssertFalse(app.buttons["not-checked"].exists, "checked when it began"); sleep(1); shot("c34-first")
        app.buttons["chat-more"].tap(); let nick = app.textFields["nickname"]; wait(nick).tap(); nick.typeText("Ana from book club"); app.buttons["Done"].firstMatch.tap(); wait(app.staticTexts["Ana from book club"]); shot("c34b-nickname"); back()
        app.buttons["Start a chat"].tap(); wait(app.buttons["My profile"]).tap(); XCTAssertEqual(wait(app.textFields["my-name"]).value as? String, "Sam", "the name asked for first is the profile"); app.buttons["Choose a photo"].tap(); wait(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Photo,'")).element(boundBy: 2), 15).tap(); sleep(2); shot("c35-profile"); app.buttons["Save"].tap()
        wait(app.buttons["My status"].firstMatch).tap(); let w = app.descendants(matching: .any)["status-words"]; wait(w).tap(); w.typeText("Home by six"); app.swipeUp(); app.buttons["Ana from book club"].firstMatch.tap(); shot("c36-status"); app.buttons["Post"].tap(); sleep(2); shot("c37-posted")
    }
    /// Someone can be removed straight from the list, and from the ⋯ button inside the chat.
    func testChatEndFromTheList() {
        chat(["-showall"]); let ana = app.buttons["talk-Ana"]; wait(ana, 30); wait(app.staticTexts["Sent you a video"], 40); sleep(1)
        ana.tap(); wait(app.buttons["chat-more"]).tap(); let endIt = app.buttons["End this chat"]; for _ in 0..<5 where !endIt.isHittable { app.swipeUp() }; wait(endIt); shot("c50-more"); app.buttons["Done"].tap(); back()
        ana.press(forDuration: 1.0); wait(app.buttons["Block Ana"]); shot("c51-hold"); wait(app.buttons["End this chat"]).tap()
        wait(app.buttons["Only end the chat"], 15).tap()
        XCTAssertTrue(ana.waitForNonExistence(timeout: 15), "the chat is gone"); sleep(1); shot("c52-ended")
    }
    /// The new sticker packs, a warning that fits what is sent, a check before a password goes, notices of screenshots and recordings, and "Not checked yet".
    func testChatWarningsStickersAndNotices() {
        chat(["-showall"]); let ana = app.buttons["talk-Ana"]; wait(ana, 30); wait(app.staticTexts["Sent you a video"], 40); ana.tap()
        wait(app.buttons["not-checked"]); shot("c60-not-checked")
        let box = app.descendants(matching: .any)["message"].firstMatch; wait(box).tap(); box.typeText("screenshot please"); app.buttons["Send"].tap()
        wait(app.staticTexts["Ana tried to take a screenshot. It came out empty."], 20); shot("c61-their-shot")
        box.tap(); box.typeText("record on"); app.buttons["Send"].tap(); wait(app.descendants(matching: .any)["recording-banner"], 20); wait(app.staticTexts["Ana’s screen is being recorded or shared."], 10); shot("c62-their-recording")
        app.buttons["Stickers"].tap(); for p in ["Sweet", "Moods", "Spicy", "Folded"] { wait(app.buttons[p]).tap(); sleep(1); shot("c63-stickers-\(p.lowercased())") }
        app.buttons["Spicy"].tap(); wait(app.buttons["sticker-spicy.comehere"]).tap(); wait(app.descendants(matching: .any)["Sticker, Come here"], 10); sleep(1); shot("c64-sticker-sent")
        app.buttons["Share something"].tap(); wait(app.buttons["From your vault"]).tap(); let p = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Photo,'")); wait(p.element(boundBy: 1), 15).tap(); app.buttons["Next"].tap()
        wait(app.descendants(matching: .any)["send-reminder"], 15); shot("c65-photo-reminder"); app.buttons["Send to Ana"].tap(); wait(app.alerts["Before you send a photo"]); shot("c66-photo-warning"); app.alerts.buttons["Cancel"].tap(); for _ in 0..<3 where !app.buttons["Share something"].isHittable { app.buttons["Cancel"].firstMatch.tap(); sleep(1) }
        wait(app.buttons["Share something"]).tap(); sleep(1); wait(app.buttons["A password or record"]).tap(); let r = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'record-'")).firstMatch
        if r.waitForExistence(timeout: 10) { r.tap(); wait(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Send “'")).firstMatch, 10); shot("c67-record-confirm"); wait(app.buttons["Send to Ana"]).tap(); sleep(3); shot("c68-record-sent") } else { shot("c67-no-records"); app.buttons["Cancel"].firstMatch.tap() }
    }
    /// Without the test switch, a screenshot of the chat holds no words and no pictures.
    func testChatScreenshotsAreEmpty() { chat(); let ana = app.buttons["talk-Ana"]; wait(ana, 30); wait(app.staticTexts["Sent you a video"], 40); ana.tap(); wait(app.staticTexts["Good. Nobody else ever should."]); sleep(1); shot("c40-shielded") }

    /// With Plus on sale, someone new meets the offer, while security and what they already have stay open.
    /// The Island and the Lock Screen may say the vault is locking, and nothing about what is in it.
    func testIslandCountsDownAndLocks() throws {
        start(); try XCTSkipIf(app.windows.firstMatch.frame.width < 393, "this iPhone has no Dynamic Island"); onboard(); loaded(30); tab("Settings"); let island = wait(app.switches["Show status in Dynamic Island"]); if island.value as? String == "0" { island.switches.firstMatch.tap() }
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Lock when I leave'")).firstMatch.tap(); wait(app.buttons["After 20 seconds"]).tap(); sleep(1)
        let phone = XCUIApplication(bundleIdentifier: "com.apple.springboard"), lock = phone.buttons["Lock vault"]; XCUIDevice.shared.press(.home); sleep(4); let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); a.name = "i0-compact"; a.lifetime = .keepAlways; add(a)
        // A busy Mac can take a few seconds to put the island up.
        for _ in 0..<4 where !lock.exists { phone.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.04)).press(forDuration: 1.2); _ = lock.waitForExistence(timeout: 2) }
        let b = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); b.name = "i1-expanded"; b.lifetime = .keepAlways; add(b)
        wait(lock).tap(); sleep(2); app.activate(); wait(app.staticTexts["Enter your PIN"])
    }
    func testPlus() {
        start(["-reset", "-seed", "-plus"]); onboard(); loaded(30); tab("Tools"); tool("Clip"); wait(app.staticTexts["Clips and GIFs are part of Plus"]); shot("p0-offer"); tapFront("Not now"); wait(app.navigationBars["Tools"])
        tool("Collage"); wait(app.navigationBars["Collage"]); back(); tab("Settings"); let plus = app.buttons["Foldlatch Plus"]; for _ in 0..<5 where !plus.exists || !plus.isHittable { app.swipeUp() }; plus.tap(); wait(app.staticTexts["More room for what matters"]); shot("p1-plus")
    }
    /// Albums wear the painted colour until a cover is chosen, and go back to it.
    func testAlbumCover() {
        start(["-reset", "-seed"]); onboard(); loaded(30); albums(); let card = app.buttons["album-Lisbon"]; wait(card); sleep(1); shot("ac1-painted")
        card.press(forDuration: 1.2); wait(app.buttons["Automatic photo"]); shot("ac2-menu"); app.buttons["Automatic photo"].tap(); sleep(2); shot("ac3-automatic")
        card.press(forDuration: 1.2); wait(app.buttons["Choose a few photos…"]).tap(); let picks = app.buttons.matching(identifier: "cover-choice"); wait(picks.firstMatch); for k in 0..<min(3, picks.count) { picks.element(boundBy: k).tap() }; shot("ac4-choosing"); app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Use'")).firstMatch.tap(); sleep(2); shot("ac5-few")
        card.press(forDuration: 1.2); wait(app.buttons["Colour"]).tap(); sleep(2); shot("ac6-colour-again")
    }
    /// Voice notes: the recorder, their own collection (not Documents), their tile, and the player.
    func testVoiceNotes() {
        start(["-reset", "-seed", "-voice"]); onboard(); loaded(30); app.buttons["Add"].firstMatch.tap(); wait(app.buttons["Voice note"]).tap(); wait(app.staticTexts["Private voice note"]); wait(app.buttons["voice-record"]); shot("v1-recorder"); app.buttons["Cancel"].firstMatch.tap()
        albums(); let row = app.buttons["place-Voice Notes"]; for _ in 0..<5 where !row.exists || !row.isHittable { app.swipeUp() }; shot("v2-collections"); row.tap(); wait(app.navigationBars["Voice Notes"]); sleep(1); shot("v3-voice-notes")
        let note = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Voice note'")).firstMatch; wait(note).tap(); wait(app.buttons["Play"]); wait(app.staticTexts["What was said"]); shot("v4-player"); app.buttons["Play"].tap(); sleep(2); wait(app.buttons["Pause"]); app.buttons["Speed"].tap(); shot("v5-playing")
        app.buttons["Pause"].tap(); app.buttons["Close"].firstMatch.tap(); back(); wait(app.buttons["Collections"])
        let docs = app.buttons["place-Documents"]; for _ in 0..<5 where !docs.exists || !docs.isHittable { app.swipeUp() }; docs.tap(); wait(app.navigationBars["Documents"]); sleep(1); XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Voice note'")).firstMatch.exists, "a voice note is not a document"); shot("v6-documents")
    }
    /// Leaving the app while recording keeps what was said: the vault locks, and the note is there afterwards.
    func testVoiceNoteSurvivesLeavingTheApp() {
        app.resetAuthorizationStatus(for: .microphone); start(["-reset", "-seed"]); onboard(); loaded(30); app.buttons["Add"].firstMatch.tap(); wait(app.buttons["Voice note"]).tap(); wait(app.buttons["voice-record"]).tap()
        let allow = springboard.buttons["Allow"].firstMatch; if allow.waitForExistence(timeout: 5) { allow.tap() }
        wait(app.staticTexts["Recording"], 15); sleep(4); shot("vb1-recording"); XCUIDevice.shared.press(.home); sleep(4); app.activate()
        wait(app.staticTexts["Enter your PIN"], 20); type(Self.pin); loaded(30); XCTAssertFalse(app.buttons["voice-record"].exists)
        albums(); let row = app.buttons["place-Voice Notes"]; reach(row); row.tap(); wait(app.navigationBars["Voice Notes"]); let note = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Voice note'")); wait(note.firstMatch, 20); XCTAssertEqual(note.count, 1, "saved once"); shot("vb2-kept")
        note.firstMatch.tap(); wait(app.buttons["Play"]).tap(); wait(app.buttons["Pause"]); shot("vb3-plays")
    }
    /// Try it, on every page of the Guide, leads somewhere real: from Tools, and from the Guide inside Settings.
    func testGuideTryItEverywhere() {
        start(["-reset", "-seed"]); onboard(); loaded(30); tab("Tools"); wait(app.buttons["guide"]).tap(); wait(app.navigationBars["Guide"])
        let ids = ["add", "camera", "library", "map", "albums", "search", "passwords", "breach", "codes", "passkeys", "expiring", "voice", "cards", "edit", "hide", "place", "collage", "clip", "pdf", "smaller", "mark", "video", "chat", "seal", "link", "shared", "qr", "message", "people", "browser", "player", "details", "cover", "decoy", "travel", "erase", "attempts", "disguise", "slow", "checkup", "activity", "recovery", "trusted", "backup", "siri", "help"]
        var dead: [String] = []
        for id in ids {
            let b = app.buttons["guide-\(id)"]; for _ in 0..<14 where !b.exists || !b.isHittable { app.swipeUp(velocity: 700) }; b.tap(); wait(app.buttons["how-it-works"]).tap(); sleep(1)
            let go = app.buttons["Try it"].firstMatch; for _ in 0..<4 where !go.exists || !go.isHittable { app.swipeUp(velocity: 500) }; let title = app.navigationBars.firstMatch.identifier; go.tap(); sleep(2); shot("t-\(id)")
            let tools = app.tabBars.buttons["Tools"]; let moved = !tools.exists || !tools.isSelected || app.navigationBars.firstMatch.identifier != title || !go.exists
            if !moved { dead.append(id) }
            // Back to the Guide's list, wherever Try it led.
            if app.buttons["Not now"].exists { tapFront("Not now") }; if app.buttons["Cancel"].firstMatch.exists && app.buttons["Cancel"].firstMatch.isHittable { app.buttons["Cancel"].firstMatch.tap() }
            // The system camera closes with its own Dismiss button.
            if id == "camera", app.buttons["Dismiss"].waitForExistence(timeout: 5) { app.buttons["Dismiss"].tap(); sleep(2) }
            // Choosing things hides the tabs; its back button brings them back.
            for _ in 0..<3 where !tools.exists { app.navigationBars.buttons.element(boundBy: 0).tap(); sleep(1) }
            if !tools.isSelected { tab("Tools") }
            for _ in 0..<4 where !app.navigationBars["Guide"].exists { app.navigationBars.buttons.element(boundBy: 0).tap(); sleep(1) }
            wait(app.navigationBars["Guide"]); for _ in 0..<12 { app.swipeDown(velocity: 2500) }
        }
        XCTAssertEqual(dead, [], "Try it did nothing on these pages")
        // From Settings, the Guide sits on top of the Library: Try it must still get there.
        settings("Guide"); wait(app.navigationBars["Guide"]); app.buttons["guide-add"].tap(); wait(app.buttons["how-it-works"]).tap(); sleep(1); wait(app.buttons["Try it"]).tap(); sleep(3); XCTAssertFalse(app.navigationBars["Guide"].exists, "Try it left the Guide behind"); shot("t-from-settings")
    }
    /// Try it on a Library page opens the thing itself (the recorder, the map, Collections, selecting), not just the Library.
    func testGuideTryItLandsOnTheThing() {
        start(["-reset", "-seed"]); onboard(); loaded(30)
        for (id, lands) in [("voice", "Private voice note"), ("map", "Map"), ("albums", "Pinned"), ("seal", "Everything"), ("link", "Everything"), ("breach", "Password check"), ("recovery", "Can you get back in?")] {
            tab("Tools"); if !app.navigationBars["Guide"].exists { for _ in 0..<3 where !app.buttons["guide"].exists && !app.navigationBars["Guide"].exists { back(); sleep(1) }; if app.buttons["guide"].exists { app.buttons["guide"].tap() } }
            wait(app.navigationBars["Guide"]); for _ in 0..<8 { app.swipeDown(velocity: 2500) }
            let b = app.buttons["guide-\(id)"]; for _ in 0..<14 where !b.exists || !b.isHittable { app.swipeUp(velocity: 700) }; b.tap(); wait(app.buttons["how-it-works"]).tap(); sleep(1)
            let go = app.buttons["Try it"].firstMatch; for _ in 0..<4 where !go.exists || !go.isHittable { app.swipeUp(velocity: 500) }; go.tap()
            XCTAssertTrue(app.staticTexts[lands].waitForExistence(timeout: 8) || app.navigationBars[lands].exists, "Try it on \(id) should show \(lands)"); shot("t2-\(id)")
            if app.navigationBars["Everything"].exists { back(); sleep(1) }
            if app.buttons["Cancel"].firstMatch.exists && app.buttons["Cancel"].firstMatch.isHittable { app.buttons["Cancel"].firstMatch.tap(); sleep(1) }
        }
    }
    /// Opens every page of the Guide, looks at every step and follows a few to the real thing.
    func testGuide() {
        start(["-reset"]); onboard(); tab("Tools"); wait(app.buttons["guide"]).tap(); wait(app.navigationBars["Guide"]); shot("g00-guide")
        for id in ["add", "camera", "albums", "search", "passwords", "codes", "cards", "edit", "hide", "collage", "clip", "pdf", "mark", "video", "chat", "seal", "link", "shared", "qr", "message", "people", "browser", "player", "details", "cover", "decoy", "attempts", "disguise", "slow", "recovery", "backup", "siri", "help"] {
            let b = app.buttons["guide-\(id)"]; for _ in 0..<12 where !b.exists || !b.isHittable { app.swipeUp(velocity: 700) }; b.tap(); wait(app.descendants(matching: .any)["demo"]); app.buttons["Pause"].tap()
            for n in 0..<3 { app.buttons["Play"].tap(); app.buttons["step-\(n)"].tap(); usleep(2_350_000); app.buttons["Pause"].tap(); shot("g-\(id)-\(n)") }
            back(); wait(app.navigationBars["Guide"])
        }
        // The new page: the demo fills the screen, How it works leads to the steps, and a swipe moves to the next feature.
        for _ in 0..<12 { app.swipeDown(velocity: 2500) }; app.buttons["guide-add"].tap(); wait(app.descendants(matching: .any)["demo"]); sleep(1); shot("g-full"); app.swipeLeft(); sleep(2); shot("g-next"); app.swipeRight(); sleep(1)
        app.buttons["how-it-works"].tap(); sleep(1); shot("g-steps"); app.navigationBars.buttons.element(boundBy: 0).tap(); wait(app.buttons["guide-add"]).tap(); wait(app.buttons["Try it"]).tap(); wait(app.navigationBars["Library"])
    }
}
