import CryptoKit
import Foundation

/// Time-based one-time codes (RFC 6238), made on the phone.
struct OneTimeCode: Equatable, Sendable {
    enum Hash: String, Sendable { case sha1 = "SHA1", sha256 = "SHA256", sha512 = "SHA512" }
    var secret: Data, hash = Hash.sha1, digits = 6, period = 30

    init(secret: Data, hash: Hash = .sha1, digits: Int = 6, period: Int = 30) { self.secret = secret; self.hash = hash; self.digits = digits; self.period = period }
    /// Reads an otpauth:// link from a QR code, or the bare setup key a site shows beside it.
    init?(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard CodeSetup.schemes.contains(where: { t.lowercased().hasPrefix($0 + ":") }) else { guard let d = Self.base32(t), d.count >= 5 else { return nil }; self.init(secret: d); return }
        guard let c = URLComponents(string: t), c.host?.lowercased() == "totp" else { return nil }
        func q(_ n: String) -> String? { c.queryItems?.first { $0.name.lowercased() == n }?.value }
        guard let s = q("secret").flatMap(Self.base32), !s.isEmpty else { return nil }
        guard let h = Hash(rawValue: (q("algorithm") ?? "SHA1").uppercased().replacingOccurrences(of: "-", with: "")), let d = Int(q("digits") ?? "6"), (6...8).contains(d), let p = Int(q("period") ?? "30"), (10...300).contains(p) else { return nil }
        self.init(secret: s, hash: h, digits: d, period: p)
    }
    /// The setup link, written out again.
    func link(issuer: String, account: String) -> String {
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567"); var s = "", bits = 0, v: UInt32 = 0
        for b in secret { v = (v << 8 | UInt32(b)) & 0xfffff; bits += 8; while bits >= 5 { bits -= 5; s.append(letters[Int(v >> UInt32(bits)) & 31]) } }
        if bits > 0 { s.append(letters[Int(v << UInt32(5 - bits)) & 31]) }
        var c = URLComponents(); c.scheme = "otpauth"; c.host = "totp"; c.path = "/" + (account.isEmpty ? "Account" : account)
        c.queryItems = [.init(name: "secret", value: s), .init(name: "algorithm", value: hash.rawValue), .init(name: "digits", value: "\(digits)"), .init(name: "period", value: "\(period)")] + (issuer.isEmpty ? [] : [.init(name: "issuer", value: issuer)])
        return c.string ?? s
    }
    func code(at date: Date = .now) -> String {
        var counter = Data(); counter.appendInt(UInt64(max(0, date.timeIntervalSince1970)) / UInt64(period))
        let k = SymmetricKey(data: secret)
        let mac = switch hash { case .sha1: Data(HMAC<Insecure.SHA1>.authenticationCode(for: counter, using: k)); case .sha256: Data(HMAC<SHA256>.authenticationCode(for: counter, using: k)); case .sha512: Data(HMAC<SHA512>.authenticationCode(for: counter, using: k)) }
        let n = mac.int(at: Int(mac.last! & 15), as: UInt32.self) & 0x7fff_ffff, limit = UInt32(pow(10, Double(digits))), s = String(n % limit)
        return String(repeating: "0", count: digits - s.count) + s
    }
    func secondsLeft(at date: Date = .now) -> Int { period - Int(date.timeIntervalSince1970) % period }

    static func base32(_ s: String) -> Data? {
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567"); var bits = 0, value: UInt32 = 0, out = Data()
        for c in s.uppercased() where !" -=".contains(c) {
            guard let i = letters.firstIndex(of: c) else { return nil }
            value = (value << 5 | UInt32(i)) & 0xffff; bits += 5
            if bits >= 8 { bits -= 8; out.append(UInt8(truncatingIfNeeded: value >> UInt32(bits))) }
        }
        return out
    }
}

/// What a site's setup link or QR code says: whose account it is for, and the secret.
struct CodeSetup: Identifiable, Equatable, Sendable {
    /// iOS sends these to the app chosen in Settings for setting up codes.
    static let schemes = ["otpauth", "apple-otpauth"]
    let id = UUID(), link: String, issuer: String, account: String, code: OneTimeCode
    init?(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines); guard t.count < 2000, let code = OneTimeCode(t) else { return nil }
        self.code = code; link = t
        guard let c = URLComponents(string: t), c.scheme.map({ Self.schemes.contains($0.lowercased()) }) == true else { issuer = ""; account = ""; return }
        let label = c.path.drop { $0 == "/" }.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        // Some apps send an empty issuer beside a label that names the site.
        let named = c.queryItems?.first { $0.name.lowercased() == "issuer" }?.value ?? ""
        issuer = String((named.isEmpty && label.count == 2 ? label[0] : named).prefix(80)); account = String((label.last ?? "").prefix(120))
    }
    static func == (a: Self, b: Self) -> Bool { a.id == b.id }
}
