import SwiftUI

/// Shuffles nothing and shows no count limits, so an onlooker learns as little as possible.
struct PINPad: View {
    @Binding var pin: String
    var busy = false
    var leading: (symbol: String, label: String, action: () -> Void)?
    let submit: () -> Void
    @Environment(\.verticalSizeClass) private var vertical
    var body: some View {
        let gap: CGFloat = vertical == .compact ? 6 : 14
        VStack(spacing: vertical == .compact ? 8 : 24) {
            HStack(spacing: 12) {
                ForEach(0..<max(6, pin.count), id: \.self) { i in
                    RoundedRectangle(cornerRadius: 3).fill(i < pin.count ? Color(red: 1, green: 0.54, blue: 0.44) : .white.opacity(0.22)).frame(width: 13, height: 13)
                        .rotationEffect(.degrees(i < pin.count ? 45 : 0)).animation(.spring(duration: 0.3, bounce: 0.5), value: pin.count)
                }
            }.frame(height: 22).accessibilityElement().accessibilityLabel("PIN").accessibilityValue("\(pin.count) digits entered")
            Grid(horizontalSpacing: gap * 1.6, verticalSpacing: gap) {
                ForEach(0..<3) { r in GridRow { ForEach(1..<4) { c in key("\(r * 3 + c)") } } }
                GridRow {
                    if let l = leading, pin.isEmpty { action(l.symbol, l.label, l.action) } else { action("delete.left", "Delete") { if !pin.isEmpty { pin.removeLast(); Haptic.tap() } }.opacity(pin.isEmpty ? 0.3 : 1) }
                    key("0")
                    action("arrow.right", "Continue", submit).disabled(pin.count < 4 || busy).opacity(pin.count < 4 ? 0.3 : 1).overlay { if busy { ProgressView().tint(.white) } }
                }
            }
        }.disabled(busy)
    }
    private var side: CGFloat { vertical == .compact ? 50 : 74 }
    private func key(_ s: String) -> some View {
        Button { if pin.count < KeyManager.maximumPINLength { pin += s; Haptic.tap() } } label: {
            Text(s).font(.system(size: vertical == .compact ? 22 : 30, weight: .medium, design: .serif)).frame(width: side, height: side).contentShape(.circle)
        }.buttonStyle(KeyStyle())
    }
    private func action(_ symbol: String, _ label: String, _ a: @escaping () -> Void) -> some View {
        Button(action: a) { Image(systemName: symbol).font(.title2).frame(width: side, height: side).contentShape(.circle) }.buttonStyle(KeyStyle(plain: true)).accessibilityLabel(label)
    }
    private struct KeyStyle: ButtonStyle {
        var plain = false
        func makeBody(configuration c: Configuration) -> some View {
            c.label.foregroundStyle(.white).background(.white.opacity(c.isPressed ? 0.3 : plain ? 0 : 0.1), in: .circle).scaleEffect(c.isPressed ? 0.93 : 1).animation(.spring(duration: 0.2), value: c.isPressed)
        }
    }
}
