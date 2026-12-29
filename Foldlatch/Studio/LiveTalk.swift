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
        guard let x = lines.last(where: { $0.start <= now && now < $0.end + (live ? 0.8 : 0.4) && $0.text(in: l) != nil }), let t = x.text(in: l) else { return nil }
        // A long sentence is shown a piece at a time, each for its share of the sentence.
        let parts = Self.pieces(t), whole = Double(parts.reduce(0) { $0 + $1.count }), gone = min(1, max(0, (now - x.start) / max(0.5, x.end - x.start)))
        var sum = 0.0; for p in parts { sum += Double(p.count); if gone < sum / max(1, whole) { return p } }
        return parts.last
    }
    /// Text in pieces of about two lines, broken between words and, where possible, after a comma.
    static func pieces(_ t: String, most: Int = 70) -> [String] {
        guard t.count > most else { return [t] }
        let n = Int((Double(t.count) / Double(most)).rounded(.up)), even = t.count / n, words = t.split(separator: " ")
        guard words.count > 1 else { return stride(from: 0, to: t.count, by: most).map { String(t.dropFirst($0).prefix(most)) } }
        var out: [String] = [], now = ""
        for w in words {
            let next = now.isEmpty ? String(w) : now + " " + w
            if !now.isEmpty, next.count > most || (now.count >= even - 4 && out.count < n - 1) || (now.count > even * 2 / 3 && ",;:،、".contains(now.last ?? " ")) { out.append(now); now = String(w) } else { now = next }
        }
        if !now.isEmpty { if now.count < 12, let l = out.last, l.count + now.count < most + 12 { out[out.count - 1] = l + " " + now } else { out.append(now) } }
        return out
    }
    /// The next line to say out loud. One whose moment has passed is let go, so the voice never drifts far behind.
    mutating func due(at now: Double, in l: TalkLanguage) -> TalkLine? {
        for k in lines.indices.reversed() where !said.contains(lines[k].id) && lines[k].start <= now + 0.1 && lines[k].text(in: l) != nil {
            let line = lines[k]
            for x in lines where x.start <= line.start { said.insert(x.id) }
            return now - line.start <= 3 || line.end - now >= 1.5 ? line : nil
        }
        return nil
    }
    /// How long the voice has for a line: until the next one begins, or a little past its own end.
    func room(for l: TalkLine, at now: Double) -> Double {
        let next = lines.first { $0.start > l.start + 0.01 }?.start ?? .infinity
        return max(0.8, min(next, l.end + 1.5) - now)
    }

    typealias Words = [(text: String, at: Double, length: Double)]
    typealias Said = (start: Double, end: Double, text: String)
    /// Whole sentences out of what was heard in one stretch of sound, and how much of that sound they used up. The rest is heard again
    /// together with what follows: half a sentence can't be translated, least of all into Hindi, where the verb comes last.
    /// `last` is the end of the video. `force` takes what there is when a sentence just doesn't end. Nothing used means: listen for longer.
    static func sentences(_ words: Words, upTo end: Double, last: Bool, force: Bool = false) -> (lines: [Said], used: Double) {
        let words = words.filter { !$0.text.isEmpty }
        guard words.contains(where: { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }) else { return ([], last ? end : max(0, end - 0.5)) }
        func stop(_ i: Int) -> Double { words[i].at + words[i].length }
        func ends(_ i: Int) -> Bool {
            let quiet = (i + 1 < words.count ? words[i + 1].at : end) - stop(i)
            // The recogniser puts a full stop wherever the sound breaks off, so one right at the end proves nothing.
            return quiet > 0.9 || (words[i].text.trimmingCharacters(in: .whitespaces).last.map { ".?!।。？！…".contains($0) } == true && (i + 1 < words.count || end - stop(i) >= 0.6))
        }
        var cuts = words.indices.filter(ends)
        if last, cuts.last != words.count - 1 { cuts.append(words.count - 1) }
        if cuts.isEmpty, force {
            let half = words.count / 2, comma = words.indices.last { $0 >= half / 2 && $0 < words.count - 1 && words[$0].text.contains(where: { ",;:，、".contains($0) }) }
            let gap = words.indices.dropLast().filter { $0 >= half }.max { words[$0 + 1].at - stop($0) < words[$1 + 1].at - stop($1) }
            cuts = [comma ?? gap ?? words.count - 1]
        }
        guard let final = cuts.last else { return ([], 0) }
        var out: [Said] = [], from = 0
        for c in cuts { out += split(Array(words[from...c])); from = c + 1 }
        let used = final + 1 < words.count ? max(stop(final), words[final + 1].at - 0.2) : last ? end : max(stop(final), end - 0.6)
        return (out, min(end, max(0.1, used)))
    }
    /// One sentence, or a very long one in two or more parts at a comma or a joining word.
    private static func split(_ w: Words) -> [Said] {
        guard let a = w.first, let z = w.last else { return [] }
        let long = w.count > 34 || z.at + z.length - a.at > 14
        if long, w.count > 11 {
            let mid = Double(w.count) / 2, joins: Set<String> = ["and", "but", "because", "so", "which", "while", "और", "लेकिन", "क्योंकि", "तो"]
            let good = (5..<w.count - 5).filter { w[$0 - 1].text.contains(where: { ",;:，、".contains($0) }) || joins.contains(w[$0].text.trimmingCharacters(in: .whitespaces).lowercased()) }
            if let k = good.min(by: { abs(Double($0) - mid) < abs(Double($1) - mid) }) ?? (w.count > 60 ? Int(mid) : nil) { return split(Array(w[..<k])) + split(Array(w[k...])) }
        }
        let t = w.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? [] : [(a.at, max(z.at + z.length, a.at + 1), t)]
    }
    /// A page's caption as plain words on one line.
    static func plainCaption(_ s: String) -> String {
        s.replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
            .components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }
    /// How fast to speak so a sentence fits its time. Hindi takes about a third longer to say than the same English, and a voice speeds up
    /// far faster than its rate number: measured on Apple's voices, 0.58 is already 1.4 times as fast as 0.5.
    static func pace(_ text: String, in l: TalkLanguage, within seconds: Double, base: Float) -> Float {
        let each: Double = switch l { case .hindi: 9.7; case .english: 18; default: 6 }
        let fit = Double(text.count) / each / max(seconds, 0.8)
        return base + Float(log(min(1.6, max(1, fit))) / 4.4)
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
