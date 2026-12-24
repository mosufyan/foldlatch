import Foundation

/// Splits the recovery key into three sheets. Any two rebuild it; one alone reveals nothing (Shamir's scheme over GF(256)).
enum RecoverySheets {
    private static func mul(_ a: UInt8, _ b: UInt8) -> UInt8 {
        var a = a, b = b, r: UInt8 = 0
        for _ in 0..<8 { r ^= a & (0 &- (b & 1)); let hi = 0 &- (a >> 7); a = (a << 1) ^ (0x1b & hi); b >>= 1 }
        return r
    }
    private static func inverse(_ a: UInt8) -> UInt8 { var r: UInt8 = 1; for _ in 0..<254 { r = mul(r, a) }; return r }
    private static let letters = Array("ABC")

    /// The set tag stops sheets from two different keys being combined by mistake.
    static func split(_ key: RecoveryKey) -> [String] {
        let slope = Data.random(32), tag = String(RecoveryKey().text.prefix(4))
        return (1...3).map { x in
            let y = Data(zip(key.bytes, slope).map { $0 ^ mul($1, UInt8(x)) })
            return "\(letters[x - 1])-\(tag)-\(RecoveryKey(bytes: y).text)"
        }
    }
    static func combine(_ a: String, _ b: String) throws -> RecoveryKey {
        let (x1, t1, y1) = try parse(a), (x2, t2, y2) = try parse(b)
        guard x1 != x2, t1 == t2, y1 != y2 else { throw VaultError.wrongRecoveryKey }
        let d = inverse(x1 ^ x2), l1 = mul(x2, d), l2 = mul(x1, d)
        return RecoveryKey(bytes: Data(zip(y1, y2).map { mul($0, l1) ^ mul($1, l2) }))
    }
    private static func parse(_ s: String) throws -> (UInt8, String, Data) {
        let c = s.uppercased().filter { !$0.isWhitespace && $0 != "-" }
        guard c.count == 61, let i = letters.firstIndex(of: c.first!) else { throw VaultError.wrongRecoveryKey }
        return (UInt8(i + 1), String(c.dropFirst().prefix(4)), try RecoveryKey(text: String(c.dropFirst(5))).bytes)
    }
}
