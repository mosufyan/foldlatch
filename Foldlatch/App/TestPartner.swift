#if DEBUG
import SwiftUI

/// The other person in the UI tests and demos: a second, separate vault that talks through the real relay code. Not part of release builds.
@MainActor final class TestPartner {
    private static var one: TestPartner?
    private let ana: ChatCenter, mine: ChatCenter
    private var id: UUID?
    static func begin(_ c: ChatCenter) {
        guard ProcessInfo.processInfo.arguments.contains("-chat"), one == nil, c.store.session.isPrimary, c.talks.isEmpty else { return }
        Task { do { one = try TestPartner(c); try await one?.run() } catch { print("partner: \(error)") } }
    }
    private init(_ c: ChatCenter) throws {
        let root = URL.cachesDirectory.appending(path: "TestPartner-\(UUID())"), m = KeyManager(root: root, iterations: 1000), i = try Identity(), (s, _) = try m.create(pin: "135790", inboxPublicKey: i.agreement().publicKey.rawRepresentation), v = try VaultStore(root: root, session: s, identity: i); try v.update { $0.displayName = "Ana" }
        mine = c; ana = try ChatCenter(v)
    }
    private func picture(_ n: Int, _ w: CGFloat = 900, _ h: CGFloat = 1200) -> Data {
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true; let k = w / 900
        return UIGraphicsImageRenderer(size: .init(width: w, height: h), format: f).image { c in
            let g = CGGradient(colorsSpace: nil, colors: [UIColor(red: 1, green: 0.72, blue: 0.5, alpha: 1).cgColor, UIColor(red: 0.42, green: 0.39, blue: 0.75, alpha: 1).cgColor] as CFArray, locations: nil)!; c.cgContext.drawLinearGradient(g, start: .zero, end: .init(x: 0, y: h), options: [])
            UIColor(white: 1, alpha: 0.92).setFill(); c.cgContext.fillEllipse(in: .init(x: w * 0.56, y: h * 0.14, width: 170 * k, height: 170 * k)); for z in 0..<4 { UIColor(red: 0.1, green: 0.1, blue: 0.21, alpha: 0.35 + 0.2 * CGFloat(z)).setFill(); let p = UIBezierPath(); p.move(to: .init(x: 0, y: h)); p.addLine(to: .init(x: 0, y: h * (0.55 + 0.1 * CGFloat(z)))); for x in 0...6 { p.addLine(to: .init(x: w * CGFloat(x) / 6, y: h * (0.5 + 0.1 * CGFloat(z)) + ((x + z + n) % 2 == 0 ? 90 : -40) * k)) }; p.addLine(to: .init(x: w, y: h)); p.close(); p.fill() }
        }.heicData()!
    }
    private func until(_ f: () -> Bool) async { while !f() { try? await Task.sleep(for: .milliseconds(120)) } }
    private func run() async throws {
        if ProcessInfo.processInfo.arguments.contains("-chatempty") { return try await answer() }
        try mine.changeMe { $0.agreed = true; $0.profile.name = "Sam" }; let t = try await mine.invite(), (v, raw) = try await ana.look(t.pending!.link), a = try await ana.accept(v, raw); id = a
        await until { mine.talk(t.id)?.stage == .asking }; if ProcessInfo.processInfo.arguments.contains("-chatask") { await until { mine.talk(t.id)?.stage == .open } } else { try await mine.approve(t.id) }
        if ProcessInfo.processInfo.arguments.contains("-chatchecked") { try mine.verify(t.id, true) } // the films show a chat whose four words were already compared
        try await ana.setProfile(.init(name: "Ana", picture: await ChatWork.portrait(picture(1, 800, 800)))); try await ana.text("I folded these away for you. Only you get to see them.", in: a); await until { mine.talk(t.id)!.notes.count > 1 }; try await mine.text("Good. Nobody else ever should.", in: t.id)
        await until { ana.talk(a)!.notes.contains { !$0.mine && $0.content != .event(.started) } }; let w = try await ChatWork.photo(picture(2)); try await ana.media(w.data, .photo, rule: .brief(10), caption: "The hill behind the house", size: (w.width, w.height), in: a)
        try await ana.sticker(name: "crane", in: a); await until { mine.talk(t.id)!.notes.count > 4 }; if let n = mine.talk(t.id)!.notes.last(where: { !$0.mine }) { try await mine.mark(n.id, "❤️", in: t.id) }
        let k = try await ChatWork.photo(picture(4, 1200, 900)); try await ana.media(k.data, .photo, rule: .keep, caption: "This one you can keep here", size: (k.width, k.height), in: a)
        let film = try await TestSupport.film(540, 960), dir = film.deletingLastPathComponent(), f = try await ChatWork.film(film, .init(), in: dir); try await ana.media(f.data, .video, rule: .once, size: (f.width, f.height), duration: f.duration, in: a); try? FileManager.default.removeItem(at: film)
        try await ana.post(.init(text: "First snow on the hills", picture: await ChatWork.poster(picture(3)), tint: 4), to: [a]); try await reply(a)
    }
    /// The app invites, and the partner takes the code from the screen's own data.
    private func answer() async throws { await until { mine.talks.contains { $0.pending != nil } }; try? await Task.sleep(for: .seconds(3)); let (v, raw) = try await ana.look(mine.talks.first { $0.pending != nil }!.pending!.link), a = try await ana.accept(v, raw); id = a; try await reply(a) }
    /// Answers what is written, and opens what is sent.
    private func reply(_ a: UUID) async throws {
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(400)); guard let t = ana.talk(a), t.stage == .open else { continue }
            if t.unread > 0 { await ana.readAll(a) }
            for n in t.notes where !n.mine { switch n.content {
                case .media(let m) where n.opened == nil && m.key != nil: _ = try? await ana.open(n.id, in: a); try? await ana.mark(n.id, "😮", in: a)
                case .text("record on"): if !ana.captured { await ana.screen(captured: true) }
                case .text("screenshot please"): if !t.notes.contains(where: { $0.mine && $0.content == .event(.iScreenshot) }) { await ana.screenshot(in: a) }
                case .text("ping"): if !t.notes.contains(where: { $0.mine && $0.content == .text("pong") }) { try? await ana.text("pong", in: a) }
                default: break
            } }
            if t.notes.contains(where: { $0.content == .text("take back") && !$0.mine }), t.notes.contains(where: { if case .media = $0.content { $0.mine } else { false } }) { try? await ana.takeBackAll(in: a) }
        }
    }
}
#endif
