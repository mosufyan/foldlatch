import XCTest

/// Films for the website, made by scripts/film.sh. They show the real app, at a pace a person can follow. Not part of the usual test run.
@MainActor final class FilmTests: XCTestCase {
    let app = XCUIApplication()
    override func setUp() { continueAfterFailure = false }
    private var key = ""
    /// Set FILM_DARK to record the same films in dark mode; their names end in -dark.
    private let dark = ProcessInfo.processInfo.environment["FILM_DARK"] != nil
    /// When a film script gets stuck, say what was on the screen.
    override func tearDown() { if let r = testRun, r.failureCount > 0 { print("STUCK-ON " + (app.navigationBars.allElementsBoundByIndex.map(\.identifier) + ["BUTTONS"] + app.buttons.allElementsBoundByIndex.prefix(70).map { $0.label.isEmpty ? $0.identifier : $0.label } + ["TEXTS"] + app.staticTexts.allElementsBoundByIndex.prefix(40).map(\.label)).joined(separator: " | ")) } }
    private var marks: [Double] = []
    /// The film has reached the Guide's next step. The app's caption follows these marks.
    private func step() { marks.append(Date.now.timeIntervalSince1970) }
    private func film(_ n: String, _ f: () -> Void) { marks = []; let a = Date.now.timeIntervalSince1970; f(); print("FILM \(n)\(dark ? "-dark" : "") \(a) \(Date.now.timeIntervalSince1970) M\(marks.map { String($0) }.joined(separator: ","))") }
    private func pause(_ s: Double) { usleep(UInt32(s * 1_000_000)) }
    @discardableResult private func wait(_ e: XCUIElement, _ t: Double = 20, line: UInt = #line) -> XCUIElement { XCTAssertTrue(e.waitForExistence(timeout: t), "missing \(e)", line: line); return e }
    private func photos(_ p: String = "Photo,") -> XCUIElementQuery { app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", p)) }
    private func loaded(_ t: Double = 30) { wait(app.buttons["Collections"], t); _ = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Photo,'")).firstMatch.waitForExistence(timeout: t) }
    private func tab(_ n: String) { let t = app.tabBars.buttons[n].firstMatch; (t.exists ? t : app.buttons[n].firstMatch).tap() }
    private func tool(_ n: String) { let b = photos(n).firstMatch; for _ in 0..<5 where !b.exists || !b.isHittable { app.swipeUp() }; b.tap() }
    private func begin(_ extra: [String]) {
        XCUIDevice.shared.appearance = dark ? .dark : .light; app.launchArguments = ["-uitest", "-reset", "-showall"] + extra; app.launch(); wait(app.buttons["Make my vault"]).tap()
        for _ in 0..<2 { for c in "135790" { wait(app.buttons[String(c)]).tap() }; app.buttons["Continue"].tap() }
        wait(app.staticTexts["Your recovery key"]); key = app.staticTexts.allElementsBoundByIndex.map(\.label).first { $0.filter { $0 == "-" }.count == 13 || $0.count > 120 }!; let box = app.textFields["recovery-check"]; if !box.isHittable { app.swipeUp() }
        box.tap(); box.typeText(String(key.filter { $0 != " " && $0 != "-" }.suffix(4))); app.swipeUp(); wait(app.buttons["I’ve saved it"]).tap(); if app.buttons["Not now"].waitForExistence(timeout: 2) { app.buttons["Not now"].tap() }; wait(app.navigationBars["Library"])
    }
    /// The real camera screen. The simulator has no lens, so one of its own sample photos is what the camera sees.
    func testRealCamera() {
        begin(["-lens"]); pause(2); let open = wait(app.buttons["Take a photo or video"].firstMatch), shutter = app.buttons["Take Picture"]
        // iOS asks for the camera once, before the film.
        open.tap(); let allow = springboard.buttons["Allow"]; for _ in 0..<2 where allow.waitForExistence(timeout: 4) { allow.tap(); pause(1) }; wait(shutter); pause(1); app.buttons["Dismiss"].tap(); wait(open); pause(1.5)
        film("camera") {
            pause(2.4); open.tap(); wait(shutter); pause(0.4); step(); pause(2.8); shutter.tap()
            wait(app.navigationBars["Library"]); step(); wait(photos().firstMatch, 30); pause(2); photos().firstMatch.tap(); wait(app.buttons["Close"]); pause(5)
        }
    }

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
        film("collage") { for k in 0..<4 { photos().element(boundBy: k).tap(); pause(0.35) }; app.buttons["Next"].tap(); wait(app.descendants(matching: .any)["piece-0"]); pause(1.4); app.buttons["Layout"].tap(); pause(0.7); app.buttons["Layout 3"].tap(); pause(1.2); app.buttons["Layout 2"].tap(); pause(1); app.buttons["Style"].tap(); pause(0.7); app.buttons["Night"].tap(); pause(0.8); app.sliders["slider-Corners"].adjust(toNormalizedSliderPosition: 0.6); pause(1.6) }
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
    /// Back out, however deep, until the screen with this title shows.
    private func upTo(_ title: String) { for _ in 0..<6 where !app.navigationBars[title].exists { let c = app.buttons["Cancel"].firstMatch, b = app.navigationBars.buttons[title].firstMatch; if c.exists, c.isHittable { c.tap() } else if b.exists { b.tap() } else { back() }; pause(0.7) }; wait(app.navigationBars[title]) }
    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

    func testRealKeep() {
        begin(["-seed"]); loaded(30); pause(10)
        film("library") {
            pause(1); let g = photos().allElementsBoundByIndex.reversed().first { $0.isHittable && $0.frame.midY < app.frame.height * 0.6 } ?? photos().firstMatch; g.pinch(withScale: 0.45, velocity: -1.5); pause(1.3); g.pinch(withScale: 2.4, velocity: 1.5); pause(1.1)
            step(); app.buttons["Months"].tap(); pause(1.7); step(); app.buttons["Years"].tap(); pause(1.7); app.buttons["All"].tap(); pause(1.3)
        }
        app.buttons["Collections"].tap(); pause(1.5)
        // Open the map once first, so its pictures are already loaded when the film starts.
        app.buttons["pinned-Map"].tap(); wait(any("map-bunch"), 40); pause(6); back(); wait(app.buttons["pinned-Map"]); pause(1)
        film("map") {
            pause(0.8); app.buttons["pinned-Map"].tap(); step(); wait(any("map-bunch"), 40); pause(2.2); step(); any("map-bunch").tap(); pause(2.6)
        }
        if app.buttons["Done"].exists { app.buttons["Done"].firstMatch.tap() }; pause(0.6); back(); wait(app.buttons["New album"])
        film("albums") {
            pause(0.8); app.buttons["New album"].tap(); let name = wait(app.textFields["Album name"]); name.tap(); name.typeText("Trips"); pause(0.8); app.buttons["Save"].tap()
            step(); wait(app.buttons["album-Trips"]); pause(1.2); app.buttons["album-Trips"].tap(); wait(app.buttons["Album options"]); pause(0.9); step(); app.buttons["Album options"].tap(); wait(app.buttons["Set a PIN"]); pause(0.9); app.buttons["Set a PIN"].tap()
            // The first album PIN asks for the recovery key.
            let r = wait(app.textFields["album-key"]); pause(1.2); r.tap(); r.typeText(key.replacingOccurrences(of: " ", with: "")); pause(0.6); app.buttons["album-key-go"].tap()
            let f = wait(app.alerts.secureTextFields.firstMatch, 20); f.typeText("482160"); pause(0.7); app.alerts.buttons["Set"].tap(); wait(app.staticTexts["This album has its own PIN"], 20); pause(2.2)
        }
    }

    private func reach(_ e: XCUIElement, _ tries: Int = 5) { for _ in 0..<tries where !e.exists || !e.isHittable { app.swipeUp(velocity: 600) } }
    private func fill(_ field: String, _ text: String) { let f = any("field-\(field)"); reach(f, 10); f.tap(); f.typeText(text); pause(0.4) }
    private func settings(_ row: String) { tab("Library"); wait(app.buttons["Settings"]).tap(); let b = app.buttons[row].firstMatch; reach(b); b.tap() }
    private func home() { for _ in 0..<5 where !app.buttons["Collections"].exists { back(); pause(0.5) } }

    func testRealRecords() {
        begin(["-seed", "-passkeys", "-expiry", "-voice", "-breached"]); loaded(30); pause(8); tab("Records"); pause(1)
        film("passkeys") {
            pause(0.8); let entry = photos("Passkeys").firstMatch; reach(entry); entry.tap(); wait(app.staticTexts["shop.example"]); pause(1.6)
            step(); let f = app.searchFields.firstMatch; for _ in 0..<2 where !f.exists { app.swipeDown() }; f.tap(); f.typeText("shop"); pause(1.4); step(); app.staticTexts["shop.example"].firstMatch.tap(); wait(app.staticTexts["Passkey"]); pause(2.2)
        }
        upTo("Records"); for _ in 0..<3 { app.swipeDown() }
        film("expiring") {
            pause(0.8); let entry = photos("Expiring").firstMatch; reach(entry); entry.tap(); wait(app.staticTexts["Passport"]); pause(1.8)
            step(); let look = app.buttons["Look through my documents"]; reach(look); look.tap(); wait(app.staticTexts["Found in your documents"], 30); pause(1.8); step(); app.buttons["Remind me"].firstMatch.tap(); pause(2)
        }
        upTo("Records"); for _ in 0..<3 { app.swipeDown() }
        film("codes") {
            pause(0.8); let entry = app.staticTexts["Two-factor codes"]; reach(entry); entry.tap(); wait(app.buttons["Add"]); pause(1); app.buttons["Add"].tap(); wait(app.buttons["Type a setup key"]).tap()
            step(); let k = wait(app.textFields["Key from the site"]); wait(app.keyboards.firstMatch); pause(0.8); k.typeText("GEZDGNBVGY3TQOJQ"); pause(0.6); app.buttons["Next"].tap(); wait(app.buttons["Make a new login"]); pause(1); app.buttons["Make a new login"].tap(); wait(app.buttons["Done"]); pause(1.2); step(); app.buttons["Done"].tap(); wait(app.buttons["Two-factor code"]); pause(2.6)
        }
        upTo("Records"); for _ in 0..<3 { app.swipeDown() }
        film("cards") {
            pause(0.8); let entry = app.staticTexts["Cards and banking"]; reach(entry); entry.tap(); wait(app.buttons["Add a card"]); pause(1); app.buttons["Add a card"].tap()
            step(); fill("Name on card", "Ana Silva"); fill("Number", "4111111111111111"); fill("Expires", "04/29"); pause(0.6)
            for _ in 0..<4 where !app.textFields["Title"].isHittable { app.swipeDown() }; let t = app.textFields["Title"]; t.tap(); t.typeText("Everyday"); pause(0.5); app.buttons["Save"].tap()
            step(); let card = photos("Everyday").firstMatch; wait(card); pause(1.4); card.tap(); wait(app.buttons["Edit"]); pause(2.4)
        }
        upTo("Records"); for _ in 0..<3 { app.swipeDown() }
        film("breach") {
            pause(0.8); let check = app.staticTexts["Password check"].firstMatch; reach(check); check.tap(); pause(1.6); let watch = app.switches["breach-watch"]; reach(watch); pause(0.8); watch.switches.firstMatch.exists ? watch.switches.firstMatch.tap() : watch.tap()
            step(); let hit = app.staticTexts["forum.example"].firstMatch; pause(1.8); for _ in 0..<4 where !hit.exists || !hit.isHittable { app.swipeDown(velocity: 600); pause(0.5) }; wait(hit, 30); pause(1.4)
            step(); hit.tap(); wait(app.buttons["breach-done"]); pause(3.2)
        }
        upTo("Records"); tab("Library"); loaded(30); app.buttons["Collections"].tap(); pause(1)
        film("voice") {
            pause(0.6); let row = app.buttons["place-Voice Notes"]; reach(row); pause(0.6); row.tap(); wait(app.navigationBars["Voice Notes"]); pause(1.2)
            step(); photos("Voice note").firstMatch.tap(); wait(app.buttons["Play"]); pause(1.2); step(); app.buttons["Play"].tap(); pause(4.5)
        }
    }

    private let pin = "135790"
    private func type(_ p: String, _ gap: Double = 0.05) { wait(app.buttons["1"]); for c in p { app.buttons[String(c)].tap(); pause(gap) }; app.buttons["Continue"].tap() }
    private func lock() { tab("Library"); wait(app.buttons["Lock"].firstMatch).tap(); wait(app.staticTexts["Enter your PIN"]) }
    private func flip(_ id: String) { let s = app.switches[id]; reach(s); s.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap() }
    private func drag(_ x: Double, _ y: Double, _ u: Double, _ v: Double) { app.coordinate(withNormalizedOffset: .init(dx: x, dy: y)).press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: .init(dx: u, dy: v))) }
    private func pick(_ n: Int) { wait(photos().element(boundBy: n - 1), 30); for k in 0..<n { photos().element(boundBy: k).tap(); pause(0.35) } }
    private func front(_ t: String) { let q = app.buttons.matching(identifier: t); wait(q.firstMatch); (q.allElementsBoundByIndex.last { $0.isHittable } ?? q.firstMatch).tap() }
    private func secure(_ label: String, _ text: String) { let f = wait(app.secureTextFields[label]); f.tap(); f.typeText(text); pause(0.3) }
    private func leave() { app.buttons["Cancel"].firstMatch.tap(); for t in ["Discard changes", "Discard"] where app.buttons[t].firstMatch.waitForExistence(timeout: 1.5) { app.buttons[t].firstMatch.tap(); break }; pause(0.8) }
    private func tools() { tab("Tools"); for _ in 0..<3 where !app.navigationBars["Tools"].exists { back(); pause(0.4) }; for _ in 0..<3 { app.swipeDown() } }
    /// Closes whatever is open on top (a share sheet, a form, the viewer) until the Library itself can be touched.
    private func surface() { for _ in 0..<6 where !app.buttons["Collections"].isHittable { for t in ["Close", "Done", "Cancel"] { let b = app.buttons.matching(identifier: t).allElementsBoundByIndex.last { $0.isHittable }; if let b { b.tap(); break } }; pause(0.9) }; wait(app.buttons["Collections"]) }
    private var springboard: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.springboard") }

    func testRealAdd() {
        begin([]); pause(3); tab("Records"); wait(app.buttons["Add"])
        film("passwords") {
            pause(0.8); app.buttons["Add"].firstMatch.tap(); pause(1); wait(app.buttons["Login"]).tap(); let t = wait(app.textFields["Title"]); t.tap(); t.typeText("GitHub"); fill("Username", "ana\n"); pause(0.6)
            step(); app.buttons["Make a strong one"].firstMatch.tap(); wait(app.staticTexts["generated"]); pause(1.6); app.buttons["Use"].tap(); pause(1); app.buttons["Save"].tap(); wait(app.staticTexts["GitHub"]); pause(0.8); step(); app.staticTexts["GitHub"].firstMatch.tap(); wait(app.buttons["Show"]); pause(1); app.buttons["Show"].firstMatch.tap(); pause(2.4)
        }
        back(); tab("Library"); wait(app.navigationBars["Library"]); pause(1)
        film("add") {
            pause(0.8); app.buttons["Add"].firstMatch.tap(); pause(1.6); wait(app.buttons["Photos and videos"]).tap(); pause(3)
            step(); let pics = app.scrollViews.images; if pics.element(boundBy: 2).waitForExistence(timeout: 8) { for k in 0..<3 { pics.element(boundBy: k).tap(); pause(0.5) }; pause(0.6); front("Add") }
            step(); _ = photos().firstMatch.waitForExistence(timeout: 30); pause(1.2); if app.alerts.firstMatch.waitForExistence(timeout: 6) { pause(2.2) }
        }
    }

    func testRealEdits() {
        begin(["-seed"]); loaded(30); pause(12); app.swipeUp(); wait(photos().firstMatch); pause(1); photos().element(boundBy: 0).tap(); wait(app.buttons["Edit"]).tap(); wait(any("editor-photo")); pause(1)
        film("hide") { pause(0.8); app.buttons["tool-hide"].tap(); pause(1.4); step(); drag(0.3, 0.3, 0.62, 0.38); pause(1.4); step(); drag(0.25, 0.44, 0.5, 0.5); pause(2.2) }
        film("place") { pause(0.6); app.buttons["Find private details"].tap(); wait(app.buttons["hide-places"], 40); pause(1.4); step(); app.buttons["hide-places"].tap(); pause(3) }
        leave(); if app.buttons["Close"].exists { app.buttons["Close"].firstMatch.tap() }; wait(app.navigationBars["Library"]); tools()
        film("details") { pause(0.8); tool("Photo details"); pause(1.2); wait(app.buttons["Choose a photo"]).tap(); let pics = app.scrollViews.images; wait(pics.element(boundBy: 1), 15); pause(1.2); pics.element(boundBy: 1).tap(); step(); pause(4); step(); app.swipeUp(velocity: 500); pause(2.6) }
        for _ in 0..<3 where !app.navigationBars["Tools"].exists { if app.buttons["Cancel"].exists { app.buttons["Cancel"].firstMatch.tap() } else { back() }; pause(0.6) }; tools()
        film("mark") {
            pause(0.8); tool("Mark a copy"); pick(1); if app.buttons["Next"].waitForExistence(timeout: 2) { app.buttons["Next"].tap() }
            let f = wait(app.textFields["mark-purpose"], 20); pause(0.8); f.tap(); f.typeText("Lease, Oak Street\n"); pause(1); flip("mark-reference"); pause(1.6); step(); app.swipeUp(); flip("mark-numbers"); pause(0.8); flip("mark-faces"); pause(2.6)
        }
    }

    func testRealFiles() {
        begin(["-seed"]); loaded(30); pause(12); tools()
        film("smaller") { pause(0.8); tool("Smaller copies"); pick(2); app.buttons["Next"].tap(); step(); wait(app.buttons["Make 2 smaller copies"]); pause(2); app.buttons["Make 2 smaller copies"].tap(); step(); wait(app.buttons["Done"], 30); pause(2.4) }
        app.buttons["Done"].tap(); pause(0.6); tools()
        film("pdf") {
            pause(0.8); tool("PDF"); pick(2); app.buttons["Next"].tap(); wait(app.textFields["pdf-name"], 20); pause(1.6); step(); app.buttons["Page 1 options"].tap(); pause(0.9); wait(app.buttons["Fill and sign"]).tap(); wait(any("sign-page"), 20); pause(0.8)
            app.buttons["sign-add-signature"].tap(); let pad = wait(any("signature-pad")); pause(0.5)
            for (a, b) in [((0.15, 0.6), (0.4, 0.3)), ((0.4, 0.3), (0.6, 0.65)), ((0.6, 0.65), (0.85, 0.35))] { pad.coordinate(withNormalizedOffset: .init(dx: a.0, dy: a.1)).press(forDuration: 0.05, thenDragTo: pad.coordinate(withNormalizedOffset: .init(dx: b.0, dy: b.1))) }
            pause(0.8); app.buttons["signature-add"].tap(); wait(any("mark-signature")); pause(1); app.buttons["sign-add-date"].tap(); pause(1.8); app.buttons["sign-done"].tap(); pause(1)
            step(); app.buttons["Save"].firstMatch.tap(); wait(app.buttons["pdf-out-pages"]); pause(1.8); app.swipeUp(velocity: 500); wait(app.textFields["pdf-redact"]); pause(1.8); flip("pdf-locks"); wait(app.secureTextFields["pdf-password"]); pause(2.4)
        }
        front("Cancel"); pause(1); leave(); tools()
        film("video") {
            pause(0.8); tool("Video"); wait(photos("Video").firstMatch, 30).tap(); wait(app.buttons["vtool-trim"], 30); pause(1.8); step(); app.buttons["vtool-looks"].tap(); wait(app.buttons["vlook-dusk"]).tap(); pause(1.4)
            app.buttons["vtool-crop"].tap(); pause(0.6); app.buttons["9:16"].tap(); pause(1.4); app.buttons["vtool-speed"].tap(); pause(0.6); app.buttons["2×"].tap(); pause(1.2)
            app.buttons["vtool-text"].tap(); let w = wait(app.textFields["video-words"]); w.tap(); w.typeText("Day one"); pause(0.5); app.buttons["Top"].tap(); pause(2.4)
        }
    }

    func testRealSafety() {
        begin(["-seed", "-lived"]); loaded(30); pause(6); tools()
        film("qr") { pause(0.8); tool("Link"); let f = wait(any("check-text")); f.tap(); f.typeText("https://paypa1.com/login"); pause(0.8); step(); app.buttons["Check"].tap(); wait(app.staticTexts["Don’t open this"]); pause(2); step(); app.swipeUp(velocity: 400); pause(2) }
        tools()
        film("message") { pause(0.8); tool("Message"); let m = wait(any("check-text")); m.tap(); m.typeText("Your parcel is held. Pay the fee at http://bit.ly/x1 and share the OTP"); pause(0.8); step(); app.buttons["Check"].tap(); wait(app.staticTexts["Don’t open this"]); pause(2); step(); app.swipeUp(velocity: 400); pause(2) }
        tools()
        film("help") { pause(0.8); tool("Someone is threatening"); step(); wait(app.staticTexts["Don’t pay"]); pause(2.4); step(); app.swipeUp(velocity: 350); pause(2.2); app.swipeUp(velocity: 350); pause(2) }
        tools()
        film("people") {
            pause(0.8); tool("Is it really you?"); wait(app.buttons["Pair with someone"]); pause(1.4); app.buttons["Pair with someone"].tap(); let n = wait(any("person-name")); n.tap(); n.typeText("Dad\n"); pause(0.5); app.buttons["Show a code"].tap(); wait(app.images["Pairing code"]); pause(2.4); app.buttons["Cancel"].firstMatch.tap(); pause(0.8)
            step(); app.buttons["Mum"].tap(); wait(any("their-words")); pause(3); step(); app.swipeUp(velocity: 250); pause(2.6)
        }
        tools()
        film("browser") {
            pause(0.8); tool("Private browser"); wait(app.navigationBars["Browser"]); pause(1.2); let a = app.textFields["Search or enter an address"]; a.tap(); a.typeText("vault.mohammedsufyan.com\n"); step(); _ = app.webViews.firstMatch.waitForExistence(timeout: 30); pause(5)
            step(); app.buttons["browser-save-media"].tap(); let items = app.buttons.matching(identifier: "page-item"); if items.element(boundBy: 2).waitForExistence(timeout: 30) { pause(1.6); for k in 0..<2 { items.element(boundBy: k).tap(); pause(0.5) } }; pause(2.2)
        }
    }

    /// Speech and translation don't exist in the simulator, so the words shown here are stand-ins; every screen is the real one.
    func testRealPlayer() {
        begin(["-browserfilm", "-filmpage"]); tools(); tool("Private browser"); wait(app.navigationBars["Browser"]); let go = wait(app.webViews.buttons["Play the film"], 60); pause(1)
        film("player") {
            pause(0.8); go.tap(); wait(app.buttons["browser-video"]); pause(1.2); app.buttons["browser-video"].tap(); wait(app.buttons["player-play"]); pause(1.4)
            step(); app.buttons["player-talk"].tap(); wait(app.buttons["subtitles-hi"]); pause(1); app.buttons["audio-hi"].tap(); pause(0.9); app.buttons["subtitles-hi"].tap(); pause(1); app.buttons["talk-done"].tap(); _ = app.staticTexts["player-subtitle"].waitForExistence(timeout: 20); pause(1.8)
            step(); let bar = any("player-position"); bar.coordinate(withNormalizedOffset: .init(dx: 0.2, dy: 0.5)).press(forDuration: 0.3, thenDragTo: bar.coordinate(withNormalizedOffset: .init(dx: 0.7, dy: 0.5)), withVelocity: 60, thenHoldForDuration: 1.2); pause(1.2); app.buttons["player-close"].tap(); pause(1.6)
        }
    }

    func testRealShare() {
        begin(["-seed", "-shared", "-sharedmore", "-chat", "-chatchecked"]); tab("Chats"); let ana = app.buttons["talk-Ana"]; wait(ana, 40); tab("Records"); wait(app.staticTexts["Home Wi-Fi"], 30); pause(1)
        film("shared") { pause(0.8); app.buttons["More"].firstMatch.tap(); pause(1); wait(app.buttons["Shared vaults"]).tap(); wait(app.staticTexts["Family"]); pause(1.6); app.staticTexts["Family"].firstMatch.tap(); wait(app.staticTexts["Can edit"], 15); pause(3) }
        back(); pause(0.4); back(); tab("Library"); loaded(30); pause(4); app.swipeUp(); wait(photos().firstMatch); pause(1)
        film("seal") { pause(0.6); step(); photos().element(boundBy: 0).tap(); wait(app.buttons["viewer-share"], 20); pause(1); app.buttons["viewer-share"].tap(); pause(1.2); wait(app.buttons["Send privately"]).tap(); wait(app.navigationBars["Send privately"]); pause(1.4); let who = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Ben' OR label BEGINSWITH 'Ana'")).firstMatch; if who.exists { who.tap(); pause(1); let place = app.switches["send-place"]; _ = place.waitForExistence(timeout: 8); reach(place); pause(1.8); step(); let go = app.buttons["Seal and send"]; reach(go); go.tap(); _ = app.otherElements["ActivityListView"].waitForExistence(timeout: 12); pause(2.6) } else { pause(2) } }
    }

    /// On its own, so the share sheet the last film ends on is never in the way.
    func testRealLink() {
        begin(["-seed", "-chat", "-chatchecked"]); tab("Chats"); let ana = app.buttons["talk-Ana"]; wait(ana, 40); tab("Library"); loaded(30); pause(8); app.swipeUp(); wait(photos().firstMatch); pause(1)
        film("link") {
            pause(0.6); wait(app.buttons["Select"]).tap(); pause(1); pick(1); pause(0.6); wait(app.buttons["Share"]).tap(); pause(1.2); wait(app.buttons["Share by link"]).tap(); step(); let e = wait(any("link-email")); pause(1); e.tap(); e.typeText("ben@example.com"); pause(0.8); app.swipeUp(); pause(1.6)
            step(); wait(app.buttons["Seal and make the link"]).tap(); wait(app.staticTexts["Sealed"], 30); pause(1.6); app.swipeUp(velocity: 400); pause(2.4)
        }
        for t in ["Done", "Close"] { let b = app.buttons[t].firstMatch; if b.waitForExistence(timeout: 3) { b.tap(); pause(0.9) } }; tab("Chats"); wait(ana, 30); pause(1)
        film("trusted") { pause(0.6); ana.tap(); wait(app.buttons["chat-more"]); pause(1.2); app.buttons["chat-more"].tap(); let make = app.buttons["trust-make"]; pause(1); reach(make); pause(1); step(); make.tap(); wait(app.staticTexts["Time to refuse"]); pause(3.4) }
    }

    func testRealGuard() {
        begin(["-seed", "-lived"]); loaded(30); pause(6)
        settings("Security check-up"); wait(app.navigationBars["Security check-up"])
        film("checkup") { pause(2.4); step(); app.swipeUp(velocity: 350); pause(2.4); app.swipeUp(velocity: 350); pause(2) }
        back(); tab("Library"); pause(1)
        film("activity") { pause(0.6); settings("Activity"); wait(app.navigationBars["Activity"]); pause(1); step(); pause(0.8); app.swipeUp(velocity: 300); pause(1.8); for _ in 0..<2 { app.swipeDown() }; step(); flip("activity-notable"); pause(3) }
        back(); tab("Library"); pause(1)
        film("backup") {
            pause(0.6); settings("Backup and space"); wait(app.buttons["Back up now"]); pause(1.8); step(); app.buttons["Back up now"].tap(); wait(app.staticTexts["Backup finished."], 60); pause(2)
            step(); let test = app.buttons["Test my backup"]; reach(test); test.tap(); let f = wait(app.alerts.textFields.firstMatch); f.tap(); f.typeText(key.replacingOccurrences(of: " ", with: "")); pause(0.6); app.alerts.buttons["Test"].tap(); wait(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Your backup works'")).firstMatch, 60); pause(3.4)
        }
        back(); settings("Siri and AI assistants"); wait(app.staticTexts["Turn Siri away"])
        film("siri") { pause(2.6); app.swipeUp(velocity: 350); pause(2.6) }
        back(); settings("Recovery key"); wait(app.navigationBars["Recovery key"])
        film("recovery") { pause(1.6); let f = app.secureTextFields.firstMatch; if f.waitForExistence(timeout: 4) { f.tap(); f.typeText(pin); pause(0.6) }; wait(app.buttons["Make a new recovery key"]).tap(); wait(app.staticTexts["Your recovery key"], 30); pause(3.4) }
        let fresh = app.staticTexts.allElementsBoundByIndex.map(\.label).first { $0.filter { $0 == "-" }.count == 13 || $0.count > 120 } ?? key; let box = app.textFields["recovery-check"]; reach(box); box.tap(); box.typeText(String(fresh.filter { $0 != " " && $0 != "-" }.suffix(4))); app.swipeUp(); wait(app.buttons["I’ve saved it"]).tap(); pause(1.5)
        settings("Slow down big changes")
        film("slow") { pause(1.6); wait(app.buttons["Slow down big changes"]).tap(); pause(2.2); step(); back(); pause(0.8); let c = app.buttons["Change PIN"].firstMatch; for _ in 0..<3 where !c.isHittable { app.swipeDown() }; c.tap(); wait(app.buttons["Start the one-hour wait"]); pause(3) }
        back(); settings("Quick cover")
        film("cover") {
            pause(1.4); let s = wait(app.switches["Lock when I turn the phone over"]); s.switches.firstMatch.tap(); pause(1); step(); let t = wait(app.switches["Then show something ordinary"]); t.switches.firstMatch.tap(); pause(1.4)
            // A freely licensed page of the user's own choosing, so no search site's logo is in the film.
            let pick = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Page'")).firstMatch; reach(pick); pick.tap(); pause(0.9); wait(app.buttons["My own web page"]).tap(); pause(0.7)
            let url = wait(app.textFields["https://"]); url.tap(); url.typeText("https://en.wikipedia.org/api/rest_v1/page/mobile-html/Sourdough\n"); pause(0.8)
            step(); let go = wait(app.buttons["Try it"]); reach(go); go.tap(); let a = wait(any("cover-address")); pause(7.2); a.press(forDuration: 1.5); wait(app.staticTexts["Enter your PIN"]); pause(1.6)
        }
    }

    func testRealLock() {
        begin(["-seed", "-passkeys", "-attemptphoto"]); loaded(30); pause(6); let k = key.replacingOccurrences(of: " ", with: "")
        settings("Travel mode"); wait(app.navigationBars["Travel mode"])
        film("travel") {
            pause(1.2); let f = wait(app.textFields["travel-key"]); f.tap(); f.typeText(k); pause(0.6); app.buttons["Set up travel mode"].tap(); wait(app.staticTexts["Albums to leave behind"], 20); pause(1.6)
            step(); app.switches.matching(NSPredicate(format: "label BEGINSWITH 'Lisbon'")).firstMatch.switches.firstMatch.tap(); pause(1); let go = app.buttons["Leave them behind"].firstMatch; reach(go); go.tap(); pause(1)
            wait(app.sheets.buttons["Leave them behind"].firstMatch.exists ? app.sheets.buttons["Leave them behind"].firstMatch : app.buttons.matching(identifier: "Leave them behind").element(boundBy: 1)).tap()
            wait(app.alerts.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Done.'")).firstMatch, 30); pause(2); app.alerts.buttons["OK"].tap(); wait(app.staticTexts["Left behind"]); pause(2.4)
        }
        let b = wait(app.textFields["travel-key"]); b.tap(); b.typeText(k); let home = app.buttons["Bring them back"]; reach(home); home.tap(); wait(app.alerts.staticTexts["Everything is back."], 30); app.alerts.buttons["OK"].tap(); back()
        settings("Break-in log"); wait(app.switches["Record failed attempts"])
        film("attempts") {
            pause(1.4); flip("Record failed attempts"); let allow = springboard.buttons.matching(identifier: "Allow"); if allow.firstMatch.waitForExistence(timeout: 5) { pause(0.8); allow.firstMatch.tap() }; pause(1.6)
            step(); lock(); pause(0.8); type("975310"); pause(1.6); type(pin); step(); wait(app.alerts["Someone tried to open your vault"], 20); pause(1.8); app.alerts.buttons["See who tried"].tap(); wait(app.buttons["attempt-photo"], 20); pause(1.6); app.buttons["attempt-photo"].tap(); wait(app.images["attempt-full"]); pause(3)
        }
        app.buttons["Close"].firstMatch.tap(); pause(0.6); app.buttons["Done"].firstMatch.tap(); wait(app.navigationBars["Library"]); settings("Disguise")
        film("disguise") {
            pause(1.4); let c = app.buttons["cover-calculator"]; reach(c); pause(0.6); c.tap(); let ok = app.alerts.buttons["OK"]; if ok.waitForExistence(timeout: 4) { pause(1); ok.tap() }; pause(1)
            step(); tab("Library"); app.buttons["Lock"].firstMatch.tap(); wait(app.buttons["÷"]); pause(1.4); for x in ["8", "×", "7", "="] { app.buttons[x].tap(); pause(0.4) }; pause(1.2); step(); app.buttons["C"].tap(); for d in pin { app.buttons[String(d)].tap(); pause(0.2) }; app.buttons["="].tap(); loaded(20); pause(2)
        }
        settings("Disguise"); let none = app.buttons["cover-none"]; reach(none); none.tap(); let ok = app.alerts.buttons["OK"]; if ok.waitForExistence(timeout: 4) { ok.tap() }; back(); settings("Decoy vault")
        film("decoy") {
            pause(1.2); secure("Current PIN", pin); secure("Decoy PIN", "864209"); secure("Repeat decoy PIN", "864209"); app.buttons["Create decoy vault"].tap(); wait(app.staticTexts["Your decoy vault is ready"], 20); pause(2)
            step(); step(); lock(); pause(0.8); type("864209"); wait(app.navigationBars["Library"], 20); pause(3)
        }
        lock(); type(pin); loaded(20); settings("Emergency erase")
        film("erase") {
            pause(1.2); secure("Current PIN", pin); secure("Erase PIN", "520741"); secure("Repeat erase PIN", "520741"); app.buttons["Set erase PIN"].tap(); wait(app.staticTexts["Your erase PIN is set"], 20); pause(2)
            step(); lock(); pause(0.8); type("520741"); step(); wait(app.buttons["Make my vault"], 20); pause(3)
        }
    }
}
