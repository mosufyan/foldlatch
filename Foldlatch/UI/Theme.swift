import SwiftUI

extension Color {
    /// `strong` is for light and dark when the phone's Increase Contrast setting is on.
    init(light: UInt32, dark: UInt32, strong: (light: UInt32, dark: UInt32)? = nil) {
        self.init(uiColor: UIColor { t in
            let high = t.accessibilityContrast == .high, v = t.userInterfaceStyle == .dark ? (high ? strong?.dark : nil) ?? dark : (high ? strong?.light : nil) ?? light
            return UIColor(red: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
        })
    }
    static let paper = Color(light: 0xF7F2EA, dark: 0x11122A)
    static let sheet = Color(light: 0xFFFFFF, dark: 0x1E2044)
    static let ink = Color(light: 0x1B1D3A, dark: 0xF5F0E8)
    static let inkSoft = Color(light: 0x5E6080, dark: 0xB3B4D0, strong: (0x3A3C5E, 0xDADBEC))
    static let night = Color(light: 0x191A35, dark: 0x0C0D20)
    static let coral = Color(light: 0xC23A30, dark: 0xFF8A70, strong: (0x7A1B13, 0xFFC2B3))
    static let coralFill = Color(light: 0xC9423A, dark: 0xC9423A, strong: (0x9E2A20, 0x9E2A20))
    static let tints: [(name: String, front: Color, back: Color)] = [
        ("Coral", Color(light: 0xFF9B80, dark: 0xF08468), Color(light: 0xD94F45, dark: 0xB8403A)),
        ("Honey", Color(light: 0xFFD27A, dark: 0xE5B45A), Color(light: 0xDB9A34, dark: 0xAD7726)),
        ("Sage", Color(light: 0xA9D3B4, dark: 0x82B492), Color(light: 0x5D9B78, dark: 0x457C5E)),
        ("Lagoon", Color(light: 0x8FD0DB, dark: 0x67AEBB), Color(light: 0x3C8FA3, dark: 0x2E7182)),
        ("Dusk", Color(light: 0xB3AEEC, dark: 0x928CD6), Color(light: 0x6C63BE, dark: 0x544CA0))]
    static func tint(_ i: Int) -> (name: String, front: Color, back: Color) { tints[((i % tints.count) + tints.count) % tints.count] }
}

extension Font {
    static func display(_ style: Font.TextStyle) -> Font { .system(style, design: .serif, weight: .semibold) }
}

/// Haptics tied to physical moments: a tap on paper, a crease, a door closing.
@MainActor enum Haptic {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.7) }
    static func crease() { UIImpactFeedbackGenerator(style: .rigid).impactOccurred() }
    static func unfold() {
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        Task { try? await Task.sleep(for: .milliseconds(220)); UINotificationFeedbackGenerator().notificationOccurred(.success) }
    }
    static func refuse() { UINotificationFeedbackGenerator().notificationOccurred(.error) }
    static func select() { UISelectionFeedbackGenerator().selectionChanged() }
}

/// A rectangle whose top-right corner is turned down.
struct FoldedSheet: Shape {
    var fold: CGFloat = 24, radius: CGFloat = 18
    var animatableData: CGFloat { get { fold } set { fold = newValue } }
    func path(in r: CGRect) -> Path {
        let f = min(fold, min(r.width, r.height) / 2), c = min(radius, min(r.width, r.height) / 2)
        return Path { p in
            p.move(to: .init(x: r.minX + c, y: r.minY)); p.addLine(to: .init(x: r.maxX - f, y: r.minY)); p.addLine(to: .init(x: r.maxX, y: r.minY + f))
            p.addArc(tangent1End: .init(x: r.maxX, y: r.maxY), tangent2End: .init(x: r.minX, y: r.maxY), radius: c)
            p.addArc(tangent1End: .init(x: r.minX, y: r.maxY), tangent2End: .init(x: r.minX, y: r.minY), radius: c)
            p.addArc(tangent1End: .init(x: r.minX, y: r.minY), tangent2End: .init(x: r.maxX, y: r.minY), radius: c)
            p.closeSubpath()
        }
    }
}
struct FoldFlap: Shape {
    var fold: CGFloat = 24
    func path(in r: CGRect) -> Path { Path { p in
        p.move(to: .init(x: r.maxX - fold, y: r.minY)); p.addLine(to: .init(x: r.maxX, y: r.minY + fold))
        p.addLine(to: .init(x: r.maxX - fold + 5, y: r.minY + fold)); p.addQuadCurve(to: .init(x: r.maxX - fold, y: r.minY + fold - 5), control: .init(x: r.maxX - fold, y: r.minY + fold)); p.closeSubpath()
    } }
}

struct Keyhole: Shape {
    func path(in r: CGRect) -> Path { Path { p in
        let d = r.width; p.addEllipse(in: .init(x: r.minX, y: r.minY, width: d, height: d))
        p.move(to: .init(x: r.midX - d * 0.22, y: r.minY + d * 0.8)); p.addLine(to: .init(x: r.midX + d * 0.22, y: r.minY + d * 0.8))
        p.addLine(to: .init(x: r.midX + d * 0.44, y: r.maxY)); p.addLine(to: .init(x: r.midX - d * 0.44, y: r.maxY)); p.closeSubpath()
    } }
}

/// An album's paper, in its own colour.
struct AlbumPaper: View {
    let tint: Int
    var size: CGFloat = 48
    var locked = false
    var body: some View {
        let t = Color.tint(tint)
        ZStack { FoldedSheet(fold: size * 0.28, radius: size * 0.16).fill(t.front.gradient); FoldFlap(fold: size * 0.28).fill(t.back); if locked { Image(systemName: "lock.fill").font(.system(size: size * 0.32)).foregroundStyle(Color.night.opacity(0.8)) } }
            .frame(width: size, height: size).accessibilityHidden(true)
    }
}

struct PrimaryButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.headline).foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: 54).padding(.horizontal)
            .background(Color.coralFill.opacity(enabled ? 1 : 0.4), in: FoldedSheet(fold: 14, radius: 16))
            .scaleEffect(c.isPressed ? 0.97 : 1).animation(.spring(duration: 0.25), value: c.isPressed)
    }
}

struct SheetCard<Content: View>: View {
    var fold: CGFloat = 22
    @ViewBuilder var content: Content
    var body: some View {
        content.padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .background { ZStack { FoldedSheet(fold: fold).fill(Color.sheet); FoldFlap(fold: fold).fill(Color.ink.opacity(0.1)) }.shadow(color: .black.opacity(0.07), radius: 10, y: 4) }
    }
}

struct EmptyFold: View {
    let title: String, message: String
    var body: some View {
        VStack(spacing: 14) {
            FoldMark(size: 84)
            Text(title).font(.display(.title2)).foregroundStyle(Color.ink)
            Text(message).font(.subheadline).foregroundStyle(Color.inkSoft).multilineTextAlignment(.center)
        }.padding(32).frame(maxWidth: .infinity).accessibilityElement(children: .combine)
    }
}

struct Failure: Identifiable { let id = UUID(); let text: String; init(_ e: Error) { text = e.localizedDescription }; init(_ s: String) { text = s }
    /// An error that reads as a plain sentence.
    struct Problem: LocalizedError { let text: String; init(_ t: String) { text = t }; var errorDescription: String? { text } }
}
extension View {
    func failureAlert(_ f: Binding<Failure?>) -> some View {
        alert("That didn’t work", isPresented: .init(get: { f.wrappedValue != nil }, set: { if !$0 { f.wrappedValue = nil } }), presenting: f.wrappedValue) { _ in Button("OK") {} } message: { Text($0.text) }
    }
    func paperBackground() -> some View { scrollContentBackground(.hidden).background(Color.paper.ignoresSafeArea()) }
}

/// Forms and lists whose rows match the paper theme.
struct PaperForm<C: View>: View { @ViewBuilder var content: C; var body: some View { SwiftUI.Form { Group { content }.listRowBackground(Color.sheet) } } }
struct PaperList<C: View>: View { @ViewBuilder var content: C; var body: some View { SwiftUI.List { Group { content }.listRowBackground(Color.sheet) } } }
