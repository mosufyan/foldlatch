import CoreGraphics
import Foundation
import simd

/// Every change made to a photo, as plain numbers. The picture itself is never touched until a new copy is saved.
struct PhotoEdit: Equatable, Sendable {
    var adjust: [Adjust: Double] = [:]
    var look = Look.none
    var strength = 1.0
    var curves = Curves()
    var mix: [Hue: Shift] = [:]
    var shape = Geometry()
    var spots: [Spot] = []
    var areas: [Area] = []
    var marks: [Mark] = []
    /// Everything but the people is blurred past recognising, so buildings and views can't tell where it was taken.
    var veil = false
    subscript(_ a: Adjust) -> Double { get { adjust[a] ?? 0 } set { adjust[a] = newValue == 0 ? nil : newValue } }
}

enum Adjust: String, CaseIterable, Sendable, Identifiable {
    case exposure, brilliance, highlights, shadows, contrast, brightness, blackPoint, saturation, vibrance, warmth, tint, sharpness, definition, noise, vignette, grain
    var id: Self { self }
    var title: String { switch self { case .blackPoint: "Black point"; case .noise: "Noise reduction"; default: rawValue.capitalized } }
    var icon: String {
        switch self {
        case .exposure: "plusminus.circle"; case .brilliance: "sparkles"; case .highlights: "sun.max"; case .shadows: "moon"; case .contrast: "circle.lefthalf.filled"; case .brightness: "light.max"
        case .blackPoint: "circle.bottomhalf.filled"; case .saturation: "drop.fill"; case .vibrance: "drop.halffull"; case .warmth: "thermometer.medium"; case .tint: "paintpalette"; case .sharpness: "triangle"
        case .definition: "triangle.lefthalf.filled"; case .noise: "aqi.medium"; case .vignette: "circle.dashed"; case .grain: "circle.grid.3x3.fill"
        }
    }
    /// Some only go one way: there is no such thing as less than no grain.
    var range: ClosedRange<Double> { switch self { case .sharpness, .definition, .noise, .grain: 0...1; default: -1...1 } }
}

/// Foldlatch's own looks, each a few numbers rather than a borrowed colour table.
enum Look: String, CaseIterable, Sendable, Identifiable {
    case none, linen, honey, lagoon, dusk, meadow, faded, crisp, slate, silver, sepia
    var id: Self { self }
    var title: String { self == .none ? "Original" : rawValue.capitalized }
    struct Recipe { var contrast = 0.0, colour = 1.0, lift = 0.0, low = SIMD3<Double>.zero, high = SIMD3<Double>.zero }
    var recipe: Recipe {
        switch self {
        case .none: .init()
        case .linen: .init(contrast: -0.12, colour: 0.86, lift: 0.04, low: [0.01, 0, -0.01], high: [0.03, 0.015, -0.03])
        case .honey: .init(contrast: 0.12, colour: 1.08, low: [0.03, 0.01, -0.03], high: [0.05, 0.03, -0.05])
        case .lagoon: .init(contrast: 0.1, colour: 1.05, low: [-0.04, 0.01, 0.05], high: [-0.02, 0.01, 0.03])
        case .dusk: .init(contrast: 0.15, colour: 0.95, low: [0.02, -0.03, 0.07], high: [0.06, 0.01, -0.03])
        case .meadow: .init(contrast: 0.08, colour: 1.12, low: [-0.02, 0.02, 0], high: [0.02, 0.025, -0.03])
        case .faded: .init(contrast: -0.2, colour: 0.72, lift: 0.1, low: [0, 0.01, 0.03], high: [0.02, 0, -0.02])
        case .crisp: .init(contrast: 0.32, colour: 1.12)
        case .slate: .init(contrast: 0.1, colour: 0, low: [-0.01, 0, 0.02])
        case .silver: .init(contrast: 0.38, colour: 0)
        case .sepia: .init(contrast: 0.05, colour: 0, lift: 0.03, low: [0.05, 0.02, -0.03], high: [0.05, 0.02, -0.07])
        }
    }
}

enum Hue: Int, CaseIterable, Sendable, Identifiable {
    case red, orange, yellow, green, aqua, blue, purple, pink
    var id: Self { self }
    var title: String { "\(self)".capitalized }
    /// The middle of each band, in degrees.
    var middle: Double { [0, 30, 58, 120, 180, 225, 272, 318][rawValue] }
}
struct Shift: Equatable, Sendable { var hue = 0.0, colour = 0.0, light = 0.0 }

struct Curves: Equatable, Sendable {
    enum Line: Int, CaseIterable, Sendable, Identifiable { case all, red, green, blue; var id: Self { self }; var title: String { self == .all ? "Light" : "\(self)".capitalized } }
    static let straight = [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 1)]
    var lines = Array(repeating: Curves.straight, count: 4)
    subscript(_ l: Line) -> [CGPoint] { get { lines[l.rawValue] } set { lines[l.rawValue] = newValue } }
    /// A smooth line through the points that never overshoots them (Fritsch–Carlson), so a gentle lift can't cause bands.
    static func table(_ raw: [CGPoint], _ n: Int = 256) -> [Double] {
        let p = raw.sorted { $0.x < $1.x }; guard p.count > 1 else { return (0..<n).map { Double($0) / Double(n - 1) } }
        let d = (1..<p.count).map { Double((p[$0].y - p[$0 - 1].y) / max(p[$0].x - p[$0 - 1].x, 1e-6)) }
        var m = [d[0]] + (1..<d.count).map { d[$0 - 1] * d[$0] <= 0 ? 0 : (d[$0 - 1] + d[$0]) / 2 } + [d[d.count - 1]]
        for i in d.indices { if d[i] == 0 { m[i] = 0; m[i + 1] = 0 } else { let a = m[i] / d[i], b = m[i + 1] / d[i], s = a * a + b * b; if s > 9 { let t = 3 / s.squareRoot(); m[i] = t * a * d[i]; m[i + 1] = t * b * d[i] } } }
        var k = 0
        return (0..<n).map { i in
            let x = Double(i) / Double(n - 1); if x <= p[0].x { return p[0].y }; if x >= p[p.count - 1].x { return p[p.count - 1].y }
            while x > p[k + 1].x { k += 1 }
            let h = Double(p[k + 1].x - p[k].x), t = (x - p[k].x) / h, t2 = t * t, t3 = t2 * t
            return min(1, max(0, (2 * t3 - 3 * t2 + 1) * p[k].y + (t3 - 2 * t2 + t) * h * m[k] + (3 * t2 - 2 * t3) * p[k + 1].y + (t3 - t2) * h * m[k + 1]))
        }
    }
}

/// Points and sizes below are parts of the original picture (0 to 1, from the top left), so they stay put when it's cropped or turned.
struct Spot: Equatable, Sendable {
    var centre: CGPoint
    var radius: Double
    var from: CGVector
}
struct Area: Equatable, Sendable, Identifiable {
    var id = UUID()
    var centre = CGPoint(x: 0.5, y: 0.5)
    var radius = 0.25
    var outside = false
    /// Follows the main subject's outline, found on the phone, instead of a circle. With `outside`, it's the background.
    var subject = false
    var light = 0.0
    /// Softens this part, such as the background behind a person.
    var blur = 0.0
    var contrast = 0.0
    var colour = 0.0
    var warmth = 0.0
}
struct Mark: Equatable, Sendable, Identifiable {
    enum Kind: Equatable, Sendable { case pen, highlighter, arrow, text(String), cover }
    var id = UUID()
    var kind: Kind
    var points: [CGPoint]
    var width = 0.008
    var colour: UInt32 = 0xFF5A4A
    /// How the photo was turned when words were added. They're drawn against it, so they read the right way up where they were written. Nil for a photo as it was taken.
    var upright: Geometry? = nil
    /// The box between the first two points.
    var box: CGRect { points.count < 2 ? .zero : CGRect(x: min(points[0].x, points[1].x), y: min(points[0].y, points[1].y), width: abs(points[0].x - points[1].x), height: abs(points[0].y - points[1].y)) }
}

struct Geometry: Equatable, Sendable {
    var turns = 0
    var flip = false
    var straighten = 0.0
    var vertical = 0.0
    var horizontal = 0.0
    var crop = CGRect(x: 0, y: 0, width: 1, height: 1)
    var isPlain: Bool { turns == 0 && !flip && straighten == 0 && vertical == 0 && horizontal == 0 }

    mutating func turn() { turns = (turns + (flip ? 3 : 1)) % 4; crop = CGRect(x: 1 - crop.maxY, y: crop.minX, width: crop.height, height: crop.width); (horizontal, vertical) = (-vertical, horizontal) }
    mutating func mirror() { flip.toggle(); straighten = -straighten; horizontal = -horizontal; crop.origin.x = 1 - crop.maxX }

    /// Undoes the turn, mirror and tilt for something drawn around a point, with y pointing down.
    var undone: CGAffineTransform {
        let q: [CGAffineTransform] = [.identity, .init(a: 0, b: 1, c: -1, d: 0, tx: 0, ty: 0), .init(a: -1, b: 0, c: 0, d: -1, tx: 0, ty: 0), .init(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: 0)]
        return q[turns % 4].concatenating(.init(scaleX: flip ? -1 : 1, y: 1)).concatenating(.init(rotationAngle: straighten * .pi / 180)).inverted()
    }
    func canvas(_ s: CGSize) -> CGSize { turns % 2 == 0 ? s : CGSize(width: s.height, height: s.width) }
    /// From a pixel of the original to a pixel of the turned, tilted canvas. Grows the picture just enough that no empty corner shows.
    func matrix(_ s: CGSize) -> simd_double3x3 {
        typealias M = simd_double3x3
        let c = canvas(s), m = max(c.width, c.height) / 2
        func turn(_ a: Double) -> M { M(rows: [[cos(a), -sin(a), 0], [sin(a), cos(a), 0], [0, 0, 1]]) }
        let unit = M(rows: [[1 / m, 0, -s.width / 2 / m], [0, 1 / m, -s.height / 2 / m], [0, 0, 1]]), quarter: [(Double, Double)] = [(1, 0), (0, 1), (-1, 0), (0, -1)], (co, si) = quarter[turns % 4]
        let q = M(rows: [[co, -si, 0], [si, co, 0], [0, 0, 1]]), f = M(rows: [[flip ? -1 : 1, 0, 0], [0, 1, 0], [0, 0, 1]]), tilt = M(rows: [[1, 0, 0], [0, 1, 0], [horizontal * 0.35, vertical * 0.35, 1]])
        let core = tilt * turn(straighten * .pi / 180) * f * q * unit
        func out(_ z: Double) -> M { M(rows: [[m * z, 0, c.width / 2], [0, m * z, c.height / 2], [0, 0, 1]]) * core }
        if isPlain { return out(1) }
        func fills(_ z: Double) -> Bool {
            let back = out(z).inverse
            return [(0, 0), (c.width, 0), (0, c.height), (c.width, c.height)].allSatisfy { x, y in let p = back * SIMD3(x, y, 1); guard p.z > 0 else { return false }; let u = p.x / p.z, v = p.y / p.z; return u >= -0.01 && v >= -0.01 && u <= s.width + 0.01 && v <= s.height + 0.01 }
        }
        var lo = 0.5, hi = 32.0; if fills(1), straighten == 0, vertical == 0, horizontal == 0 { return out(1) }
        for _ in 0..<40 { let z = (lo + hi) / 2; if fills(z) { hi = z } else { lo = z } }
        return out(hi)
    }
    /// From a place on the finished picture back to the same place on the original.
    func original(_ p: CGPoint, _ s: CGSize, cropped: Bool = true) -> CGPoint {
        let c = canvas(s), u = cropped ? CGPoint(x: crop.minX + p.x * crop.width, y: crop.minY + p.y * crop.height) : p, q = matrix(s).inverse * SIMD3(u.x * c.width, u.y * c.height, 1)
        return CGPoint(x: q.x / q.z / s.width, y: q.y / q.z / s.height)
    }
    func finished(_ p: CGPoint, _ s: CGSize, cropped: Bool = true) -> CGPoint {
        let c = canvas(s), q = matrix(s) * SIMD3(p.x * s.width, p.y * s.height, 1), u = CGPoint(x: q.x / q.z / c.width, y: q.y / q.z / c.height)
        return cropped ? CGPoint(x: (u.x - crop.minX) / crop.width, y: (u.y - crop.minY) / crop.height) : u
    }
    /// The largest centred crop of a given shape.
    mutating func fit(_ ratio: Double, _ s: CGSize) { let c = canvas(s), r = ratio / (c.width / c.height); crop = r >= 1 ? CGRect(x: 0, y: (1 - 1 / r) / 2, width: 1, height: 1 / r) : CGRect(x: (1 - r) / 2, y: 0, width: r, height: 1) }
}
