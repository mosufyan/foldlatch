import CryptoKit
import Foundation

/// 256 random bits written as 14 groups of 4 characters. The last group is a checksum that catches typing mistakes.
struct RecoveryKey: Equatable {
    let bytes: Data
    private static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")

    init() { bytes = .random(32) }
    /// The key is 256 random bits, so a plain hash gives nothing away.
    var digest: Data { Data(SHA256.hash(data: Data("foldlatch/1/made".utf8) + bytes)) }
    init(bytes: Data) { self.bytes = bytes }

    init(text: String) throws {
        var values: [UInt8] = []
        for ch in text.uppercased() where !ch.isWhitespace && ch != "-" {
            let c: Character = ch == "O" ? "0" : (ch == "I" || ch == "L") ? "1" : ch
            guard let i = Self.alphabet.firstIndex(of: c) else { throw VaultError.wrongRecoveryKey }
            values.append(UInt8(i))
        }
        guard values.count == 56 else { throw VaultError.wrongRecoveryKey }
        var out = Data(), acc: UInt32 = 0, bits = 0
        for v in values.prefix(52) {
            acc = (acc << 5) | UInt32(v); bits += 5
            if bits >= 8 { bits -= 8; out.append(UInt8(truncatingIfNeeded: acc >> UInt32(bits))); acc &= (1 << UInt32(bits)) - 1 }
        }
        bytes = out
        guard out.count == 32, Self.encode(out) == String(values.map { Self.alphabet[Int($0)] }) else { throw VaultError.wrongRecoveryKey }
    }

    var text: String {
        let s = Array(Self.encode(bytes))
        return stride(from: 0, to: s.count, by: 4).map { String(s[$0 ..< $0 + 4]) }.joined(separator: "-")
    }

    private static func base32(_ d: Data) -> String {
        var s = "", acc: UInt32 = 0, bits = 0
        for b in d {
            acc = (acc << 8) | UInt32(b); bits += 8
            while bits >= 5 { bits -= 5; s.append(alphabet[Int((acc >> UInt32(bits)) & 31)]) }
            acc &= (1 << UInt32(bits)) - 1
        }
        if bits > 0 { s.append(alphabet[Int((acc << UInt32(5 - bits)) & 31)]) }
        return s
    }
    private static func encode(_ d: Data) -> String { base32(d) + base32(Data(SHA256.hash(data: d))).prefix(4) }
}
