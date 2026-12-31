import CryptoKit
import Foundation

enum PasswordMaker {
    struct Recipe: Equatable { var memorable = false, length = 20, words = 5, digits = true, symbols = true, avoidLookalikes = true }
    private static func pick<T>(_ a: [T]) -> T { var g = SystemRandomNumberGenerator(); return a.randomElement(using: &g)! }

    static func make(_ r: Recipe) -> String { r.memorable ? memorable(r.words) : random(r) }
    static func random(_ r: Recipe) -> String {
        func set(_ s: String) -> [Character] { s.filter { !r.avoidLookalikes || !"l1IO0o|".contains($0) }.map { $0 } }
        let sets = [set("abcdefghijklmnopqrstuvwxyz"), set("ABCDEFGHIJKLMNOPQRSTUVWXYZ")] + (r.digits ? [set("0123456789")] : []) + (r.symbols ? [set("!@#$%^&*-_=+?")] : []), all = sets.flatMap { $0 }
        // Drawn again until every kind appears, which keeps the choice even. Placing one of each first would not.
        while true { let p = (0..<max(8, r.length)).map { _ in pick(all) }; if sets.allSatisfy({ s in p.contains { s.contains($0) } }) { return String(p) } }
    }
    private static let start = "b c d f g h j k l m n p r s t v w z br cl dr fl gr pl st tr".split(separator: " ").map(String.init), middle = ["a", "e", "i", "o", "u"], end = ["l", "m", "n", "r", "s", "t"]
    /// Made-up words that can be said aloud: about 26 × 5 × 18 × 5 × 6 choices each, or 16 bits.
    static func memorable(_ words: Int) -> String { (0..<max(4, words)).map { _ in pick(start) + pick(middle) + pick(Array(start.prefix(18))) + pick(middle) + pick(end) }.joined(separator: "-") }
}

enum PasswordStrength: Int, Comparable, Sendable {
    case weak, fair, strong
    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    var name: String { switch self { case .weak: "Weak"; case .fair: "Fair"; case .strong: "Strong" } }
    private static let common = "password qwerty letmein welcome admin login iloveyou monkey dragon football baseball sunshine princess abc123 master shadow michael superman batman trustno passw0rd secret hello freedom whatever starwars asdf zxcv 1q2w3e changeme default root test summer winter spring autumn christopher jennifer elizabeth alexander charlotte jessica michelle nicholas liverpool manchester barcelona arsenal chelsea chocolate computer internet butterfly samsung pokemon".split(separator: " ").map(String.init)
    /// Estimates how many guesses a password takes, after shrinking the parts attackers try first: common words, runs and repeats.
    static func bits(_ p: String) -> Double {
        var s = p.lowercased().replacingOccurrences(of: "@", with: "a").replacingOccurrences(of: "$", with: "s").replacingOccurrences(of: "0", with: "o").replacingOccurrences(of: "3", with: "e"), extra = 0.0
        for w in common where s.contains(w) { s = s.replacingOccurrences(of: w, with: ""); extra += 6 }
        if let y = s.range(of: "(19|2[o0])[0-9o]{2}", options: .regularExpression) { s.removeSubrange(y); extra += 6 }
        var useful = 0.0, last: UInt32?, step: Int?
        for u in s.unicodeScalars { let d = last.map { Int(u.value) - Int($0) }; useful += d != nil && abs(d!) <= 1 && d == step ? 0.15 : d == 0 ? 0.4 : 1; step = d; last = u.value }
        let pool = [("[a-z]", 26.0), ("[A-Z]", 26), ("[0-9]", 10), ("[^A-Za-z0-9]", 33)].reduce(0) { $0 + (p.range(of: $1.0, options: .regularExpression) != nil ? $1.1 : 0) }
        let variety = Double(Set(s).count) / Double(max(1, min(s.count, 12)))
        return useful * log2(max(2, pool)) * min(1, 0.35 + variety) + extra
    }
    /// One unbroken run of small letters, perhaps with a capital first and a few digits or signs after it. It may be words or names
    /// run together, which this estimate can't tell from chance, so it is never called strong.
    static func maybeWords(_ p: String) -> Bool { p.range(of: "^[A-Z]?[a-z]+[^A-Za-z]{0,6}$", options: .regularExpression) != nil }
    static func of(_ p: String) -> PasswordStrength { let b = bits(p); return b < 45 ? .weak : b < 70 || maybeWords(p) ? .fair : .strong }
}

/// Problems worth fixing. All found on the phone, except leaks, which are looked up only when the owner asks.
struct SecretCheck: Sendable {
    enum Problem: String, CaseIterable, Sendable { case leaked, breached, reused, weak, insecure, expiring, noCode }
    var found: [Problem: [UUID]] = [:]
    var count: Int { Problem.allCases.filter { $0 != .noCode }.reduce(0) { $0 + (found[$1]?.count ?? 0) } }
    /// How many saved passwords have none of the real problems, and out of how many. Suggestions such as adding a code don't count against it.
    var good = 0, total = 0
    /// 0 to 100, or nil with no passwords saved.
    var score: Int? { total == 0 ? nil : Int((Double(good) / Double(total) * 100).rounded()) }
    private static let known: Set<String> = ["google.com", "apple.com", "icloud.com", "github.com", "gitlab.com", "microsoft.com", "live.com", "amazon.com", "aws.amazon.com", "facebook.com", "instagram.com", "x.com", "twitter.com", "linkedin.com", "reddit.com", "dropbox.com", "paypal.com", "discord.com", "slack.com", "twitch.tv", "openai.com", "anthropic.com", "cloudflare.com", "digitalocean.com", "npmjs.com", "stripe.com", "coinbase.com", "proton.me", "wordpress.com", "atlassian.com"]

    static func run(_ records: [PrivateRecord], leaked: Set<UUID> = [], breached: Set<UUID> = [], now: Date = .now) -> SecretCheck {
        var c = SecretCheck(), users: [String: [UUID]] = [:]
        for r in records where r.isActive {
            let passwords = r.fields.filter { $0.secret && $0.style == nil && $0.label.localizedCaseInsensitiveContains("password") && !$0.value.isEmpty }.map(\.value)
            for p in Set(passwords) { users[p, default: []].append(r.id) }
            if passwords.contains(where: { PasswordStrength.of($0) == .weak }) { c.found[.weak, default: []].append(r.id) }
            if r.fields.contains(where: { $0.style == .url && $0.value.lowercased().hasPrefix("http://") && !passwords.isEmpty }) { c.found[.insecure, default: []].append(r.id) }
            if let e = r.expires, e < now.addingTimeInterval(60 * 86_400) { c.found[.expiring, default: []].append(r.id) }
            if r.kind == .login, let h = r.website.flatMap(PrivateRecord.host), known.contains(where: { h == $0 || h.hasSuffix("." + $0) }), !r.fields.contains(where: { $0.style == .code && !$0.value.isEmpty }) { c.found[.noCode, default: []].append(r.id) }
            if leaked.contains(r.id) { c.found[.leaked, default: []].append(r.id) }
            if breached.contains(r.id) { c.found[.breached, default: []].append(r.id) }
        }
        let reused = Set(users.values.filter { $0.count > 1 }.flatMap { $0 }); if !reused.isEmpty { c.found[.reused] = records.map(\.id).filter(reused.contains) }
        let holding = Set(users.values.flatMap { $0 }), bad = Set([Problem.leaked, .breached, .reused, .weak, .insecure].flatMap { c.found[$0] ?? [] })
        c.total = holding.count; c.good = holding.subtracting(bad).count
        return c
    }
}

/// Asks Have I Been Pwned whether a password is in a known leak. Only the first 5 characters of its SHA-1 leave the phone,
/// which hundreds of other passwords share, and padding hides the size of the reply. Off unless the owner runs it.
enum LeakCheck {
    typealias Fetch = @Sendable (URLRequest) async throws -> (Data, Int)
    static let fetch: Fetch = { r in
        let s = URLSession(configuration: .ephemeral); defer { s.finishTasksAndInvalidate() }
        let (d, a) = try await s.data(for: r); return (d, (a as? HTTPURLResponse)?.statusCode ?? 0)
    }
    static func isLeaked(_ password: String, fetch: Fetch = fetch) async throws -> Bool {
        let h = Insecure.SHA1.hash(data: Data(password.utf8)).map { String(format: "%02X", $0) }.joined()
        var r = URLRequest(url: URL(string: "https://api.pwnedpasswords.com/range/\(h.prefix(5))")!); r.setValue("true", forHTTPHeaderField: "Add-Padding"); r.setValue("PasswordCheck/1", forHTTPHeaderField: "User-Agent"); r.httpShouldHandleCookies = false; r.timeoutInterval = 20
        let (d, status) = try await fetch(r); guard status == 200, let t = String(data: d, encoding: .utf8) else { throw VaultError.offline }
        return t.split(whereSeparator: \.isNewline).contains { l in let p = l.split(separator: ":"); return p.count == 2 && p[0].uppercased() == h.dropFirst(5) && (Int(p[1]) ?? 0) > 0 }
    }
    static func run(_ records: [PrivateRecord], fetch: @escaping Fetch = fetch) async throws -> Set<UUID> {
        var seen: [String: Bool] = [:], out = Set<UUID>()
        for r in records where r.isActive { for f in r.fields where f.secret && f.style == nil && f.label.localizedCaseInsensitiveContains("password") && !f.value.isEmpty {
            try Task.checkCancellation()
            if seen[f.value] == nil { seen[f.value] = try await isLeaked(f.value, fetch: fetch) }
            if seen[f.value] == true { out.insert(r.id) }
        } }
        return out
    }
}

/// Sites that were breached after you last changed your password there. Have I Been Pwned's public list of breached sites is
/// downloaded whole and compared with your logins on this phone, so nothing about you or your accounts is sent.
enum BreachWatch {
    struct Breach: Decodable, Equatable, Sendable {
        let Title: String, Domain: String, AddedDate: Date
        var IsVerified = true, IsFabricated = false, IsSpamList = false, IsRetired = false
        var DataClasses: [String] = []
        enum CodingKeys: String, CodingKey { case Title, Domain, AddedDate, IsVerified, IsFabricated, IsSpamList, IsRetired, DataClasses }
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            Title = try c.decode(String.self, forKey: .Title); Domain = try c.decode(String.self, forKey: .Domain).lowercased(); AddedDate = try c.decode(Date.self, forKey: .AddedDate)
            IsVerified = (try? c.decode(Bool.self, forKey: .IsVerified)) ?? true; IsFabricated = (try? c.decode(Bool.self, forKey: .IsFabricated)) ?? false
            IsSpamList = (try? c.decode(Bool.self, forKey: .IsSpamList)) ?? false; IsRetired = (try? c.decode(Bool.self, forKey: .IsRetired)) ?? false
            DataClasses = (try? c.decode([String].self, forKey: .DataClasses)) ?? []
        }
        /// Only real breaches of a named site that took passwords matter here.
        var counts: Bool { IsVerified && !IsFabricated && !IsSpamList && !IsRetired && !Domain.isEmpty && DataClasses.contains { $0.localizedCaseInsensitiveContains("password") } }
    }
    static func parse(_ d: Data) throws -> [Breach] {
        let j = JSONDecoder(); j.dateDecodingStrategy = .custom { dec in
            let s = try dec.singleValueContainer().decode(String.self)
            if let x = ISO8601DateFormatter().date(from: s) { return x }
            throw DecodingError.dataCorrupted(.init(codingPath: dec.codingPath, debugDescription: "date"))
        }
        return try j.decode([Breach].self, from: d).filter(\.counts)
    }
    static func list(fetch: LeakCheck.Fetch = LeakCheck.fetch) async throws -> [Breach] {
        var r = URLRequest(url: URL(string: "https://haveibeenpwned.com/api/v3/breaches")!); r.setValue("PasswordCheck/1", forHTTPHeaderField: "User-Agent"); r.httpShouldHandleCookies = false; r.timeoutInterval = 30
        let (d, status) = try await fetch(r); guard status == 200 else { throw VaultError.offline }
        return try parse(d)
    }
    /// When this login's password last changed. Records from before that was kept use the newest replaced password, or their last edit.
    static func changed(_ r: PrivateRecord) -> Date {
        r.passwordChanged ?? (r.history ?? []).filter { $0.label.localizedCaseInsensitiveContains("password") }.map(\.date).max() ?? r.updatedAt
    }
    /// Logins whose site was breached, made public after their password last changed, with the breach's name.
    static func match(_ records: [PrivateRecord], _ breaches: [Breach]) -> [UUID: String] {
        var out: [UUID: String] = [:]
        for r in records where r.isActive && r.kind == .login {
            guard let h = r.website.flatMap(PrivateRecord.host)?.lowercased(), r.fields.contains(where: { $0.secret && $0.label.localizedCaseInsensitiveContains("password") && !$0.value.isEmpty }) else { continue }
            let site = h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
            if let b = breaches.filter({ site == $0.Domain || site.hasSuffix("." + $0.Domain) }).max(by: { $0.AddedDate < $1.AddedDate }), b.AddedDate > changed(r) { out[r.id] = b.Title }
        }
        return out
    }
}

/// Finds the page where a site lets people change their password. Many sites answer at one agreed address, which sends the visitor on to
/// it (W3C, "A Well-Known URL for Changing Passwords"). Nothing is asked until the owner taps, and only the saved site is asked.
enum PasswordChange {
    /// The last answer's status, after any redirects.
    typealias Status = @Sendable (URL) async throws -> Int

    /// The home page of the site a login is saved for, always encrypted. Nil without a public site to go to.
    static func site(_ r: PrivateRecord) -> URL? {
        guard r.kind == .login, r.mainPassword != nil, let t = r.website?.trimmingCharacters(in: .whitespacesAndNewlines),
              let c = URLComponents(string: t.contains("://") ? t : "https://" + t), let scheme = c.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = c.encodedHost?.lowercased(), !host.isEmpty, host.allSatisfy(\.isASCII), !LinkCheck.isPrivate(host) else { return nil }
        // Built from the name alone, so a user name, path or code saved with the address is never sent. A port for http isn't one for https.
        var u = URLComponents(); u.scheme = "https"; u.encodedHost = host; if scheme == "https" { u.port = c.port }; u.path = "/"
        return u.url
    }
    /// The change page if the site has one, otherwise its home page. Some sites answer yes to every address, so one that can't exist is asked for too.
    static func page(_ site: URL, status: @escaping Status = status) async -> URL {
        // The browser stops at a dangerous site and says why, so it isn't asked anything first.
        guard !LinkCheck.findings(site).contains(where: { $0.level == .danger }) else { return site }
        let change = site.appending(path: ".well-known/change-password"), none = site.appending(path: ".well-known/resource-that-should-not-exist-whose-status-code-should-not-be-200")
        async let a = try? status(change); async let b = try? status(none)
        guard let yes = await a, let no = await b, (200..<300).contains(yes), !(200..<300).contains(no) else { return site }
        return change
    }
    /// Follows a site only to other encrypted, public addresses.
    private final class Careful: NSObject, URLSessionTaskDelegate {
        func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest: URLRequest) async -> URLRequest? {
            guard let u = newRequest.url, u.scheme?.lowercased() == "https", let h = u.host(), !LinkCheck.isPrivate(h) else { return nil }; return newRequest
        }
    }
    /// No cookies, no saved logins, nothing kept, and the page itself isn't read.
    static let status: Status = { u in
        let c = URLSessionConfiguration.ephemeral; c.httpCookieStorage = nil; c.httpShouldSetCookies = false; c.urlCredentialStorage = nil; c.urlCache = nil; c.timeoutIntervalForRequest = 8; c.timeoutIntervalForResource = 8
        let s = URLSession(configuration: c, delegate: Careful(), delegateQueue: nil); defer { s.invalidateAndCancel() }
        var r = URLRequest(url: u); r.httpShouldHandleCookies = false; r.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        let (_, a) = try await s.bytes(for: r); return (a as? HTTPURLResponse)?.statusCode ?? 0
    }
}
