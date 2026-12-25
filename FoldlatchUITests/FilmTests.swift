import XCTest

/// Films for the website, made by scripts/film.sh. They show the real app, at a pace a person can follow. Not part of the usual test run.
@MainActor final class FilmTests: XCTestCase {
    let app = XCUIApplication()
    override func setUp() { continueAfterFailure = false }
    private func film(_ n: String, _ f: () -> Void) { let a = Date.now.timeIntervalSince1970; f(); print("FILM \(n) \(a) \(Date.now.timeIntervalSince1970)") }
    private func pause(_ s: Double) { usleep(UInt32(s * 1_000_000)) }
    @discardableResult private func wait(_ e: XCUIElement, _ t: Double = 20, line: UInt = #line) -> XCUIElement { XCTAssertTrue(e.waitForExistence(timeout: t), "missing \(e)", line: line); return e }
    private func photos(_ p: String = "Photo,") -> XCUIElementQuery { app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", p)) }
    private func loaded(_ t: Double = 30) { wait(app.buttons["Collections"], t); _ = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Photo,'")).firstMatch.waitForExistence(timeout: t) }
    private func tab(_ n: String) { let t = app.tabBars.buttons[n].firstMatch; (t.exists ? t : app.buttons[n].firstMatch).tap() }
    private func tool(_ n: String) { let b = photos(n).firstMatch; for _ in 0..<5 where !b.exists || !b.isHittable { app.swipeUp() }; b.tap() }
    private func begin(_ extra: [String]) {
        app.launchArguments = ["-uitest", "-reset", "-showall"] + extra; app.launch(); wait(app.buttons["Make my vault"]).tap()
        for _ in 0..<2 { for c in "135790" { wait(app.buttons[String(c)]).tap() }; app.buttons["Continue"].tap() }
        wait(app.staticTexts["Your recovery key"]); let key = app.staticTexts.allElementsBoundByIndex.map(\.label).first { $0.filter { $0 == "-" }.count == 13 || $0.count > 120 }!; let box = app.textFields["recovery-check"]; if !box.isHittable { app.swipeUp() }
        box.tap(); box.typeText(String(key.filter { $0 != " " && $0 != "-" }.suffix(4))); app.swipeUp(); wait(app.buttons["I’ve saved it"]).tap(); if app.buttons["Not now"].waitForExistence(timeout: 2) { app.buttons["Not now"].tap() }; wait(app.navigationBars["Library"])
    }
    /// Each Guide page plays its three steps once.
    private func guide(_ ids: [String]) {
        begin(["-filmdemo"]); tab("Tools"); wait(app.buttons["guide"]).tap(); wait(app.navigationBars["Guide"])
        for id in ids { let b = app.buttons["guide-\(id)"]; for _ in 0..<14 where !b.exists || !b.isHittable { app.swipeUp(velocity: 700) }; b.tap(); let demo = wait(app.descendants(matching: .any)["demo"]); pause(0.3); film(id) { pause(11) }; demo.tap(); wait(app.navigationBars["Guide"]) }
    }
    // In two halves, so each raw recording stays small.
    func testGuideOne() { guide(["add", "camera", "albums", "passwords", "codes", "cards", "hide", "place"]) }
    func testGuideOneMore() { guide(["pdf", "smaller", "mark", "video", "seal", "link", "shared"]) }
    func testGuideNew() { guide(["passkeys", "checkup", "activity"]) }
    func testGuideLibrary() { guide(["library", "map", "albums"]) }
    func testGuideSix() { guide(["breach", "expiring", "voice", "travel", "trusted"]) }
    func testGuideTwo() { guide(["qr", "message", "people", "browser", "details", "cover", "decoy", "erase", "attempts", "disguise", "slow", "checkup", "activity", "recovery", "backup", "siri", "help"]) }

    func testChat() {
        begin(["-seed", "-chat", "-chatchecked"]); tab("Chats"); let ana = app.buttons["talk-Ana"]; wait(ana, 40); wait(app.staticTexts["Sent you a video"], 50); tab("Library"); loaded(30); pause(1)
        film("hero") { pause(1.2); app.swipeUp(velocity: 600); pause(1); app.swipeDown(velocity: 900); pause(0.6); tab("Chats"); pause(1.2); ana.tap(); pause(1.4); for _ in 0..<2 { app.swipeDown(velocity: 900) }; pause(2); app.swipeUp(velocity: 700); pause(1.4) }
        film("chat") {
            app.buttons["Share something"].tap(); pause(0.6); app.buttons["From your vault"].tap(); wait(photos().element(boundBy: 1)); pause(0.7); photos().element(boundBy: 1).tap(); pause(0.4); app.buttons["Next"].tap(); wait(app.buttons["way-brief"]); pause(1); app.buttons["way-brief"].tap(); pause(1); app.buttons["Send to Ana"].tap(); pause(1); if app.buttons["I understand"].exists { app.buttons["I understand"].tap() }
            wait(photos("Opened").firstMatch.exists ? photos("Opened").firstMatch : app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Opened'")).firstMatch, 30); pause(1.8); app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Photo, 5 seconds'")).firstMatch.press(forDuration: 0.7); pause(1); app.buttons["Take back"].tap(); pause(2.2)
        }
    }
    func testStudio() {
        begin(["-seed"]); loaded(30); pause(12)
        film("search") { tab("Search"); pause(0.6); let f = app.searchFields.firstMatch; wait(f).tap(); f.typeText("receipt"); pause(2.6) }
    }
    func testCollage() {
        begin(["-seed"]); loaded(30); pause(12)
        tab("Tools"); tool("Collage"); wait(app.navigationBars["Collage"]); wait(photos().element(boundBy: 3))
        film("collage") { for k in 0..<4 { photos().element(boundBy: k).tap(); pause(0.35) }; app.buttons["Next"].tap(); wait(app.descendants(matching: .any)["piece-0"]); pause(1.4); app.buttons["Layout 3"].tap(); pause(1.2); app.buttons["Layout 2"].tap(); pause(1); app.buttons["Style"].tap(); pause(0.7); app.buttons["Night"].tap(); pause(0.8); app.sliders["slider-Corners"].adjust(toNormalizedSliderPosition: 0.6); pause(1.6) }
    }
    func testEdit() {
        begin(["-seed"]); loaded(30); pause(12); app.swipeUp(); wait(photos().firstMatch); pause(1); photos().element(boundBy: 0).tap(); wait(app.buttons["Edit"]).tap(); wait(app.descendants(matching: .any)["editor-photo"]); pause(1)
        film("edit") { app.buttons["Improve automatically"].tap(); pause(1); app.sliders["slider-Exposure"].adjust(toNormalizedSliderPosition: 0.55); pause(0.8); app.buttons["tool-looks"].tap(); pause(0.8); app.buttons["look-dusk"].tap(); pause(1.6); app.buttons["tool-crop"].tap(); pause(0.8); app.buttons["Square"].tap(); pause(1.8) }
    }
    func testClip() {
        begin(["-seed"]); loaded(30); pause(12); tab("Tools"); tool("Clip"); wait(photos().element(boundBy: 3))
        film("clip") { for k in 0..<4 { photos().element(boundBy: k).tap(); pause(0.35) }; app.buttons["Next"].tap(); wait(app.buttons["clip-style-0"]); pause(1); app.buttons["clip-style-0"].tap(); wait(app.buttons["clip-piece-3"], 30); pause(1); app.buttons["Motion"].tap(); pause(0.6); app.buttons["Slide"].tap(); pause(0.8); app.buttons["Play the clip"].tap(); wait(app.navigationBars["Preview"], 60); pause(6) }
    }

    // MARK: The real app, feature by feature. Each film is the feature being used, with nothing drawn.
    private func back() { app.navigationBars.buttons.element(boundBy: 0).tap() }
    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

    func testRealKeep() {
        begin(["-seed"]); loaded(30); pause(10)
        film("library") {
            pause(1); let g = photos().element(boundBy: 1); g.pinch(withScale: 0.45, velocity: -1.5); pause(1.3); g.pinch(withScale: 2.4, velocity: 1.5); pause(1.1)
            app.buttons["Months"].tap(); pause(1.7); app.buttons["Years"].tap(); pause(1.7); app.buttons["All"].tap(); pause(1.3)
        }
        app.buttons["Collections"].tap(); pause(1.5)
        film("map") {
            pause(0.8); app.buttons["pinned-Map"].tap(); wait(any("map-bunch"), 40); pause(2.2); any("map-bunch").tap(); pause(2.6)
        }
        if app.buttons["Done"].exists { app.buttons["Done"].firstMatch.tap() }; pause(0.6); back(); wait(app.buttons["New album"])
        film("albums") {
            pause(0.8); app.buttons["New album"].tap(); let name = wait(app.textFields["Album name"]); name.tap(); name.typeText("Trips"); pause(0.8); app.buttons["Save"].tap()
            wait(app.buttons["album-Trips"]); pause(1.2); app.buttons["album-Trips"].tap(); wait(app.buttons["Album options"]); pause(0.9); app.buttons["Album options"].tap(); wait(app.buttons["Set a PIN"]); pause(0.9); app.buttons["Set a PIN"].tap()
            let f = wait(app.alerts.secureTextFields.firstMatch); f.typeText("482160"); pause(0.7); app.alerts.buttons["Set"].tap(); wait(app.staticTexts["This album has its own PIN"], 20); pause(2.2)
        }
    }

    private func reach(_ e: XCUIElement, _ tries: Int = 5) { for _ in 0..<tries where !e.exists || !e.isHittable { app.swipeUp(velocity: 600) } }
    private func fill(_ field: String, _ text: String) { let f = any("field-\(field)"); reach(f, 10); f.tap(); f.typeText(text); pause(0.4) }
    private func settings(_ row: String) { tab("Library"); wait(app.buttons["Settings"]).tap(); let b = app.buttons[row].firstMatch; reach(b); b.tap() }
    private func home() { for _ in 0..<5 where !app.buttons["Collections"].exists { back(); pause(0.5) } }

    func testRealRecords() {
        begin(["-seed", "-passkeys", "-expiry", "-voice"]); loaded(30); pause(8); tab("Records"); pause(1)
        film("passkeys") {
            pause(0.8); let entry = photos("Passkeys").firstMatch; reach(entry); entry.tap(); wait(app.staticTexts["shop.example"]); pause(1.6)
            let f = app.searchFields.firstMatch; for _ in 0..<2 where !f.exists { app.swipeDown() }; f.tap(); f.typeText("shop"); pause(1.4); app.staticTexts["shop.example"].firstMatch.tap(); wait(app.staticTexts["Passkey"]); pause(2.2)
        }
        back(); pause(0.4); if app.buttons["Cancel"].exists { app.buttons["Cancel"].firstMatch.tap() }; back(); wait(app.navigationBars["Records"]); for _ in 0..<3 { app.swipeDown() }
        film("expiring") {
            pause(0.8); let entry = photos("Expiring").firstMatch; reach(entry); entry.tap(); wait(app.staticTexts["Passport"]); pause(1.8)
            let look = app.buttons["Look through my documents"]; reach(look); look.tap(); wait(app.staticTexts["Found in your documents"], 30); pause(1.8); app.buttons["Remind me"].firstMatch.tap(); pause(2)
        }
        back(); wait(app.navigationBars["Records"]); for _ in 0..<3 { app.swipeDown() }
        film("codes") {
            pause(0.8); let entry = app.staticTexts["Two-factor codes"]; reach(entry); entry.tap(); wait(app.buttons["Add"]); pause(1); app.buttons["Add"].tap(); wait(app.buttons["Type a setup key"]).tap()
            let k = wait(app.textFields["Key from the site"]); k.tap(); k.typeText("GEZDGNBVGY3TQOJQ"); pause(0.6); app.buttons["Next"].tap(); wait(app.buttons["Make a new login"]); pause(1); app.buttons["Make a new login"].tap(); wait(app.buttons["Done"]); pause(1.2); app.buttons["Done"].tap(); wait(app.buttons["Two-factor code"]); pause(2.6)
        }
        back(); wait(app.navigationBars["Records"]); for _ in 0..<3 { app.swipeDown() }
        film("cards") {
            pause(0.8); let entry = app.staticTexts["Cards and banking"]; reach(entry); entry.tap(); wait(app.buttons["Add a card"]); pause(1); app.buttons["Add a card"].tap()
            fill("Name on card", "Ana Silva"); fill("Number", "4111111111111111"); fill("Expires", "04/29"); pause(0.6)
            for _ in 0..<4 where !app.textFields["Title"].isHittable { app.swipeDown() }; let t = app.textFields["Title"]; t.tap(); t.typeText("Everyday"); pause(0.5); app.buttons["Save"].tap()
            let card = photos("Everyday").firstMatch; wait(card); pause(1.4); card.tap(); wait(app.buttons["Edit"]); pause(2.4)
        }
        back(); back(); wait(app.navigationBars["Records"]); for _ in 0..<3 { app.swipeDown() }
        film("breach") {
            pause(0.8); let check = app.staticTexts["Password check"].firstMatch; reach(check); check.tap(); pause(1.8); let watch = app.switches["breach-watch"]; reach(watch); pause(1); watch.switches.firstMatch.exists ? watch.switches.firstMatch.tap() : watch.tap(); pause(2.4)
        }
        back(); tab("Library"); loaded(30); app.buttons["Collections"].tap(); pause(1)
        film("voice") {
            pause(0.6); let row = app.buttons["place-Voice Notes"]; reach(row); pause(0.6); row.tap(); wait(app.navigationBars["Voice Notes"]); pause(1.2)
            photos("Voice note").firstMatch.tap(); wait(app.buttons["Play"]); pause(1.2); app.buttons["Play"].tap(); pause(4.5)
        }
    }
}
