import SwiftUI

/// Foldlatch's word and emoji stickers, in packs. Like the folded ones, sending one sends only its name,
/// and the other phone draws it from this list, so nobody can slip their own words or pictures in as a "sticker".
enum StickerPack: String, CaseIterable, Identifiable {
    case folded, sweet, moods, spicy
    var id: Self { self }
    var title: String { switch self { case .folded: "Folded"; case .sweet: "Sweet"; case .moods: "Moods"; case .spicy: "Spicy" } }
    var note: String? { self == .spicy ? "Cheeky, for the people who'd like it. Nothing here is sent unless you tap it." : nil }

    struct Item: Hashable { let id: String, words: String?, emoji: String, tint: Int, tilt: Double }

    var items: [Item] {
        switch self {
        case .folded: []
        case .sweet: [
            w("missyou", "Miss you", "🥺", 0, -4), w("loveyou", "Love you", "❤️", 0, 3), w("thanks", "Thank you!", "🙏", 3, -2), w("proud", "So proud of you", "🌟", 4, 4),
            w("night", "Good night", "🌙", 5, -3), w("morning", "Good morning", "☀️", 4, 2), w("hugs", "Sending hugs", "🤗", 1, -5), w("best", "You're the best", "🏆", 2, 3),
            w("yay", "Yay!", "🎉", 3, -6), w("onmyway", "On my way", "🏃", 2, 2),
            e("e.flowers", "💐", 1, -6), e("e.blush", "🥰", 0, 5), e("e.coffee", "☕️", 4, -3), e("e.sparkle", "✨", 3, 6)]
        case .moods: [
            w("nope", "Nope", "🙅", 0, -5), w("ugh", "Ugh.", "😩", 5, 3), w("seriously", "Seriously?", "🤨", 2, -3), w("whatever", "Whatever", "🙄", 1, 4),
            w("nottoday", "Not today", "⛔️", 0, -2), w("rude", "Rude.", "😤", 0, 5), w("done", "I'm done", "🫠", 5, -4), w("oops", "Oops", "🙈", 3, 3),
            w("lol", "LOL", "😂", 4, -6), w("bye", "Bye.", "👋", 2, 2),
            e("e.eyeroll", "🙄", 1, -5), e("e.fuming", "🤬", 0, 4), e("e.skull", "💀", 5, -3), e("e.clown", "🤡", 3, 5), e("e.finger", "🖕", 0, -4)]
        case .spicy: [
            w("comehere", "Come here", "😏", 0, -4), w("thinking", "Thinking of you…", "💭", 1, 3), w("naughty", "Naughty", "😈", 5, -5), w("behave", "Behave.", "🫢", 2, 4),
            w("tonight", "Tonight?", "🔥", 0, -2), w("kissme", "Kiss me", "💋", 1, 5), w("youup", "You up?", "🌚", 5, -3), w("bad", "Bad influence", "😇", 3, 3),
            w("cantwait", "Can't wait", "🥵", 0, -6), w("mine", "Mine.", "🫦", 1, 2),
            e("e.peach", "🍑", 4, -5), e("e.eggplant", "🍆", 5, 4), e("e.drops", "💦", 2, -3), e("e.fire", "🔥", 0, 6), e("e.devil", "😈", 5, -4), e("e.lips", "💋", 1, 3)]
        }
    }
    private func w(_ id: String, _ words: String, _ emoji: String, _ tint: Int, _ tilt: Double) -> Item { .init(id: "\(rawValue).\(id)", words: words, emoji: emoji, tint: tint, tilt: tilt) }
    private func e(_ id: String, _ emoji: String, _ tint: Int, _ tilt: Double) -> Item { .init(id: "\(rawValue).\(id)", words: nil, emoji: emoji, tint: tint, tilt: tilt) }

    static let all: [String: Item] = Dictionary(uniqueKeysWithValues: allCases.flatMap(\.items).map { ($0.id, $0) })
}

/// A word sticker is a folded paper label; an emoji sticker is the emoji cut out with a white paper edge.
struct PackSticker: View {
    @Environment(\.accessibilityReduceMotion) private var still
    let item: StickerPack.Item
    var size: CGFloat = 120
    var moves = true
    /// How each sticker comes alive, chosen from what it shows.
    enum Motion { case kiss, beat, flame, rock, twinkle, hop, shake, jelly, bob }
    static func motion(_ e: String) -> Motion {
        if "💋😘".contains(e) { return .kiss }
        if "❤️🥰😍💕💐".contains(e) { return .beat }
        if "🔥🥵🌶🤬".contains(e) { return .flame }
        if "🤗🙏👋🥺".contains(e) { return .rock }
        if "✨⭐🌟☀️🏆".contains(e) { return .twinkle }
        if "🎉🏃😆😂☕️🤡💀".contains(e) { return .hop }
        if "🙄😤🖕😒🤨".contains(e) { return .shake }
        if "🍑🍆💦".contains(e) { return .jelly }
        return .bob
    }
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: still || !moves)) { t in
            let s = still || !moves ? 0 : t.date.timeIntervalSinceReferenceDate + Double(item.id.unicodeScalars.reduce(0) { $0 + Int($1.value) } % 7) * 0.37
            let sway = sin(s * 2.2)
            Group { if item.words == nil { cutout(s) } else { label(s) } }
                .rotationEffect(.degrees(item.tilt + sway * 2)).scaleEffect(1 + 0.02 * sway)
        }
        .frame(width: size, height: size).accessibilityElement().accessibilityLabel("Sticker, \(item.words ?? item.emoji)")
    }
    /// The emoji, moving the way its motion says, with whatever flies off it.
    private func alive(_ s: Double, _ points: CGFloat) -> some View {
        let m = Self.motion(item.emoji), cycle = 2.4, p = s.truncatingRemainder(dividingBy: cycle) / cycle
        var scale: CGFloat = 1, x: CGFloat = 0, y: CGFloat = 0, rot = 0.0, sx: CGFloat = 1, sy: CGFloat = 1
        switch m {
        case .kiss: // pucker, then smack forward, then settle
            if p < 0.3 { let q = p / 0.3; scale = 1 - 0.12 * sin(q * .pi); sx = 1 - 0.08 * sin(q * .pi) }
            else if p < 0.5 { let q = (p - 0.3) / 0.2; scale = 1 + 0.5 * sin(q * .pi); rot = -10 * sin(q * .pi); y = -points * 0.08 * sin(q * .pi) }
            else { let q = (p - 0.5) / 0.5; scale = 1 + 0.04 * sin(q * .pi * 3) * (1 - q) }
        case .beat: let a = exp(-pow((p - 0.05) * 14, 2)), b = exp(-pow((p - 0.24) * 14, 2)); scale = 1 + 0.2 * a + 0.14 * b
        case .flame: sx = 1 + 0.05 * sin(s * 13); sy = 1 + 0.08 * sin(s * 9 + 1); rot = 4 * sin(s * 7)
        case .rock: rot = 13 * sin(s * 3.6)
        case .twinkle: rot = 14 * sin(s * 2); scale = 1 + 0.1 * sin(s * 5)
        case .hop: let h = abs(sin(s * 3.4)); y = -points * 0.16 * h; sy = h < 0.15 ? 0.88 : 1; sx = h < 0.15 ? 1.1 : 1
        case .shake: if p < 0.35 { x = points * 0.07 * sin(p / 0.35 * .pi * 6); rot = 6 * sin(p / 0.35 * .pi * 6) }
        case .jelly: sx = 1 + 0.09 * sin(s * 6); sy = 1 - 0.09 * sin(s * 6); rot = 3 * sin(s * 3)
        case .bob: y = points * 0.06 * sin(s * 2); rot = 4 * sin(s * 1.3)
        }
        return Text(item.emoji).font(.system(size: points))
            .scaleEffect(x: sx * scale, y: sy * scale, anchor: m == .hop || m == .flame ? .bottom : .center)
            .rotationEffect(.degrees(rot)).offset(x: x, y: y)
    }
    private func flying(_ s: Double, _ points: CGFloat) -> some View { let m = Self.motion(item.emoji); return flying(m, s.truncatingRemainder(dividingBy: 2.4) / 2.4, s, points) }
    /// Little kisses, hearts, embers or sparkles that leave the sticker.
    @ViewBuilder private func flying(_ m: Motion, _ p: Double, _ s: Double, _ points: CGFloat) -> some View {
        let bits: (String, Double)? = switch m { case .kiss: ("💋", 0.42); case .beat: ("❤️", 0.1); case .flame: ("•", 0); case .twinkle: ("✦", 0); default: nil }
        if let (bit, from) = bits, !still, moves {
            ZStack { ForEach(0..<3, id: \.self) { k in
                let start = from + Double(k) * 0.08, q = m == .flame || m == .twinkle ? (s * 0.6 + Double(k) / 3).truncatingRemainder(dividingBy: 1) : max(0, min(1, (p - start) / 0.5))
                let side = [-1.0, 0.15, 1.0][k]
                Text(bit).font(.system(size: points * (m == .flame ? 0.22 : 0.3))).foregroundStyle(m == .flame ? Color.orange : Color.yellow)
                    .offset(x: points * (m == .twinkle ? side * 0.6 : side * 0.45 * q), y: m == .twinkle ? -points * 0.45 + points * 0.3 * CGFloat(k) : -points * (0.3 + 0.7 * q))
                    .scaleEffect(m == .twinkle ? 0.6 + 0.6 * sin(q * .pi) : 0.6 + 0.5 * q)
                    .opacity(q <= 0 || q >= 1 ? 0 : (m == .twinkle ? sin(q * .pi) : 1 - q))
            } }.allowsHitTesting(false)
        }
    }
    private func cutout(_ s: Double) -> some View {
        ZStack { ForEach(0..<12, id: \.self) { k in let a = Double(k) / 12 * 2 * .pi; alive(s, size * 0.62).foregroundStyle(.white).colorMultiply(.white).brightness(1).offset(x: cos(a) * size * 0.035, y: sin(a) * size * 0.035) }; alive(s, size * 0.62) }
            .compositingGroup().shadow(color: .black.opacity(0.22), radius: size * 0.03, y: size * 0.025)
            .overlay { flying(s, size * 0.62) }
    }
    private func label(_ s: Double) -> some View {
        let t = Color.tint(item.tint)
        return VStack(spacing: size * 0.02) {
            alive(s, size * 0.3).overlay { flying(s, size * 0.3) }
            Text(item.words ?? "").font(.system(size: size * 0.17, weight: .heavy, design: .serif)).foregroundStyle(.white).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.5)
                .shadow(color: t.back.opacity(0.6), radius: 0, x: 0, y: size * 0.012)
        }
        .padding(.horizontal, size * 0.08).padding(.vertical, size * 0.07).frame(width: size * 0.92)
        .background(FoldedSheet(fold: size * 0.16, radius: size * 0.12).fill(LinearGradient(colors: [t.front, t.back], startPoint: .topLeading, endPoint: .bottomTrailing)))
        .overlay(FoldedSheet(fold: size * 0.16, radius: size * 0.12).stroke(.white, lineWidth: size * 0.035))
        .shadow(color: .black.opacity(0.22), radius: size * 0.03, y: size * 0.025)
    }
}
