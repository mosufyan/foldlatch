import SwiftUI

/// The Foldlatch logo: an open folded sheet held by a latch. One fixed drawing, with the same measurements as the app icon in scripts/make_icon.py,
/// used by the app and its widgets. It is never stretched, squeezed, recoloured or folded. Use `AlbumPaper` to show an album's colour.
struct FoldMark: View {
    /// The height. The width always follows.
    var size: CGFloat = 96
    /// One colour, for tinted and clear widgets, where iOS keeps only how see-through each part is.
    var plain = false
    static let ratio: CGFloat = 1200 / 1252
    var body: some View {
        ZStack {
            Side(left: true).fill(plain ? AnyShapeStyle(.white.opacity(0.5)) : Self.fade(0xFF9E80, 0xFF7A62))
            Side(left: false).fill(plain ? AnyShapeStyle(.white.opacity(0.3)) : Self.fade(0xF05C4A, 0xCD3E3A))
            Latch().fill(plain ? AnyShapeStyle(.white) : Self.fade(0xFFF9EE, 0xF0E2CC), style: .init(eoFill: plain)).shadow(color: .black.opacity(plain ? 0 : 0.3), radius: size * 0.02, y: size * 0.018)
            if !plain { Pin().fill(Self.color(0x1C1D3A)) }
        }
        .frame(width: size * Self.ratio, height: size).fixedSize().accessibilityHidden(true)
    }
    private static func color(_ v: UInt32) -> Color { Color(.sRGB, red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255) }
    private static func fade(_ a: UInt32, _ b: UInt32) -> AnyShapeStyle { AnyShapeStyle(LinearGradient(colors: [color(a), color(b)], startPoint: .top, endPoint: .bottom)) }

    /// Icon coordinates, moved so the sheet's own corner is at zero.
    private static func at(_ x: CGFloat, _ y: CGFloat, _ r: CGRect) -> CGPoint { .init(x: r.minX + (x - 424) * r.height / 1252, y: r.minY + (y - 434) * r.height / 1252) }
    private struct Side: Shape {
        let left: Bool
        func path(in r: CGRect) -> Path {
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { at(left ? x : 2048 - x, y, r) }
            return Path { d in
                d.move(to: p(1024, 574)); d.addLine(to: p(1024, 1686)); d.addLine(to: p(458, 1545)); d.addQuadCurve(to: p(424, 1500), control: p(424, 1536))
                d.addLine(to: p(424, 480)); d.addQuadCurve(to: p(458, 435), control: p(424, 444)); d.closeSubpath()
            }
        }
    }
    private static func dot(_ r: CGRect) -> CGRect { let o = at(738, 1003, r), k = r.height / 1252; return .init(x: o.x, y: o.y, width: 114 * k, height: 114 * k) }
    private struct Latch: Shape { func path(in r: CGRect) -> Path { let o = at(690, 955, r), k = r.height / 1252; var p = Path(roundedRect: .init(x: o.x, y: o.y, width: 668 * k, height: 210 * k), cornerRadius: 105 * k, style: .circular); p.addEllipse(in: dot(r)); return p } }
    private struct Pin: Shape { func path(in r: CGRect) -> Path { Path(ellipseIn: dot(r)) } }
}
