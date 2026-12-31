import Foundation

/// Growing waits after wrong PINs. Uses a clock that date changes can't move; a restart begins the wait again.
struct Lockout: Codable, Equatable {
    var failures = 0
    /// Wrong PINs typed on the lock screen's own keypad, which alone count toward erasing. Optional so older saved counts still read.
    var strikes: Int?
    var stamp: Double = 0
    /// Album PINs only: a count for each album. `failures` is then the highest of them. Optional so older saved counts still read.
    var each: [UUID: Lockout]?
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
    /// Counts a try at one album's PIN before it's checked. Each album has its own count, so opening one says nothing about guesses at another.
    static func tryAlbum(_ id: UUID, at now: Double = Lockout.uptime) throws {
        guard var all = load(albums) else { throw VaultError.lockedOut }
        // A count saved before albums had their own goes for whichever is tried next.
        var one = all.each == nil ? Lockout(failures: all.failures, stamp: all.stamp) : all.each?[id] ?? Lockout()
        if now < one.stamp { one.rebase(at: now); if all.each == nil { all.stamp = one.stamp } else { all.each?[id] = one }; try all.save(albums) }
        guard one.remaining(at: now) <= 0 else { throw VaultError.lockedOut }
        one.fail(at: now); all.each = all.each ?? [:]; all.each?[id] = one; all.settle(); try all.save(albums)
    }
    static func clearAlbum(_ id: UUID) { guard var all = load(albums), all.each?[id] != nil else { return }; all.each?[id] = nil; all.settle(); try? all.save(albums) }
    private mutating func settle() { let top = each?.values.max { $0.failures < $1.failures }; failures = top?.failures ?? 0; stamp = top?.stamp ?? 0 }
}
