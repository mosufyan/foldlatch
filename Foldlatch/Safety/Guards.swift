import CallKit
import Foundation
import Observation

/// Like Apple's own hour of delay for stolen phones: changes that would let someone in, or lock the owner out, wait an hour.
/// Locking, stopping a share and removing a person never wait.
struct SlowDown: Codable, Equatable, Sendable {
    static let wait = 3600.0, window = 1800.0
    enum State: Equatable { case idle, waiting(Double), open(Double) }
    /// Uptime, not the date, which a thief could change. A restart begins the hour again.
    var asked: Double?
    mutating func ask(at now: Double = Lockout.uptime) { asked = now }
    mutating func rebase(at now: Double = Lockout.uptime) { if let a = asked, now < a { asked = now } }
    func state(at now: Double = Lockout.uptime) -> State {
        guard let a = asked else { return .idle }; let e = now < a ? 0 : now - a
        return e < Self.wait ? .waiting(Self.wait - e) : e < Self.wait + Self.window ? .open(Self.wait + Self.window - e) : .idle
    }
}
extension VaultIndex { var mustWait: Bool { guard let s = slow else { return false }; if case .open = s.state() { return false }; return true } }

/// Notices that a call is on, and nothing about who it is with. Scammers stay on the line while they talk people through handing over codes.
@MainActor @Observable final class CallWatch: NSObject, CXCallObserverDelegate {
    static let shared = CallWatch()
    private(set) var onCall = false
    @ObservationIgnored private let observer: CXCallObserver?
    override init() {
        // Apple doesn't allow call features in apps in mainland China.
        observer = Locale.current.region?.identifier == "CN" ? nil : CXCallObserver(); super.init(); observer?.setDelegate(self, queue: .main); look()
    }
    private func look() { onCall = observer?.calls.contains { !$0.hasEnded } ?? false }
    nonisolated func callObserver(_ o: CXCallObserver, callChanged c: CXCall) { MainActor.assumeIsolated { look() } }
}

/// Tells a quick turn onto its face from holding the phone overhead in bed: it must have been facing up moments before.
struct FlipDetector {
    private var up: TimeInterval?, down: TimeInterval?
    /// `z` is gravity through the screen: -1 lying face up, +1 lying face down.
    mutating func turned(z: Double, at t: TimeInterval) -> Bool {
        if z < 0.3 { up = t }
        guard z > 0.8 else { down = nil; return false }
        if let u = up, t - u < 1.2 { up = nil; down = nil; return true }
        guard z > 0.93 else { return false }
        if let d = down { if t - d > 1.5 { down = nil; return true } } else { down = t }
        return false
    }
}

/// What someone walking up should see instead of the vault. Kept inside the vault, so the choice is as private as the rest.
struct Cover: Codable, Equatable, Sendable {
    enum Topic: String, Codable, CaseIterable, Sendable { case ai, tech, science, recipes, football, travel, search, page }
    enum Engine: String, Codable, CaseIterable, Sendable { case google = "Google", duck = "DuckDuckGo", bing = "Bing" }
    var topic = Topic.ai, text = "", engine = Engine.google, outside = false
    static func searches(_ t: Topic) -> [String] { switch t {
        case .ai: ["what is the latest in AI", "AI news this week", "how do AI agents work", "best AI models compared"]; case .tech: ["latest technology news", "how does 5G work", "best laptops this year", "what is quantum computing"]
        case .science: ["latest space news", "how do vaccines work", "new science discoveries", "how do black holes form"]; case .recipes: ["easy dinner recipes", "how to make fresh pasta", "quick lunch ideas", "best banana bread recipe"]
        case .football: ["football results today", "premier league table", "champions league fixtures", "transfer news"]; case .travel: ["best places to visit in spring", "cheap weekend trips", "how to pack light", "best time to visit japan"]; case .search, .page: [] } }
    var url: URL? {
        let own = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if topic == .page { guard let u = LinkCheck.address(own), u.scheme?.lowercased() == "https" else { return Cover().url }; return u }
        let words = topic == .search && !own.isEmpty ? own : Self.searches(topic == .search ? .ai : topic).randomElement()!
        let base = switch engine { case .google: "https://www.google.com/search"; case .duck: "https://duckduckgo.com/"; case .bing: "https://www.bing.com/search" }
        var c = URLComponents(string: base)!; c.queryItems = [.init(name: "q", value: words)]; return c.url
    }
}
