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
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: still || !moves)) { t in
            let s = still || !moves ? 0 : t.date.timeIntervalSinceReferenceDate, wave = sin(s * 2.2 + Double(item.id.count))
            Group { if item.words == nil { cutout } else { label } }
                .rotationEffect(.degrees(item.tilt + wave * 2.5)).scaleEffect(1 + 0.025 * wave)
        }
        .frame(width: size, height: size).accessibilityElement().accessibilityLabel("Sticker, \(item.words ?? item.emoji)")
    }
    private var cutout: some View {
        let e = Text(item.emoji).font(.system(size: size * 0.62))
        return ZStack { ForEach(0..<12, id: \.self) { k in let a = Double(k) / 12 * 2 * .pi; e.foregroundStyle(.white).colorMultiply(.white).brightness(1).offset(x: cos(a) * size * 0.035, y: sin(a) * size * 0.035) }; e }
            .compositingGroup().shadow(color: .black.opacity(0.22), radius: size * 0.03, y: size * 0.025)
    }
    private var label: some View {
        let t = Color.tint(item.tint)
        return VStack(spacing: size * 0.02) {
            Text(item.emoji).font(.system(size: size * 0.3))
            Text(item.words ?? "").font(.system(size: size * 0.17, weight: .heavy, design: .serif)).foregroundStyle(.white).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.5)
                .shadow(color: t.back.opacity(0.6), radius: 0, x: 0, y: size * 0.012)
        }
        .padding(.horizontal, size * 0.08).padding(.vertical, size * 0.07).frame(width: size * 0.92)
        .background(FoldedSheet(fold: size * 0.16, radius: size * 0.12).fill(LinearGradient(colors: [t.front, t.back], startPoint: .topLeading, endPoint: .bottomTrailing)))
        .overlay(FoldedSheet(fold: size * 0.16, radius: size * 0.12).stroke(.white, lineWidth: size * 0.035))
        .shadow(color: .black.opacity(0.22), radius: size * 0.03, y: size * 0.025)
    }
}
