import Foundation

/// Growing waits after wrong PINs. Uses a clock that date changes can't move; a restart begins the wait again.
struct Lockout: Codable, Equatable {
    var failures = 0
    /// Wrong PINs typed on the lock screen's own keypad, which alone count toward erasing. Optional so older saved counts still read.
    var strikes: Int?
    var stamp: Double = 0
    static let account = "lockout"
    static func delay(after failures: Int) -> Double {
        switch failures { case ..<5: 0; case 5: 30; case 6: 60; case 7: 300; case 8: 900; default: 3600 }
    }
    /// Seconds since the phone started, counting sleep.
    static var uptime: Double { var t = timespec(); clock_gettime(CLOCK_MONOTONIC_RAW, &t); return Double(t.tv_sec) + Double(t.tv_nsec) / 1e9 }

    mutating func fail(at now: Double = Lockout.uptime) { failures += 1; stamp = now }
    mutating func remaining(at now: Double = Lockout.uptime) -> Double {
        if now < stamp { stamp = now }
        return max(0, Self.delay(after: failures) - (now - stamp))
    }
    /// Run once at launch and saved, so a restart begins the wait again rather than stretching it.
    mutating func rebase(at now: Double = Lockout.uptime) { if now < stamp { stamp = now } }
    /// Nil when the Keychain can't be read, for example when iOS starts the app on a locked phone. That is not the same as no failures.
    static func load(_ account: String = account) -> Lockout? {
        do { return try Keychain.get(account).map { try JSONDecoder().decode(Lockout.self, from: $0) } ?? Lockout() } catch { return nil }
    }
    func save(_ account: String = Self.account) throws { try Keychain.set(JSONEncoder().encode(self), account) }
    /// Album PINs keep their own count, with the same growing waits, so locking and reopening the vault buys no extra guesses.
    static let albums = "album-lockout"
}
