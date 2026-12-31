import Foundation

/// Reads the QR codes Google Authenticator shows under "Transfer accounts". They hold several accounts each.
enum CodeMigration {
    static func read(_ text: String) -> [CodeSetup]? { batch(text)?.codes }
    /// The accounts that can be used here, and how many couldn't be brought over.
    static func batch(_ text: String) -> (codes: [CodeSetup], left: Int)? {
        guard text.count < 20_000, let c = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), c.scheme?.lowercased() == "otpauth-migration",
              let q = c.queryItems?.first(where: { $0.name == "data" })?.value, let d = Data(base64Encoded: q.replacingOccurrences(of: " ", with: "+")), let top = fields(d) else { return nil }
        let all = top.filter { $0.0 == 1 }
        let codes = all.compactMap { f -> CodeSetup? in
            guard let p = f.2.flatMap(fields) else { return nil }
            func text(_ n: Int) -> String { p.last { $0.0 == n }?.2.flatMap { String(data: $0, encoding: .utf8) } ?? "" }; func number(_ n: Int) -> UInt64 { p.last { $0.0 == n }?.1 ?? 0 }
            guard let s = p.last(where: { $0.0 == 1 })?.2, !s.isEmpty, number(6) == 2, let h = [0: "SHA1", 1: "SHA1", 2: "SHA256", 3: "SHA512"][number(4)] else { return nil } // counter-based codes and MD5 aren't supported
            var u = URLComponents(); u.scheme = "otpauth"; u.host = "totp"; u.path = "/" + text(2)
            u.queryItems = [.init(name: "secret", value: base32(s)), .init(name: "issuer", value: text(3)), .init(name: "algorithm", value: h), .init(name: "digits", value: number(5) == 2 ? "8" : "6")]
            return u.string.flatMap(CodeSetup.init)
        }
        return (codes, all.count - codes.count)
    }
    /// The smallest possible reader for this format: field number, a number, or bytes. Anything odd gives nil.
    private static func fields(_ d: Data) -> [(Int, UInt64, Data?)]? {
        var out: [(Int, UInt64, Data?)] = [], b = Array(d)[...]
        func varint() -> UInt64? { var v: UInt64 = 0, shift: UInt64 = 0; while let x = b.popFirst() { v |= UInt64(x & 127) << shift; if x < 128 { return v }; shift += 7; if shift > 63 { return nil } }; return nil }
        while !b.isEmpty {
            guard out.count < 1000, let key = varint(), key >> 3 > 0, key >> 3 < 100 else { return nil }
            switch key & 7 { case 0: guard let v = varint() else { return nil }; out.append((Int(key >> 3), v, nil)); case 2: guard let n = varint(), n <= UInt64(b.count) else { return nil }; out.append((Int(key >> 3), 0, Data(b.prefix(Int(n))))); b = b.dropFirst(Int(n)); default: return nil }
        }
        return out
    }
    static func base32(_ d: Data) -> String {
        let a = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567"); var out = "", v: UInt32 = 0, bits = 0
        for x in d { v = v << 8 | UInt32(x); bits += 8; while bits >= 5 { bits -= 5; out.append(a[Int(v >> UInt32(bits) & 31)]) }; v &= (1 << UInt32(bits)) - 1 }
        if bits > 0 { out.append(a[Int(v << UInt32(5 - bits) & 31)]) }; return out
    }
}
