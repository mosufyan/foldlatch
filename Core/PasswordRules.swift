import Foundation

/// Makes a password a site will accept, from the rules it states ("minlength: 12; required: lower, upper; allowed: [-_]").
enum PasswordRules {
    static let lower = Set("abcdefghijklmnopqrstuvwxyz"), upper = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZ"), digit = Set("0123456789"), special = Set("-~!@#$%^&*_+=`|(){}[:;\"'<>,.?]")
    struct Parsed: Equatable { var required: [Set<Character>] = [], allowed: Set<Character> = [], min = 0, max = 128, run = Int.max }

    static func parse(_ text: String) -> Parsed {
        var p = Parsed()
        for part in split(text, ";") {
            guard let colon = part.firstIndex(of: ":") else { continue }
            let name = part[..<colon].trimmingCharacters(in: .whitespaces).lowercased(), value = part[part.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            switch name {
            case "required": let s = letters(value); if !s.isEmpty { p.required.append(s) }
            case "allowed": p.allowed.formUnion(letters(value))
            case "minlength": p.min = Swift.max(p.min, Swift.min(128, Swift.max(0, Int(value) ?? 0)))
            case "maxlength": if let n = Int(value), n > 0 { p.max = Swift.min(p.max, n) }
            case "max-consecutive": if let n = Int(value), n > 0 { p.run = Swift.min(p.run, n) }
            default: break
            }
        }
        return p
    }
    /// Splits at a separator, but not inside a [list of characters].
    private static func split(_ s: String, _ at: Character) -> [String] {
        var out = [""], inside = false; let c = Array(s)
        for (i, x) in c.enumerated() {
            if x == "[", !inside { inside = true } else if x == "]", inside, i + 1 == c.count || " ,;".contains(c[i + 1]) { inside = false }
            if x == at, !inside { out.append("") } else { out[out.count - 1].append(x) }
        }
        return out
    }
    private static func letters(_ v: String) -> Set<Character> {
        split(v, ",").reduce(into: []) { r, raw in
            let t = raw.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("["), t.hasSuffix("]"), t.count > 2 { r.formUnion(t.dropFirst().dropLast().filter { $0.isASCII && $0 != " " }); return }
            switch t.lowercased() { case "lower": r.formUnion(lower); case "upper": r.formUnion(upper); case "digit": r.formUnion(digit); case "special": r.formUnion(special); case "ascii-printable", "unicode": r.formUnion(lower.union(upper).union(digit).union(special)); default: break }
        }
    }
    static func make(_ text: String?) -> String {
        var p = parse(text ?? "")
        if p.required.isEmpty, p.allowed.isEmpty { p.required = [lower, upper, digit, ["-"]] }
        let all = Array(p.required.reduce(p.allowed) { $0.union($1) }).sorted(), n = Swift.max(Swift.min(Swift.max(20, p.min), Swift.max(p.max, p.min)), Swift.min(p.required.count, 128))
        var g = SystemRandomNumberGenerator()
        // Drawing whole passwords until one fits keeps every allowed password equally likely.
        for _ in 0..<5000 { let s = String((0..<n).map { _ in all.randomElement(using: &g)! }); if fits(s, p) { return s } }
        // Rules so tight that chance rarely meets them: place one of each, then fill and shuffle.
        for _ in 0..<5000 { var c = p.required.map { $0.sorted().randomElement(using: &g)! }; while c.count < n { c.append(all.randomElement(using: &g)!) }; c.shuffle(using: &g); let s = String(c); if fits(s, p) { return s } }
        return String((0..<n).map { _ in all.randomElement(using: &g)! })
    }
    static func fits(_ s: String, _ p: Parsed) -> Bool {
        guard p.required.allSatisfy({ r in s.contains(where: r.contains) }) else { return false }
        var last: Character?, run = 0; for c in s { run = c == last ? run + 1 : 1; last = c; if run > p.run { return false } }; return true
    }
}
