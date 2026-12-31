import Foundation
import UserNotifications
import Vision

/// Finds when a passport, ID, licence or card runs out, from text read on the phone. Nothing leaves the phone.
enum ExpiryReader {
    enum Kind: String, Sendable { case passport, idCard, licence, card, other
        var title: String { switch self { case .passport: "Passport"; case .idCard: "ID card"; case .licence: "Driving licence"; case .card: "Card"; case .other: "Document" } }
    }
    struct Found: Equatable, Sendable { let date: Date; let kind: Kind }

    /// The phone's own time zone. A day kept in any other would show as the day before or after in some places.
    static var here: Calendar { Calendar(identifier: .gregorian) }
    static func day(_ y: Int, _ m: Int, _ d: Int, _ calendar: Calendar = here) -> Date? {
        guard (1...12).contains(m), (1...31).contains(d), (1990...2099).contains(y) else { return nil }
        let c = DateComponents(year: y, month: m, day: d, hour: 12)
        guard let date = calendar.date(from: c), calendar.component(.day, from: date) == d else { return nil }
        return date
    }

    static func find(_ text: String, monthFirst: Bool = Locale.current.region?.identifier == "US", calendar: Calendar = here) -> Found? {
        let lines = text.uppercased().components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let kind = guess(lines)
        if let m = machineReadable(lines, calendar) { return m }
        // A date on a line that says it is the end date, or the line after it.
        var best: Date?
        for (n, l) in lines.enumerated() where keys.contains(where: { l.contains($0) }) {
            for d in dates(l, monthFirst: monthFirst, calendar) + (n + 1 < lines.count ? dates(lines[n + 1], monthFirst: monthFirst, calendar) : []) { best = max(best ?? d, d) }
        }
        return best.map { Found(date: $0, kind: kind) }
    }
    private static let keys = ["EXPIR", "EXP ", "EXP.", "EXP:", "VALID UNTIL", "VALID THRU", "VALID TO", "GOOD THRU", "DATE OF EXPIRY", "4B", "GÜLTIG BIS", "GULTIG BIS", "VALABLE JUSQU", "DATE D'EXPIRATION", "FECHA DE CADUCIDAD", "CADUCIDAD", "VENCE", "SCADENZA", "VALIDADE", "GELDIG TOT"]
    private static func guess(_ lines: [String]) -> Kind {
        let all = lines.joined(separator: " ")
        if all.contains("PASSPORT") || all.contains("PASSEPORT") || all.contains("REISEPASS") || all.contains("PASAPORTE") { return .passport }
        if all.contains("DRIVING") || all.contains("DRIVER") || all.contains("FÜHRERSCHEIN") || all.contains("PERMIS DE CONDUIRE") || all.contains("LICEN") { return .licence }
        if all.contains("IDENTITY") || all.contains("IDENTITÉ") || all.contains("PERSONALAUSWEIS") || all.contains("ID CARD") { return .idCard }
        return .other
    }

    // MARK: Machine-readable lines (passports and ID cards)

    static func machineReadable(_ lines: [String], _ calendar: Calendar = here) -> Found? {
        let mrz = lines.map { $0.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "«", with: "<") }.filter { $0.count >= 30 && $0.allSatisfy { $0.isASCII && ($0.isUppercase || $0.isNumber || $0 == "<") } }
        for (n, l) in mrz.enumerated() {
            // Passports and visas: two lines of 44 (or 36); the end date sits at 21 on the second.
            if (l.count == 44 || l.count == 36), n + 1 < mrz.count, l.first == "P" || l.first == "V" || l.first == "I" || l.first == "A" || l.first == "C",
               let d = field(mrz[n + 1], 21, calendar) { return .init(date: d, kind: l.first == "P" ? .passport : .idCard) }
            // ID cards: three lines of 30; the end date sits at 8 on the second.
            if l.count == 30, n + 1 < mrz.count, mrz[n + 1].count == 30, let d = field(mrz[n + 1], 8, calendar) { return .init(date: d, kind: .idCard) }
        }
        return nil
    }
    /// Six digits (YYMMDD) and the check digit after them. Letters often misread for digits are mended first.
    private static func field(_ line: String, _ at: Int, _ calendar: Calendar) -> Date? {
        let c = Array(line); guard c.count >= at + 7 else { return nil }
        let raw = c[at..<(at + 7)].map { ch -> Character in switch ch { case "O", "D", "Q": "0"; case "I", "L": "1"; case "Z": "2"; case "S": "5"; case "B": "8"; default: ch } }
        guard raw.allSatisfy(\.isNumber), check(Array(raw.prefix(6))) == Int(String(raw[6])) else { return nil }
        let v = raw.prefix(6).map { Int(String($0))! }
        return day(2000 + v[0] * 10 + v[1], v[2] * 10 + v[3], v[4] * 10 + v[5], calendar)
    }
    static func check(_ s: [Character]) -> Int {
        let w = [7, 3, 1]
        return s.enumerated().reduce(0) { t, x in
            let v = x.element.isNumber ? Int(String(x.element))! : x.element == "<" ? 0 : Int(x.element.asciiValue ?? 65) - 55
            return t + v * w[x.offset % 3]
        } % 10
    }

    // MARK: Printed dates

    private static let months = ["JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"]
    static func dates(_ s: String, monthFirst: Bool, _ calendar: Calendar = here) -> [Date] {
        var out: [Date] = []
        func each(_ pattern: String, _ make: ([String]) -> Date?) {
            guard let re = try? NSRegularExpression(pattern: pattern) else { return }
            for m in re.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
                let g = (1..<m.numberOfRanges).compactMap { Range(m.range(at: $0), in: s).map { String(s[$0]) } }
                if let d = make(g) { out.append(d) }
            }
        }
        func day(_ y: Int, _ m: Int, _ d: Int) -> Date? { Self.day(y, m, d, calendar) }
        func year(_ y: String) -> Int { y.count == 2 ? 2000 + Int(y)! : Int(y)! }
        each(#"\b(\d{4})[-./](\d{1,2})[-./](\d{1,2})\b"#) { day(Int($0[0])!, Int($0[1])!, Int($0[2])!) }
        each(#"\b(\d{1,2})[-./ ](\d{1,2})[-./ ](\d{4}|\d{2})\b"#) { g in
            let a = Int(g[0])!, b = Int(g[1])!, y = year(g[2])
            return a > 12 ? day(y, b, a) : b > 12 ? day(y, a, b) : monthFirst ? day(y, a, b) : day(y, b, a)
        }
        each(#"\b(\d{1,2})[ -]?(JAN|FEB|MAR|APR|MAY|JUN|JUL|AUG|SEP|OCT|NOV|DEC)[A-Z]*[ /-]*(?:[A-Z]+[ /-]*)?(\d{4}|\d{2})\b"#) { g in
            months.firstIndex(of: g[1]).flatMap { day(year(g[2]), $0 + 1, Int(g[0])!) }
        }
        // Cards: month and year only, valid to the end of that month.
        if out.isEmpty { each(#"\b(\d{2})\s?/\s?(\d{2})\b"#) { g in
            guard let m = Int(g[0]), (1...12).contains(m), let first = day(year(g[1]), m, 1) else { return nil }
            return calendar.date(byAdding: DateComponents(month: 1, day: -1), to: first)
        } }
        return out
    }

    /// Reads the text of a picture on the phone.
    static func read(_ image: CGImage) -> String {
        let r = VNRecognizeTextRequest(); r.recognitionLevel = .accurate; r.usesLanguageCorrection = false
        try? VNImageRequestHandler(cgImage: image).perform([r])
        return (r.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
}

/// Local reminders before a saved date. They're worded so the lock screen gives nothing away, even under a disguise.
enum ExpiryReminders {
    static let prefix = "foldlatch.date."
    static let leads = [90, 30, 7, 0]
    static let cap = 60
    struct Plan: Equatable { let id: String, at: Date, days: Int }

    /// What should be scheduled: the next times for each date still to come, soonest first.
    static func plan(_ records: [PrivateRecord], now: Date = .now, calendar: Calendar = .current) -> [Plan] {
        var out: [Plan] = []
        for r in records where r.isActive { guard let e = r.expires else { continue }
            let end = calendar.startOfDay(for: e)
            for d in leads {
                guard let day = calendar.date(byAdding: .day, value: -d, to: end), let at = calendar.date(bySettingHour: 9, minute: 30, second: 0, of: day), at > now else { continue }
                out.append(.init(id: prefix + r.id.uuidString + "." + String(d), at: at, days: d))
            }
        }
        return Array(out.sorted { $0.at < $1.at }.prefix(cap))
    }
    static func body(_ days: Int) -> String {
        days == 0 ? "A date you saved is today. Open the app to see it." : String.inflect("A date you saved is in ^[\(days) day](inflect: true). Open the app to see it.")
    }

    /// Replaces every reminder this app set with the current plan. Off, it only clears them.
    static func schedule(_ records: [PrivateRecord], on: Bool) async {
        let c = UNUserNotificationCenter.current()
        let old = await c.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
        c.removePendingNotificationRequests(withIdentifiers: old)
        guard on, await c.notificationSettings().authorizationStatus == .authorized else { return }
        for p in plan(records) {
            let n = UNMutableNotificationContent(); n.body = body(p.days); n.sound = .default; n.interruptionLevel = .passive
            let when = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: p.at)
            try? await c.add(UNNotificationRequest(identifier: p.id, content: n, trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false)))
        }
    }
    static func ask() async -> Bool { (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false }
}
