import Foundation

/// A language the browser's player can speak or subtitle. Both work on this phone.
enum TalkLanguage: String, CaseIterable, Identifiable, Sendable {
    case hindi = "hi", english = "en", chinese = "zh", japanese = "ja"
    var id: String { rawValue }
    /// Languages the player speaks and subtitles. All of them can be listened to.
    static let outputs: [TalkLanguage] = [.hindi, .english]
    var name: String { switch self { case .hindi: "हिन्दी · Hindi"; case .english: "English"; case .chinese: "中文 · Chinese"; case .japanese: "日本語 · Japanese" } }
    var short: String { switch self { case .hindi: "हिन्दी"; case .english: "English"; case .chinese: "中文"; case .japanese: "日本語" } }
    var plain: String { switch self { case .hindi: "Hindi"; case .english: "English"; case .chinese: "Chinese"; case .japanese: "Japanese" } }
    var locale: Locale { Locale(identifier: voice) }
    var voice: String { switch self { case .hindi: "hi-IN"; case .english: "en-US"; case .chinese: "zh-CN"; case .japanese: "ja-JP" } }
    var language: Locale.Language { Locale.Language(identifier: self == .chinese ? "zh-Hans" : rawValue) }
    var other: TalkLanguage { self == .english ? .hindi : .english }
    /// "en-GB" or "hi" as a page writes it.
    static func from(_ tag: String?) -> TalkLanguage? { tag?.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first.flatMap { TalkLanguage(rawValue: String($0)) } }
}

/// What is chosen in Audio & Subtitles. Off until the person picks a language.
struct TalkChoice: Equatable, Sendable {
    var audio: TalkLanguage?
    var subtitles: TalkLanguage?
    /// Nil finds the spoken language by itself.
    var spoken: TalkLanguage?
    var on: Bool { audio != nil || subtitles != nil }
    var targets: Set<TalkLanguage> { Set([audio, subtitles].compactMap { $0 }) }
    /// The original sound stays when the chosen audio is the language already spoken.
    func dubs(_ spoken: TalkLanguage?) -> Bool { guard let audio, let spoken else { return false }; return audio != spoken }
}

/// One stretch of speech in the video's own time, as spoken and in each chosen language.
struct TalkLine: Equatable, Sendable, Identifiable {
    var id = UUID()
    var start: Double, end: Double
    var spoken: TalkLanguage
    var text: String
    var into: [TalkLanguage: String] = [:]
    func text(in l: TalkLanguage) -> String? { l == spoken ? text : into[l] }
}

/// Keeps lines in step with the video.
struct TalkTrack: Sendable {
    private(set) var lines: [TalkLine] = []
    private var said: Set<UUID> = []
    /// Lines from ahead of the playhead follow the video. Live ones arrive after they were said and are shown on arrival.
    var live = false

    mutating func clear() { lines = []; said = [] }
    mutating func add(_ l: TalkLine, now: Double) {
        var l = l
        if live { let span = min(max(l.end - l.start, 1.5), 6); l.start = max(now, lines.last.map { min($0.end, now + 2) } ?? now); l.end = l.start + span }
        for gone in lines where gone.end < now - 30 { said.remove(gone.id) }
        lines.removeAll { $0.end < now - 30 }
        lines.append(l); lines.sort { $0.start < $1.start }
    }
    mutating func forget(before t: Double) { lines.removeAll { $0.end < t } }
    mutating func update(_ id: UUID, _ l: TalkLanguage, _ text: String) { if let k = lines.firstIndex(where: { $0.id == id }) { lines[k].into[l] = text } }
    func subtitle(at now: Double, in l: TalkLanguage) -> String? {
        lines.last { $0.start <= now && now < $0.end + (live ? 0.8 : 0.4) && $0.text(in: l) != nil }?.text(in: l)
    }
    /// The next line to say out loud. A line more than two seconds late is let go, so the voice never drifts behind.
    mutating func due(at now: Double, in l: TalkLanguage) -> TalkLine? {
        for k in lines.indices.reversed() where !said.contains(lines[k].id) && lines[k].start <= now + 0.1 && lines[k].text(in: l) != nil {
            let line = lines[k]
            for x in lines where x.start <= line.start { said.insert(x.id) }
            return now - line.start <= 2 ? line : nil
        }
        return nil
    }

    /// Words gathered into phrases long enough to translate well: up to fourteen words or five seconds.
    static func phrases(_ words: [(text: String, at: Double, length: Double)]) -> [(start: Double, end: Double, text: String)] {
        var out: [(start: Double, end: Double, text: String)] = [], now: [String] = [], from = 0.0, last = 0.0
        func close() {
            let t = now.joined().trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { out.append((from, max(last, from + 1), t)) }; now = []
        }
        for w in words where !w.text.isEmpty {
            if now.isEmpty && w.text.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            if !now.isEmpty, now.count >= 14 || w.at + w.length - from > 5 || w.at - last > 0.9 { close() }
            if now.isEmpty { from = w.at }
            now.append(w.text); last = w.at + w.length
            if let e = w.text.trimmingCharacters(in: .whitespaces).last, ".?!।。？！…".contains(e) { close() }
        }
        close(); return out
    }
    /// A page's caption as plain words on one line.
    static func plainCaption(_ s: String) -> String {
        s.replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
            .components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }
    /// How fast to speak so a phrase fits its stretch of the video.
    static func pace(_ text: String, within seconds: Double, base: Float) -> Float {
        let need = max(Double(text.count) / 14, 0.5), fit = need / max(seconds, 0.8)
        return min(base * 1.45, max(base, base * Float(1 + (fit - 1) * 0.35)))
    }
    /// Where to cut a stretch of sound: the quietest moment in its last part, so words aren't split.
    static func cut(_ s: [Float], rate: Double, after: Double) -> Int {
        let w = max(1, Int(rate / 10)), from = min(s.count, Int(after * rate))
        guard s.count - from > w * 2 else { return s.count }
        var best = s.count, low = Float.greatestFiniteMagnitude, i = from
        while i + w <= s.count {
            var e: Float = 0; for k in i..<i + w { e += abs(s[k]) }
            if e <= low { low = e; best = i + w / 2 }; i += w
        }
        return best
    }
    /// Which of two hearings of the same sound is likelier right: how sure each was, over how much it heard.
    /// Nobody asks for a voice in the language they are already hearing, so `asked` has to be clearly the better match. A tie goes to `fallback`.
    static func likelier(_ heard: [TalkLanguage: (words: Int, sure: Double)], fallback: TalkLanguage, asked: TalkLanguage? = nil) -> TalkLanguage {
        func score(_ l: TalkLanguage) -> Double { heard[l].map { $0.sure * min(1, Double($0.words) / 6) * (l == asked ? 0.7 : 1) } ?? 0 }
        let order = [fallback] + TalkLanguage.allCases.filter { $0 != fallback }
        var best = fallback; for l in order where score(l) > score(best) + 0.001 { best = l }
        return best
    }
}
