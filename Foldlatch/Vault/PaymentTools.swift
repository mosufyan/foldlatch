import Foundation

/// Checks for typing mistakes and formats card and account numbers. All on the phone.
enum PaymentTools {
    static func digits(_ s: String) -> String { String(s.filter { $0.isASCII && $0.isNumber }) }
    /// The check digit every card number carries. It catches a mistyped digit, not a cancelled card.
    static func isCard(_ s: String) -> Bool {
        let d = digits(s).compactMap(\.wholeNumberValue); guard (12...19).contains(d.count), Set(d).count > 1 else { return false }
        return d.reversed().enumerated().reduce(0) { t, x in let v = x.offset % 2 == 1 ? x.element * 2 : x.element; return t + (v > 9 ? v - 9 : v) } % 10 == 0
    }
    static func network(_ s: String) -> String? {
        let d = digits(s); func p(_ n: Int) -> Int { Int(d.prefix(n)) ?? 0 }
        guard d.count >= 2 else { return nil }
        if d.hasPrefix("4") { return "Visa" }
        if (51...55).contains(p(2)) || (d.count >= 4 && (2221...2720).contains(p(4))) { return "Mastercard" }
        if [34, 37].contains(p(2)) { return "American Express" }
        if d.count >= 4, (3528...3589).contains(p(4)) { return "JCB" }
        if [36, 38, 39].contains(p(2)) || (300...305).contains(p(3)) && d.count >= 3 { return "Diners Club" }
        if ["60", "81", "82"].contains(d.prefix(2)), !d.hasPrefix("6011") || d.hasPrefix("65") { return "RuPay" }
        if d.hasPrefix("6011") || d.hasPrefix("65") || (644...649).contains(p(3)) && d.count >= 3 { return "Discover" }
        if d.hasPrefix("62") { return "UnionPay" }
        if [50, 56, 57, 58, 63, 67].contains(p(2)) { return "Maestro" }
        return nil
    }
    static func grouped(_ s: String) -> String {
        let d = Array(digits(s)); let cuts = network(s) == "American Express" ? [4, 10] : [4, 8, 12, 16]
        return d.enumerated().map { (cuts.contains($0.offset) ? " " : "") + String($0.element) }.joined()
    }
    /// Shows no more than the last four, and nothing when so short that four would be most of it.
    static func masked(_ s: String) -> String { let t = s.filter { $0.isLetter || $0.isNumber }; return t.count >= 8 ? "•••• \(t.suffix(4))" : t.isEmpty ? "" : "••••" }
    static func isIBAN(_ s: String) -> Bool {
        let t = s.uppercased().filter { !$0.isWhitespace }; guard (15...34).contains(t.count), t.range(of: "^[A-Z]{2}[0-9]{2}[A-Z0-9]+$", options: .regularExpression) != nil else { return false }
        return (t.dropFirst(4) + t.prefix(4)).reduce(0) { r, c in let v = Int(String(c), radix: 36)!; return (r * (v > 9 ? 100 : 10) + v) % 97 } == 1
    }
    /// "4/28", "04/2028", "0428" and "2028-04" all mean the end of April 2028.
    static func expiry(_ s: String) -> Date? {
        let p = s.split(whereSeparator: { "/- .".contains($0) }).map(String.init), d = digits(s)
        let (m, y): (Int, Int) = p.count == 2 && p[0].count == 4 ? (Int(p[1]) ?? 0, Int(p[0]) ?? -1) : p.count == 2 ? (Int(p[0]) ?? 0, Int(p[1]) ?? -1) : d.count == 4 && p.count == 1 ? (Int(d.prefix(2)) ?? 0, Int(d.suffix(2)) ?? -1) : (0, -1)
        guard (1...12).contains(m), (0...99).contains(y) || (2000...2099).contains(y) else { return nil }
        return Calendar(identifier: .gregorian).date(from: DateComponents(year: (y < 100 ? 2000 + y : y), month: m + 1, day: 1)).map { $0.addingTimeInterval(-1) }
    }
    /// The reminder date a card keeps after an edit. It follows the printed date only when that was changed: a date picked by hand,
    /// or a reminder that was turned off, stays as it is.
    static func end(typed: String, was: String, date: Date?, had: Date?) -> Date? {
        guard typed != was, date == had else { return date }
        guard let old = expiry(was) else { return expiry(typed) ?? date }
        return had == nil ? nil : expiry(typed) ?? (had == old ? nil : date)
    }
    /// The lengths each network really uses, so part of a longer run of digits isn't taken for a card by chance.
    private static func fits(_ d: String) -> Bool {
        switch network(d) { case "Visa": [13, 16, 19].contains(d.count); case "American Express": d.count == 15; case "Mastercard", "RuPay": d.count == 16; case "Diners Club": d.count == 14 || d.count == 16; case .some: d.count >= 16; case nil: false }
    }
    /// A card number in one line of digits, which may have the date or the security code beside it.
    static func card(in run: String) -> String? {
        let whole = digits(run); if isCard(whole) { return whole }
        let groups = run.split { $0 == " " || $0 == "-" }.map(String.init); var best: String?
        for a in groups.indices { var d = ""; for g in groups[a...] { d += g; if d.count > 19 { break }; if d.count > (best?.count ?? 0), fits(d), isCard(d) { best = d } } }
        return best
    }
    /// Picks a number and a date out of what the camera read.
    static func read(_ text: String) -> (number: String?, expiry: String?) {
        let n = text.matches(of: /(?:[0-9][ \-]?){12,40}/).lazy.compactMap { card(in: String($0.output)) }.first
        let e = text.matches(of: /(0[1-9]|1[0-2])\s?\/\s?([0-9]{2,4})/).map { "\($0.output.1)/\($0.output.2.suffix(2))" }.last
        return (n, e)
    }
}

extension PrivateRecord {
    /// A card brought in from elsewhere gets its end date, so it appears in Expiring like one typed here.
    mutating func dateCard() { if kind == .card, expires == nil { expires = PaymentTools.expiry(value("Expires")) } }
}
