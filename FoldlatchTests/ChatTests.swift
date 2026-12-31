import CryptoKit
import XCTest
import zlib
@testable import Foldlatch

/// Two vaults talk through the relay from server/dev/local.js, which runs the same code as the real one.
@MainActor final class ChatTests: XCTestCase {
    private var root: URL!
    private let server = URL(string: ProcessInfo.processInfo.environment["FOLDLATCH_LINK_SERVER"] ?? "http://localhost:8787")!
    override func setUp() async throws { root = URL.cachesDirectory.appending(path: "chat-\(UUID())"); var r = URLRequest(url: server.appending(path: "api/chat/box/none")); r.timeoutInterval = 3; guard (try? await URLSession.shared.data(for: r)) != nil else { throw XCTSkip("Start the relay first: node server/dev/local.js") } }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }
    private func person(_ n: String) throws -> ChatCenter {
        let m = KeyManager(root: root.appending(path: n), iterations: 1000), id = try Identity(), (s, _) = try m.create(pin: "135790", inboxPublicKey: id.agreement().publicKey.rawRepresentation), v = try VaultStore(root: m.root, session: s, identity: id); try v.update { $0.displayName = n }; return try ChatCenter(v, server: server)
    }
    private func pair() async throws -> (ChatCenter, UUID, ChatCenter, UUID) {
        let ben = try person("Ben"), ana = try person("Ana"), t = try await ben.invite(); ben.stop(); let (v, raw) = try await ana.look(t.pending!.link); XCTAssertEqual(v.card.name, "Ben"); let a = try await ana.accept(v, raw); ana.stop(); try await ben.hear(t.id)
        XCTAssertEqual(ben.talk(t.id)?.stage, .asking); XCTAssertTrue(ben.talk(t.id)!.notes.isEmpty); XCTAssertEqual(ben.talk(t.id)?.words, ana.talk(a)?.words); XCTAssertEqual(ben.talk(t.id)?.words.count, 4); XCTAssertNil(ben.talk(t.id)?.pending); try await ben.approve(t.id); ben.stop(); try await sync(ben, t.id, ana, a); XCTAssertEqual(ben.talk(t.id)?.name, "Ana"); return (ben, t.id, ana, a)
    }
    private func sync(_ x: ChatCenter, _ i: UUID, _ y: ChatCenter, _ j: UUID) async throws { for _ in 0..<2 { try await x.hear(i); try await y.hear(j) } }
    /// Noise, so it is large and never twice the same.
    private func picture(_ side: Int) throws -> Data { let f = UIGraphicsImageRendererFormat(); f.scale = 1; let n = CIImage(color: .init(red: .random(in: 0...1), green: 0.4, blue: 0.6)).cropped(to: .init(x: 0, y: 0, width: side, height: side)).applyingFilter("CIPixellate").composited(over: CIFilter(name: "CIRandomGenerator")!.outputImage!.cropped(to: .init(x: 0, y: 0, width: side, height: side))); return try XCTUnwrap(UIImage(cgImage: XCTUnwrap(CIContext().createCGImage(n, from: .init(x: 0, y: 0, width: side, height: side)))).jpegData(compressionQuality: 0.9)) }
    /// Something that says it is a photo but isn't one is refused.
    func testAFalsePictureIsRefused() async throws { let (ben, b, ana, a) = try await pair(); try await ben.media(.random(4000), .photo, rule: .keep, in: b); try await sync(ben, b, ana, a); let n = said(ana, a).last!.id; await fails(.unsupported) { _ = try await ana.open(n, in: a) } }
    /// The last words have reached the relay.
    private func sentOff(_ c: ChatCenter) async { for _ in 0..<200 where c.leaving.contains(where: { !$0.outbox.isEmpty || !$0.deletes.isEmpty }) { try? await Task.sleep(for: .milliseconds(50)) } }
    private func gone(_ c: ChatCenter, line: UInt = #line) async { for _ in 0..<200 where !c.leaving.isEmpty { try? await Task.sleep(for: .milliseconds(50)) }; XCTAssertTrue(c.leaving.isEmpty, line: line) }
    private func said(_ c: ChatCenter, _ id: UUID) -> [ChatNote] { c.talk(id)!.notes.filter { if case .event = $0.content { false } else { true } } }
    private func fails(_ e: VaultError, _ f: () async throws -> Void, line: UInt = #line) async { do { try await f(); XCTFail("should have been refused", line: line) } catch { XCTAssertEqual(error as? VaultError, e, line: line) } }

    func testTalking() async throws {
        let (ben, b, ana, a) = try await pair(); try await ana.text(" Hello\nBen ", in: a); try await sync(ben, b, ana, a); XCTAssertEqual(said(ben, b).last?.content, .text("Hello\nBen")); XCTAssertEqual(ben.talk(b)?.unread, 1); XCTAssertTrue(said(ana, a).last!.sent)
        let n = said(ben, b).last!.id; try await ben.mark(n, "❤️", in: b); var r = PrivateRecord.blank(.login); r.title = "Netflix"; r.set("Password", "s3cret"); r.passkeys = [Passkey(site: "a.com", user: "u", handle: Data())]; try await ben.record(r, in: b); try await ben.sticker(name: "heart", in: b); await ben.readAll(b); try await sync(ben, b, ana, a)
        XCTAssertEqual(ana.talk(a)?.notes.first { $0.id == n }?.theirMark, "❤️"); guard case .record(let got) = said(ana, a)[1].content else { return XCTFail() }; XCTAssertEqual(got.value("Password"), "s3cret"); XCTAssertNil(got.passkeys); XCTAssertEqual(said(ana, a)[2].content, .sticker(name: "heart", image: nil)); XCTAssertNotNil(ana.talk(a)?.readUpTo); XCTAssertEqual(ben.talk(b)?.unread, 0)
    }
    func testAViewOncePhotoOpensOnceAndIsKeptNowhere() async throws {
        let (ben, b, ana, a) = try await pair(), photo = try picture(1200); try await ben.media(photo, .photo, rule: .once, caption: "Us", preview: Data([1]), in: b); try await sync(ben, b, ana, a); let n = said(ana, a).last!; guard case .media(let m) = n.content else { return XCTFail() }
        XCTAssertEqual(m.caption, "Us"); XCTAssertNil(m.owner, "the right to delete never travels"); XCTAssertNil(m.preview); let seen = try await ana.open(n.id, in: a); XCTAssertEqual(seen, photo); await fails(.notFound) { _ = try await ana.open(n.id, in: a) }; guard case .media(let after) = said(ana, a).last!.content else { return XCTFail() }; XCTAssertNil(after.key, "its key is gone"); XCTAssertNil(after.local)
        let kept = try FileManager.default.contentsOfDirectory(atPath: ana.files.directory.appending(path: "media").path); XCTAssertTrue(kept.isEmpty); try await sync(ben, b, ana, a); XCTAssertNotNil(said(ben, b).last?.opened, "the sender sees that it was opened")
    }
    func testRecordingKeepsThingsShutAndBothAreTold() async throws {
        let (ben, b, ana, a) = try await pair(); try await ben.media(picture(60), .photo, rule: .brief(5), in: b); try await sync(ben, b, ana, a); let n = said(ana, a).last!.id; await ana.screen(captured: true); await fails(.beingRecorded) { _ = try await ana.open(n, in: a) }; try await sync(ben, b, ana, a)
        XCTAssertEqual(ben.talk(b)?.recording, true); XCTAssertEqual(ben.talk(b)?.notes.last?.content, .event(.recordingOn)); XCTAssertEqual(ana.talk(a)?.notes.last?.content, .event(.iRecordingOn)); await ana.screen(captured: false); let d = try await ana.open(n, in: a); XCTAssertFalse(d.isEmpty, "it wasn't used up"); await ana.screenshot(in: a); try await sync(ben, b, ana, a); XCTAssertEqual(ben.talk(b)?.recording, false); XCTAssertEqual(ben.talk(b)?.notes.last?.content, .event(.screenshot))
    }
    func testOneScreenshotIsOneNotice() async throws {
        let (ben, b, ana, a) = try await pair(); let t0 = Date()
        await ana.screenshot(in: a, now: t0); await ana.screenshot(in: a, now: t0.addingTimeInterval(0.3)); try await sync(ben, b, ana, a)
        XCTAssertEqual(ana.talk(a)!.notes.filter { $0.content == .event(.iScreenshot) }.count, 1, "reported twice by iOS, shown once")
        XCTAssertEqual(ben.talk(b)!.notes.filter { $0.content == .event(.screenshot) }.count, 1)
        await ana.screenshot(in: a, now: t0.addingTimeInterval(3)); try await sync(ben, b, ana, a)
        XCTAssertEqual(ana.talk(a)!.notes.filter { $0.content == .event(.iScreenshot) }.count, 1, "back to back, both phones show one notice with the latest time")
        XCTAssertEqual(ben.talk(b)!.notes.filter { $0.content == .event(.screenshot) }.count, 1)
        try await ben.text("seen", in: b); try await sync(ben, b, ana, a); await ana.screenshot(in: a, now: t0.addingTimeInterval(10)); try await sync(ben, b, ana, a)
        XCTAssertEqual(ana.talk(a)!.notes.filter { $0.content == .event(.iScreenshot) }.count, 2, "after other messages, a new screenshot is a new notice")
        XCTAssertEqual(ben.talk(b)!.notes.filter { $0.content == .event(.screenshot) }.count, 2)
    }
    func testNamesAndPerChatProfiles() async throws {
        let (ben, b, ana, a) = try await pair(); try await sync(ben, b, ana, a)
        try ana.rename(a, "  Ben from work  "); XCTAssertEqual(ana.talk(a)!.name, "Ben from work", "my own name for them wins"); try ana.rename(a, ""); XCTAssertNil(ana.talk(a)!.nickname, "an empty name goes back to theirs")
        let before = ana.talk(a)!.shown
        try await ben.setProfile(.init(name: "Benjamin"), in: b); try await sync(ben, b, ana, a)
        XCTAssertEqual(ana.talk(a)!.shown, "Benjamin", "this chat sees the name made for it"); XCTAssertTrue(ana.talk(a)!.notes.contains { $0.content == .event(.renamed) }, "a changed name is announced (was \(before))")
        try await ben.setProfile(.init(name: "Somebody else entirely"))
        try await sync(ben, b, ana, a); XCTAssertEqual(ana.talk(a)!.shown, "Benjamin", "a chat with its own name keeps it when the main profile changes")
        try await ben.setProfile(nil, in: b); try await sync(ben, b, ana, a); XCTAssertEqual(ana.talk(a)!.shown, "Somebody else entirely", "back to the main profile")
        try ana.rename(a, String(repeating: "x", count: 500)); XCTAssertLessThanOrEqual(ana.talk(a)!.name.count, 60, "names are kept short")
    }
    func testTakingBack() async throws {
        let (ben, b, ana, a) = try await pair(); try await ben.text("one", in: b); try await ben.media(picture(50), .photo, rule: .keep, in: b); try await ben.media(picture(50), .photo, rule: .init(until: .now.addingTimeInterval(86_400)), in: b); try await ana.text("mine", in: a); try await sync(ben, b, ana, a); let all = said(ana, a).filter { !$0.mine }; _ = try await ana.open(all[1].id, in: a); _ = try await ana.open(all[1].id, in: a); _ = try await ana.open(all[2].id, in: a)
        let media = ana.files.directory.appending(path: "media").path; XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: media).count, 1, "only what may stay is stored"); try await ben.takeBack([all[2].id], in: b); await fails(.notFound) { _ = try await ana.open(all[2].id, in: a) } // before the phone has even heard about it
        try await ben.takeBackAll(in: b); try await sync(ben, b, ana, a); XCTAssertEqual(said(ana, a).filter { !$0.mine }.map(\.content), Array(repeating: .gone(mine: false), count: 3)); XCTAssertEqual(said(ana, a).filter(\.mine).map(\.content), [.text("mine")], "only your own things"); XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: media).isEmpty)
    }
    func testNobodyCanTouchTheOthersMessages() throws {
        var t = Talk(stage: .open, server: server, box: .init(id: "", read: "", write: "")); let mine = ChatNote(mine: true, content: .text("mine")); t.notes = [mine]; func got(_ w: ChatPacket.What) { _ = ChatCenter.apply(.init(what: w), to: &t) }
        got(.takeBack([mine.id], upTo: 0)); got(.takeBack([], upTo: 1_000_000)); got(.mark(mine.id, "not an emoji")); XCTAssertEqual(t.notes, [mine]); got(.alert(.ended)); got(.alert(.iScreenshot)); got(.note(.event(.ended))); got(.note(.gone(mine: true))); XCTAssertEqual(t.notes.count, 1); XCTAssertEqual(t.stage, .open)
        let bad = ChatMedia(id: "../../x", kind: .photo, size: 5, digest: Data(), parts: 1, rule: .keep, key: .random(32), reader: "x"); got(.note(.media(bad))); got(.note(.media(.init(id: Data.random(16).base64URL, kind: .video, size: 5, digest: Data(), parts: 1, duration: 200, rule: .keep, key: .random(32), reader: "x")))); got(.note(.sticker(name: "nope", image: nil))); got(.note(.sticker(name: nil, image: .random(200_000)))); got(.note(.text(" \n\u{202E}"))); XCTAssertEqual(t.notes.count, 1)
        got(.note(.media(.init(id: Data.random(16).base64URL, kind: .photo, size: 5, digest: Data(), parts: 1, rule: .init(opens: 1, seconds: 900, save: true), key: .random(32), reader: "x", owner: "o")))); guard case .media(let m) = t.notes[1].content else { return XCTFail() }; XCTAssertEqual(m.rule.seconds, 60); XCTAssertFalse(m.rule.save); XCTAssertNil(m.owner); got(.profile(.init(name: "A\u{202E}b", picture: .random(500_000)))); XCTAssertNil(t.profile.picture); XCTAssertEqual(t.name, "Ab")
        got(.status(.init(at: .now.addingTimeInterval(9e8), text: "hi"))); XCTAssertTrue(t.statuses[0].isLive()); XCTAssertFalse(t.statuses[0].isLive(.now.addingTimeInterval(86_401)), "a day is the most, whatever the clock said")
    }
    func testProfileAndStatusReachOnlyThePeopleChosen() async throws {
        let face = UIGraphicsImageRenderer(size: .init(width: 40, height: 40)).image { $0.fill(.init(x: 0, y: 0, width: 20, height: 20)) }.jpegData(compressionQuality: 0.8)!, (ben, b, ana, a) = try await pair(); try await ben.setProfile(.init(name: "Benny", picture: face)); try await ben.post(.init(text: "For nobody"), to: []); try await ben.post(.init(text: "At the sea"), to: [b]); try await sync(ben, b, ana, a); XCTAssertEqual(ana.talk(a)?.name, "Benny"); XCTAssertEqual(ana.talk(a)?.profile.picture, face); XCTAssertEqual(ana.talk(a)?.statuses.map(\.text), ["At the sea"]); XCTAssertEqual(ben.me.statuses.count, 2)
        try await ben.dropStatus(ben.me.statuses[1].id); try await sync(ben, b, ana, a); XCTAssertEqual(ana.talk(a)?.statuses.count, 0); ben.tidy(.now.addingTimeInterval(90_000)); XCTAssertTrue(ben.me.statuses.isEmpty)
    }
    func testLeavingTakesEverythingAndClosesTheDoor() async throws { let (ben, b, ana, a) = try await pair(); try await ben.text("secret", in: b); try await sync(ben, b, ana, a); try await ben.leave(b, everything: true); XCTAssertTrue(ben.talks.isEmpty); await sentOff(ben); try await ana.hear(a); XCTAssertEqual(ana.talk(a)?.stage, .ended); XCTAssertFalse(said(ana, a).contains { $0.content == .text("secret") }); await fails(.notFound) { try await ana.text("still there?", in: a) } }
    func testInvitationsOpenOnceAndNeverForOneself() async throws { let ben = try person("Ben"), ana = try person("Ana"), eve = try person("Eve"), t = try await ben.invite(); ben.stop(); let l = t.pending!.link; await fails(.ownInvite) { _ = try await ben.look(l) }; _ = try await ana.look(l); await fails(.notFound) { _ = try await eve.look(l) }; let u = try await ben.invite(); ben.stop(); try await ben.leave(u.id, everything: false); await gone(ben); await fails(.notFound) { _ = try await eve.look(u.pending!.link) }; await fails(.unsupported) { _ = try await eve.look("https://example.com") } }
    /// The connection drops, the app is closed and opened again, and nothing is lost, doubled or out of order.
    func testItPicksUpWhereItLeftOff() async throws {
        let (ben, b, ana, a) = try await pair(); for i in 0..<25 { try await ana.text("\(i)", in: a) }; let secret = "a sentence nobody would find by chance"; try await ben.text(secret, in: b); let again = try ChatCenter(ben.store, server: server); XCTAssertEqual(again.talk(b)?.words, ben.talk(b)?.words); for i in 0..<5 { try await again.text("b\(i)", in: b) }; try await again.hear(b); try await again.hear(b); XCTAssertEqual(said(again, b).filter { !$0.mine }.map(\.content), (0..<25).map { .text("\($0)") })
        try await ana.hear(a); XCTAssertEqual(said(ana, a).filter { !$0.mine }.count, 6); let raw = try FileManager.default.contentsOfDirectory(at: ben.files.directory, includingPropertiesForKeys: nil).filter { !$0.hasDirectoryPath }.map { try Data(contentsOf: $0) }; for d in raw { XCTAssertNil(d.range(of: Data(secret.utf8))) }
    }

    // MARK: What the security review of 21 December 2026 found

    /// Someone who vanished, or closed the door on their side, can't keep a chat alive here.
    func testAChatCanAlwaysBeLeftAndBlocked() async throws {
        let (ben, b, ana, a) = try await pair(), them = ana.talk(a)!; await ChatRelay(server: server).close(them.box.id, them.box.read); try await ben.block(b, everything: true); XCTAssertTrue(ben.talks.isEmpty); await gone(ben); XCTAssertEqual(ben.me.blocked.count, 1)
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: ben.files.directory.path).contains { $0.hasPrefix("talk-") })
    }
    func testBeingTurnedAwayEndsTheChatOnTheOtherSide() async throws {
        let ben = try person("Ben"), ana = try person("Ana"), t = try await ben.invite(); ben.stop(); let (v, raw) = try await ana.look(t.pending!.link), a = try await ana.accept(v, raw); ana.stop(); try await ben.hear(t.id); XCTAssertEqual(ben.talk(t.id)?.stage, .asking)
        try await ben.leave(t.id, everything: false); XCTAssertTrue(ben.talks.isEmpty); await gone(ben); try await ana.hear(a); XCTAssertEqual(ana.talk(a)?.stage, .ended); try await ana.leave(a, everything: false); XCTAssertTrue(ana.talks.isEmpty); await gone(ana)
    }
    /// With no connection the chat disappears at once here, and the rest is said later.
    func testLeavingWithoutAConnectionFinishesLater() async throws {
        let (ben, b, ana, a) = try await pair(); try await ben.text("secret", in: b); try await ben.media(picture(50), .photo, rule: .keep, in: b); try await ana.hear(a); var t = ben.talk(b)!; let real = t.server
        t = try JSONDecoder().decode(Talk.self, from: Data(String(decoding: JSONEncoder().encode(t), as: UTF8.self).replacingOccurrences(of: real.absoluteString.replacingOccurrences(of: "/", with: "\\/"), with: "http:\\/\\/localhost:1").utf8)); XCTAssertEqual(t.server.port, 1); try ben.files.save(t)
        let away = try ChatCenter(ben.store, server: server); try await away.leave(b, everything: true); XCTAssertTrue(away.talks.isEmpty); XCTAssertEqual(away.leaving.count, 1); XCTAssertNil(away.leaving[0].notes.first { if case .text = $0.content { true } else { false } }, "nothing readable is kept")
        t = away.leaving[0]; t = try JSONDecoder().decode(Talk.self, from: Data(String(decoding: JSONEncoder().encode(t), as: UTF8.self).replacingOccurrences(of: "http:\\/\\/localhost:1\"", with: real.absoluteString.replacingOccurrences(of: "/", with: "\\/") + "\"").utf8)); try ben.files.save(t)
        let back = try ChatCenter(ben.store, server: server); XCTAssertTrue(back.talks.isEmpty); back.start(); for _ in 0..<100 where !(back.leaving[0].outbox.isEmpty && back.leaving[0].deletes.isEmpty) { try await Task.sleep(for: .milliseconds(50)) }; XCTAssertEqual(back.leaving.count, 1, "kept until the other phone has read it")
        try await ana.hear(a); XCTAssertEqual(ana.talk(a)?.stage, .ended); XCTAssertEqual(said(ana, a).map(\.content), [.gone(mine: false), .gone(mine: false)])
    }
    func testStrangeNumbersDoNoHarm() throws {
        var t = Talk(stage: .open, server: server, box: .init(id: "", read: "", write: "")); func got(_ w: ChatPacket.What, _ at: Date = .now) { _ = ChatCenter.apply(.init(at: at, what: w), to: &t) }
        func voice(_ d: Double?) -> ChatPacket.What { .note(.media(.init(id: Data.random(16).base64URL, kind: .voice, size: 5, digest: Data(), parts: 1, duration: d, rule: .init(until: Date(timeIntervalSince1970: -1e300)), key: .random(32), reader: "x"))) }
        got(voice(-1e300)); got(voice(-1)); got(voice(1e300)); XCTAssertTrue(t.notes.isEmpty); got(voice(5), Date(timeIntervalSince1970: -1e300)); XCTAssertEqual(t.notes.count, 1); XCTAssertGreaterThan(t.notes[0].at, .now.addingTimeInterval(-41 * 86_400)); guard case .media(let m) = t.notes[0].content else { return XCTFail() }; XCTAssertGreaterThan(m.rule.until!, .now.addingTimeInterval(-2 * 86_400))
        got(.seen(Date(timeIntervalSince1970: -1e300))); got(.status(.init(at: Date(timeIntervalSince1970: 1e300), text: "x", tint: .min))); XCTAssertEqual(t.statuses.count, 1)
    }
    /// A flood can't fill the phone, and can't push out what this person may still want to take back.
    func testAFloodStaysSmallAndKeepsWhatCanBeTakenBack() throws {
        var t = Talk(stage: .open, server: server, box: .init(id: "", read: "", write: "")); let mine = ChatNote(mine: true, content: .media(.init(id: "x", kind: .photo, size: 1, digest: Data(), parts: 1, rule: .once, owner: "o"))); t.notes = [mine]
        for i in 0..<5200 { _ = ChatCenter.apply(.init(what: .note(.text("\(i)"))), to: &t) }; XCTAssertLessThanOrEqual(t.notes.count, Talk.maxNotes); XCTAssertEqual(t.notes.first?.id, mine.id); XCTAssertEqual(t.notes.last?.content, .text("5199"))
        var r = PrivateRecord.blank(.note); r.set("Note", String(repeating: "x", count: 99_000)); for _ in 0..<200 { _ = ChatCenter.apply(.init(what: .note(.record(r))), to: &t) }; XCTAssertLessThanOrEqual(t.notes.reduce(0) { $0 + $1.cost }, Talk.maxBytes); XCTAssertEqual(t.notes.first?.id, mine.id)
        let n = t.notes.count; for _ in 0..<50 { _ = ChatCenter.apply(.init(what: .alert(.screenshot)), to: &t) }; XCTAssertLessThanOrEqual(t.notes.count, n + 1)
    }
    /// The relay leaves one out, swaps two and repeats one. The gap shows, the late one stays out, and a take-back still counts.
    func testTheRelayCannotReorderOrDropUnnoticed() async throws {
        let (ben, b, ana, a) = try await pair(); let to = ben.talk(b)!.address!, r = ChatRelay(server: server); func sealed(_ w: ChatPacket.What, _ note: ChatNote? = nil) throws -> Data { var t = ben.talk(b)!; try t.queue(w, id: note?.id ?? UUID(), note: note); let d = t.outbox.last!; t.outbox = []; try ben.replace(t); return d }
        let photo = ChatNote(mine: true, content: .text("late")), one = try sealed(.note(.text("late")), photo), two = try sealed(.takeBack([photo.id], upTo: 0)), three = try sealed(.note(.text("fine")))
        for d in [two, one, three, three] { try await r.post(d, to: to) }; try await ana.hear(a); XCTAssertEqual(said(ana, a).map(\.content), [.text("fine")], "what came after its own take-back never shows"); XCTAssertEqual(ana.talk(a)!.notes.filter { $0.content == .event(.unreadable) }.count, 1)
        try await sync(ben, b, ana, a); try await ben.hear(b); XCTAssertEqual(ben.talk(b)?.owed.count, 0, "sent again after the gap, then confirmed"); try await ben.text("after", in: b); try await ana.hear(a); XCTAssertEqual(said(ana, a).last?.content, .text("after"))
    }
    /// An upload that outlives a lock goes on in the same engine, so a key is never used twice.
    func testOneVaultHasOneEngine() async throws { let (ben, b, ana, a) = try await pair(); XCTAssertTrue(try ChatCenter.of(ben.store) === ben); async let up: Void = ben.media(picture(1400), .photo, rule: .once, in: b); ben.stop(); let again = try ChatCenter.of(ben.store); XCTAssertTrue(again === ben); try await again.text("meanwhile", in: b); try await up; try await ana.hear(a); XCTAssertEqual(said(ana, a).count, 2); XCTAssertFalse(ana.talk(a)!.notes.contains { $0.content == .event(.unreadable) }) }
    /// Each person hears the truth about recording, also when the chat began in the middle of one.
    func testRecordingIsToldWheneverAChatBegins() async throws {
        let ben = try person("Ben"), ana = try person("Ana"), t = try await ben.invite(); ben.stop(); await ana.screen(captured: true); let (v, raw) = try await ana.look(t.pending!.link), a = try await ana.accept(v, raw); ana.stop(); try await ben.hear(t.id); try await ben.approve(t.id); ben.stop(); try await ben.hear(t.id); XCTAssertEqual(ben.talk(t.id)?.recording, true)
        let later = try ChatCenter(ana.store, server: server); await later.screen(captured: false); XCTAssertEqual(later.talk(a)?.toldRecording, false); try await ben.hear(t.id); XCTAssertEqual(ben.talk(t.id)?.recording, false)
    }
    func testAPictureThatClaimsToBeHugeIsRefused() throws {
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; var d = UIGraphicsImageRenderer(size: .init(width: 8, height: 8), format: f).image { $0.fill(.init(x: 0, y: 0, width: 4, height: 4)) }.pngData()!; XCTAssertTrue(MediaTools.isOrdinary(d)); d.replaceSubrange(16..<24, with: [0, 0, 0x3A, 0x98, 0, 0, 0x3A, 0x98]); let sum = d[12..<29].withUnsafeBytes { crc32(0, $0.bindMemory(to: UInt8.self).baseAddress, 17) }; d.replaceSubrange(29..<33, with: withUnsafeBytes(of: UInt32(sum).bigEndian) { Data($0) }); XCTAssertEqual(MediaTools.imageType(d), .png); XCTAssertFalse(MediaTools.isOrdinary(d))
    }

    // MARK: What the second look at those fixes found

    /// A phone that names a useless next key can't stop this one from sealing, so it can't stop a take-back or a goodbye.
    func testAUselessKeyIsRefusedAndCannotStopAGoodbye() async throws {
        let (ben, b, ana, a) = try await pair(); try await ben.text("mine", in: b); try await sync(ben, b, ana, a)
        for bad in [Data([1, 2, 3, 4, 5]), Data(repeating: 0xFF, count: 1216)] {
            var o = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(ana.talk(a)!)) as? [String: Any]), r = try XCTUnwrap(o["ratchet"] as? [String: Any]); r["pub"] = bad.base64EncodedString(); o["ratchet"] = r
            var t = try JSONDecoder().decode(Talk.self, from: JSONSerialization.data(withJSONObject: o)); try t.queue(.note(.text("trap"))); try await ChatRelay(server: server).post(t.outbox.last!, to: t.address!)
        }
        try await ben.hear(b); try await ben.text("still here", in: b); try await ben.takeBackAll(in: b); try await ben.leave(b, everything: true); XCTAssertTrue(ben.talks.isEmpty)
    }
    /// The other phone used up the photo, then made another file under its name. That must not get in the way.
    func testAStolenFileNameCannotStopATakeBack() async throws {
        let (ben, b, ana, a) = try await pair(); try await ben.text("words", in: b); try await ben.media(picture(50), .photo, rule: .once, in: b); try await ana.hear(a); guard case .media(let m) = said(ana, a).last!.content else { return XCTFail() }; _ = try await ana.open(said(ana, a).last!.id, in: a)
        func take(_ path: String, _ o: [String: Any]) async throws { var r = URLRequest(url: server.appending(path: "api/chat/" + path)); r.httpMethod = "POST"; r.httpBody = try JSONSerialization.data(withJSONObject: o); let (_, h) = try await URLSession.shared.data(for: r); XCTAssertEqual((h as? HTTPURLResponse)?.statusCode, 201) }
        try await take("media/" + m.id, ["owner": ChatRelay.token(), "reader": ChatRelay.token(), "parts": 1, "opens": 1, "days": 1]); try await ben.takeBackAll(in: b); XCTAssertEqual(ben.talk(b)?.deletes.count, 0); try await ana.hear(a); XCTAssertEqual(Set(said(ana, a).map(\.content)), [.gone(mine: false)])
        // The same with a mailbox: the chat ends instead of waiting for a connection forever.
        let box = ben.talk(b)!.box; let closed = await ChatRelay(server: server).close(box.id, box.write); XCTAssertTrue(closed); try await take("box/" + box.id, ["read": ChatRelay.token(), "write": ChatRelay.token()]); ben.start(); for _ in 0..<100 where ben.talk(b)?.stage != .ended { try await Task.sleep(for: .milliseconds(50)) }; XCTAssertEqual(ben.talk(b)?.stage, .ended); ben.stop()
    }
    /// With no connection a take-back is kept and shown as under way, never refused.
    func testATakeBackWithoutAConnectionIsKept() async throws {
        let (ben, b, ana, a) = try await pair(); try await ben.media(picture(50), .photo, rule: .keep, in: b); try await ana.hear(a); let real = server.absoluteString.replacingOccurrences(of: "/", with: "\\/"), none = "http:\\/\\/localhost:1"
        func move(_ t: Talk, _ x: String, _ y: String) throws -> Talk { try JSONDecoder().decode(Talk.self, from: Data(String(decoding: JSONEncoder().encode(t), as: UTF8.self).replacingOccurrences(of: "\"\(x)\"", with: "\"\(y)\"").utf8)) }
        try ben.replace(move(ben.talk(b)!, real, none)); XCTAssertEqual(ben.talk(b)?.server.port, 1); try await ben.takeBackAll(in: b); XCTAssertEqual(said(ben, b).last?.content, .gone(mine: true)); XCTAssertEqual(ben.talk(b)?.deletes.count, 1); XCTAssertEqual(ben.talk(b)?.outbox.count, 1)
        try ben.replace(move(ben.talk(b)!, none, real)); ben.start(); for _ in 0..<100 where ben.talk(b)?.deletes.isEmpty == false || ben.talk(b)?.outbox.isEmpty == false { try await Task.sleep(for: .milliseconds(50)) }; ben.stop(); XCTAssertEqual(ben.talk(b)?.deletes.count, 0); try await ana.hear(a); XCTAssertEqual(said(ana, a).last?.content, .gone(mine: false))
    }
    /// More is waiting than one reading brings, and the take-back is last. The other phone writes first and finds the door closed.
    func testALongQueueIsReadToItsEnd() async throws {
        let (ben, b, ana, a) = try await pair(); for i in 0..<45 { try await ben.text("secret \(i)", in: b) }; let box = ben.talk(b)!.box; try await ben.leave(b, everything: true); for _ in 0..<100 where ben.leaving.first?.outbox.isEmpty == false { try await Task.sleep(for: .milliseconds(50)) }; await ChatRelay(server: server).close(box.id, box.read)
        try await ana.text("hello?", in: a); for _ in 0..<100 where ana.talk(a)?.stage != .ended { try await Task.sleep(for: .milliseconds(50)) }; XCTAssertEqual(ana.talk(a)?.stage, .ended); XCTAssertEqual(said(ana, a).filter { !$0.mine }.count, 45); XCTAssertEqual(Set(said(ana, a).filter { !$0.mine }.map(\.content)), [.gone(mine: false)])
        ben.start(); await gone(ben); ben.stop()
    }
    /// Leaving with everything taken back is finished only when the other phone has read it, and is said again before the relay forgets.
    func testAFarewellIsRepeatedUntilItIsRead() async throws {
        let (ben, b, ana, a) = try await pair(); try await ben.text("secret", in: b); try await ana.hear(a); try await ben.leave(b, everything: true); for _ in 0..<100 where ben.leaving[0].outbox.isEmpty == false { try await Task.sleep(for: .milliseconds(50)) }
        let t = ana.talk(a)!, r = ChatRelay(server: server), first = try await r.read(t.box, after: t.seen, wait: false); XCTAssertEqual(first.count, 2); try await r.done(t.box, upTo: first.last!.n) // the relay forgot it
        var old = ben.leaving[0]; XCTAssertEqual(old.farewell.count, 2); old.farewellAt = .now.addingTimeInterval(-21 * 86_400); try ben.files.save(old); let later = try ChatCenter(ben.store, server: server); later.start(); for _ in 0..<100 where try await r.read(t.box, after: 0, wait: false).count < 2 { try await Task.sleep(for: .milliseconds(50)) }
        try await ana.hear(a); XCTAssertEqual(ana.talk(a)?.stage, .ended); XCTAssertEqual(said(ana, a).map(\.content), [.gone(mine: false)]); await gone(later); later.stop()
    }
    /// A take-back reaches exactly what was sent before it, also when it's repeated or comes late.
    func testATakeBackReachesOnlyWhatCameBefore() {
        var t = Talk(stage: .open, server: server, box: .init(id: "", read: "", write: "")); func got(_ n: Int, _ w: ChatPacket.What) { _ = ChatCenter.apply(.init(n: n, what: w), to: &t) }
        got(1, .status(.init(text: "old"))); got(2, .note(.text("old"))); got(4, .note(.text("new"))); got(5, .status(.init(text: "new"))); got(6, .takeBack([], upTo: 3)); XCTAssertEqual(t.notes.map(\.content), [.gone(mine: false), .text("new")]); XCTAssertEqual(t.statuses.map(\.text), ["new"])
    }
    func testUnconfirmedTakeBacksAreAllRepeated() async throws {
        let (ben, b, ana, a) = try await pair(); try await ben.text("one", in: b); try await ben.text("two", in: b); try await ana.hear(a); let box = ana.talk(a)!.box, r = ChatRelay(server: server); let notes = said(ben, b)
        for n in notes { try await ben.takeBack([n.id], in: b); let l = try await r.read(box, after: ana.talk(a)!.seen, wait: false); try await r.done(box, upTo: l.last!.n) }; XCTAssertEqual(ben.talk(b)?.owed.count, 2) // the relay lost both
        try await ben.text("three", in: b); for _ in 0..<3 { try await ana.hear(a); try await ben.hear(b) }; XCTAssertEqual(said(ana, a).map(\.content), [.gone(mine: false), .gone(mine: false), .text("three")]); XCTAssertEqual(ben.talk(b)?.owed.count, 0)
    }
    /// A phone that keeps asking gets one answer, not one each time.
    func testNobodyCanProvokeEndlessAnswers() async throws {
        let (ben, b, ana, a) = try await pair(); try await ben.text("x", in: b); try await ben.takeBackAll(in: b); for _ in 0..<30 { try await ana.say(.missed, in: a); try await ana.say(.takeBack([], upTo: 0), in: a) }; let before = ben.talk(b)!.said; for _ in 0..<4 { try await ben.hear(b) }; XCTAssertLessThanOrEqual(ben.talk(b)!.said - before, 5)
    }
    /// A reply that got lost doesn't use up something nobody saw.
    func testALostReplyDoesNotUseUpAPhoto() async throws {
        let (ben, b, ana, a) = try await pair(), p = try picture(60); try await ben.media(p, .photo, rule: .once, in: b); try await ana.hear(a); guard case .media(let m) = said(ana, a).last!.content else { return XCTFail() }; let r = ChatRelay(server: server), s = ChatRelay.token()
        var q = URLRequest(url: server.appending(path: "api/chat/media/\(m.id)/open")); q.httpMethod = "POST"; q.setValue("Bearer \(m.reader!)", forHTTPHeaderField: "Authorization"); q.httpBody = try JSONSerialization.data(withJSONObject: ["session": s]); _ = try await URLSession.shared.data(for: q)
        await fails(.notFound) { _ = try await r.fetch(m) }; let d = try await r.fetch(m, session: s); XCTAssertEqual(d, p); await fails(.notFound) { _ = try await r.fetch(m, session: s) }
    }
    /// Someone accepted just in time, but the inviter comes back after the invitation ran out.
    func testAnAnswerThatWaitedIsStillHeard() async throws {
        let ben = try person("Ben"), ana = try person("Ana"), t = try await ben.invite(); ben.stop(); let (v, raw) = try await ana.look(t.pending!.link); _ = try await ana.accept(v, raw); ana.stop(); var old = ben.talk(t.id)!; let p = old.pending!; old.pending = .init(link: p.link, id: p.id, cancel: p.cancel, until: .now.addingTimeInterval(-3600), prekey: p.prekey, raw: p.raw); try ben.replace(old); try await ben.hear(t.id); XCTAssertEqual(ben.talk(t.id)?.stage, .asking)
        let u = try await ben.invite(); ben.stop(); var gone = ben.talk(u.id)!; let q = gone.pending!; gone.pending = .init(link: q.link, id: q.id, cancel: q.cancel, until: .now.addingTimeInterval(-1), prekey: q.prekey, raw: q.raw); try ben.replace(gone); await fails(.notFound) { try await ben.hear(u.id) }
    }
    func testManyOwnPhotosDoNotPushOutTheConversation() {
        var t = Talk(stage: .open, server: server, box: .init(id: "", read: "", write: "")); func photo(_ days: Double) -> ChatNote { .init(mine: true, at: .now.addingTimeInterval(-days * 86_400), content: .media(.init(id: "x", kind: .photo, size: 1, digest: Data(), parts: 1, rule: .keep, owner: "o", preview: Data(count: 15_000)))) }
        t.notes = (0..<900).map { _ in photo(40) } + (0..<900).map { _ in photo(1) }; for i in 0..<50 { _ = ChatCenter.apply(.init(n: i + 1, what: .note(.text("\(i)"))), to: &t) }; XCTAssertEqual(t.notes.last?.content, .text("49")); XCTAssertEqual(t.notes.filter { !$0.mine }.count, 50); XCTAssertGreaterThanOrEqual(t.notes.filter(\.mine).count, 900); XCTAssertLessThanOrEqual(t.notes.reduce(0) { $0 + $1.cost }, Talk.maxBytes)
    }
    func testManyTapsOpenOnePhotoOnce() async throws {
        let (ben, b, ana, a) = try await pair(), p = try picture(400); try await ben.media(p, .photo, rule: .once, in: b); try await ana.hear(a); let n = said(ana, a).last!.id; let all = (0..<8).map { _ in Task { try await ana.open(n, in: a) } }; var got = 0; for t in all { if let d = try? await t.value { XCTAssertEqual(d, p); got += 1 } }; XCTAssertEqual(got, 8); await fails(.notFound) { _ = try await ana.open(n, in: a) }
    }
    /// Files that a crash left behind are gone the next time the vault opens. Files a chat still knows stay.
    func testLostFilesAreCleanedUp() async throws {
        let (ben, b, ana, a) = try await pair(); try await ben.media(picture(50), .photo, rule: .keep, in: b); try await ana.hear(a); let n = said(ana, a).last!.id; async let x = ana.open(n, in: a); async let y = ana.open(n, in: a); _ = try await (x, y); _ = try ana.files.keep(Data([1])); let dir = ana.files.directory.appending(path: "media").path
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir).count, 2); let again = try ChatCenter(ana.store, server: server); XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir).count, 1); let d = try await again.open(n, in: a); XCTAssertFalse(d.isEmpty)
    }

    // MARK: Emergency access

    private func trusting() async throws -> (ChatCenter, UUID, ChatCenter, UUID, KeyManager, RecoveryKey) {
        let m = KeyManager(root: root.appending(path: "Owner"), iterations: 1000), me = try Identity(), (s, key) = try m.create(pin: "135790", inboxPublicKey: me.agreement().publicKey.rawRepresentation), v = try VaultStore(root: m.root, session: s, identity: me); try v.update { $0.displayName = "Owner" }
        let own = try ChatCenter(v, server: server), ana = try person("Ana"), t = try await own.invite(); own.stop(); let (i, raw) = try await ana.look(t.pending!.link), a = try await ana.accept(i, raw); ana.stop(); try await own.hear(t.id); try await own.approve(t.id); own.stop(); try await sync(own, t.id, ana, a)
        try own.verify(t.id, true); try await own.trust(t.id, key: key, manager: m, days: 1, mail: nil, note: ""); try await sync(own, t.id, ana, a); XCTAssertNotNil(ana.talk(a)?.trust); return (own, t.id, ana, a, m, key)
    }
    /// Stopping without a connection must never lose the only token that can delete the sealed key.
    func testStoppingTrustOfflineIsFinishedLater() async throws {
        let (own, _, ana, a, _, _) = try await trusting(), card = ana.talk(a)!.trust!, real = own.store.index.trusted!
        try own.store.update { $0.trusted = TrustSet(id: real.id, owner: real.owner, talk: real.talk, days: real.days, made: real.made, server: URL(string: "http://127.0.0.1:9")!, name: real.name, mailed: false) }
        await own.untrust(); XCTAssertNil(own.store.index.trusted); XCTAssertEqual(own.store.index.trustEnding?.map(\.owner), [real.owner], "kept until the relay says it's gone"); _ = try await ChatRelay(server: server).trustAsked(card.id, contact: card.token)
        try own.store.update { $0.trustEnding = [real] }; await own.store.checkTrust(); XCTAssertNil(own.store.index.trustEnding); await fails(.notFound) { _ = try await ChatRelay(server: self.server).askTrust(card.id, contact: card.token) }
    }
    func testBlockingOrEndingEndsEmergencyAccess() async throws {
        for block in [true, false] {
            try? FileManager.default.removeItem(at: root); let (own, o, ana, a, _, _) = try await trusting(), card = ana.talk(a)!.trust!
            if block { try await own.block(o, everything: false) } else { try await own.leave(o, everything: true) }; XCTAssertNil(own.store.index.trusted)
            for _ in 0..<100 where own.store.index.trustEnding != nil { try await Task.sleep(for: .milliseconds(50)) }; XCTAssertNil(own.store.index.trustEnding)
            await fails(.notFound) { _ = try await ChatRelay(server: self.server).askTrust(card.id, contact: card.token) }; await sentOff(own); try? await ana.hear(a); XCTAssertNil(ana.talk(a)?.trust, "their phone stops offering it")
        }
    }
    func testTheOwnerLearnsWhenTheirTrustedContactLeaves() async throws {
        let (own, o, ana, a, _, _) = try await trusting(); try await ana.leave(a, everything: false); await sentOff(ana); try? await own.hear(o); XCTAssertEqual(own.talk(o)?.stage, .ended); XCTAssertEqual(own.store.index.trusted?.left, true)
    }
    func testLongTextIsCutIntoMessagesAndNothingIsLost() {
        XCTAssertEqual("  Hello\nBen ".messages(), ["Hello\nBen"]); XCTAssertEqual(" \n ".messages(), []); XCTAssertEqual("".messages(), [])
        let words = (0..<3000).map { "word\($0)" }.joined(separator: " "), a = words.messages(); XCTAssertGreaterThan(a.count, 1); XCTAssertTrue(a.allSatisfy { $0.count <= 4000 && $0 == $0.lines(4000) }); XCTAssertEqual(a.joined(separator: " "), words)
        let lines = (0..<1000).map { "\($0)" }.joined(separator: "\n"), b = lines.messages(); XCTAssertEqual(b.count, 3); XCTAssertEqual(b.joined(separator: "\n"), lines); XCTAssertTrue(b.allSatisfy { $0 == $0.lines(4000) })
        let solid = String(repeating: "é", count: 9001); XCTAssertEqual(solid.messages().joined(), solid); XCTAssertEqual(solid.messages().count, 3)
    }
}
