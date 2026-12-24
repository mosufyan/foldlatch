import CoreGraphics
import SwiftUI
import UIKit
import CoreImage.CIFilterBuiltins

/// A sheet cut again and again, straight across or straight down, until every photo has a piece.
indirect enum Cut: Equatable, Sendable {
    case photo(Int)
    case side(Double, Cut, Cut)
    case stack(Double, Cut, Cut)

    /// Width over height if every photo kept its own shape.
    func ratio(_ r: [Double]) -> Double {
        switch self { case .photo(let i): r[i]; case .side(_, let a, let b): a.ratio(r) + b.ratio(r); case .stack(_, let a, let b): 1 / (1 / a.ratio(r) + 1 / b.ratio(r)) }
    }
    /// The same cuts, placed where the photos lose the least.
    func natural(_ r: [Double]) -> Cut {
        switch self {
        case .photo: self
        case .side(_, let a, let b): .side(hold(a.ratio(r) / (a.ratio(r) + b.ratio(r))), a.natural(r), b.natural(r))
        case .stack(_, let a, let b): .stack(hold(b.ratio(r) / (a.ratio(r) + b.ratio(r))), a.natural(r), b.natural(r))
        }
    }
    private func hold(_ v: Double) -> Double { min(0.88, max(0.12, v)) }
    func cells(_ r: CGRect, _ gap: CGFloat, _ out: inout [Int: CGRect]) {
        switch self {
        case .photo(let i): out[i] = r
        case .side(let f, let a, let b): let w = max(0, r.width - gap) * f; a.cells(CGRect(x: r.minX, y: r.minY, width: w, height: r.height), gap, &out); b.cells(CGRect(x: r.minX + w + gap, y: r.minY, width: max(0, r.width - w - gap), height: r.height), gap, &out)
        case .stack(let f, let a, let b): let h = max(0, r.height - gap) * f; a.cells(CGRect(x: r.minX, y: r.minY, width: r.width, height: h), gap, &out); b.cells(CGRect(x: r.minX, y: r.minY + h + gap, width: r.width, height: max(0, r.height - h - gap)), gap, &out)
        }
    }
    struct Seam: Identifiable { let id: [Bool], line: CGRect, room: CGRect, side: Bool }
    func seams(_ r: CGRect, _ gap: CGFloat, _ path: [Bool] = []) -> [Seam] {
        switch self {
        case .photo: return []
        case .side(let f, let a, let b): let w = max(0, r.width - gap) * f; return [Seam(id: path, line: CGRect(x: r.minX + w, y: r.minY, width: gap, height: r.height), room: r, side: true)] + a.seams(CGRect(x: r.minX, y: r.minY, width: w, height: r.height), gap, path + [false]) + b.seams(CGRect(x: r.minX + w + gap, y: r.minY, width: max(0, r.width - w - gap), height: r.height), gap, path + [true])
        case .stack(let f, let a, let b): let h = max(0, r.height - gap) * f; return [Seam(id: path, line: CGRect(x: r.minX, y: r.minY + h, width: r.width, height: gap), room: r, side: false)] + a.seams(CGRect(x: r.minX, y: r.minY, width: r.width, height: h), gap, path + [false]) + b.seams(CGRect(x: r.minX, y: r.minY + h + gap, width: r.width, height: max(0, r.height - h - gap)), gap, path + [true])
        }
    }
    func moving(_ path: ArraySlice<Bool>, to f: Double) -> Cut {
        let v = min(0.9, max(0.1, f)), next = path.dropFirst()
        switch self {
        case .photo: return self
        case .side(let g, let a, let b): return path.isEmpty ? .side(v, a, b) : path.first! ? .side(g, a, b.moving(next, to: f)) : .side(g, a.moving(next, to: f), b)
        case .stack(let g, let a, let b): return path.isEmpty ? .stack(v, a, b) : path.first! ? .stack(g, a, b.moving(next, to: f)) : .stack(g, a.moving(next, to: f), b)
        }
    }
    private var outline: String { switch self { case .photo(let i): "\(i)"; case .side(_, let a, let b): "(\(a.outline)|\(b.outline))"; case .stack(_, let a, let b): "(\(a.outline)/\(b.outline))" } }

    /// Tries many ways to cut the sheet and keeps those that crop least and treat the photos most evenly.
    static func suggest(_ r: [Double], sheet: Double, count: Int = 10) -> [Cut] {
        guard r.count > 1 else { return r.isEmpty ? [] : [.photo(0)] }
        var seed: UInt64 = 0x9E3779B97F4A7C15; func roll(_ n: Int) -> Int { seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17; return Int(seed % UInt64(n)) }
        func grow(_ a: Int, _ b: Int) -> Cut { if b - a == 1 { return .photo(a) }; let k = a + 1 + roll(b - a - 1), l = grow(a, k), m = grow(k, b); return roll(2) == 0 ? .side(0.5, l, m) : .stack(0.5, l, m) }
        var tried = Set<String>(), seen = Set<String>(), all: [(Cut, Double)] = []; let page = CGRect(x: 0, y: 0, width: sheet, height: 1)
        for _ in 0..<(r.count < 4 ? 120 : 2200) {
            let c = grow(0, r.count).natural(r); guard tried.insert(c.outline).inserted else { continue }
            var at: [Int: CGRect] = [:]; c.cells(page, 0, &at)
            // Two trees can draw nearly the same sheet, and nobody needs to choose between those.
            let look = at.sorted { $0.key < $1.key }.map { "\(Int(($0.value.minX / sheet * 10).rounded())),\(Int(($0.value.minY * 10).rounded()))" }.joined(separator: " "); guard seen.insert(look).inserted else { continue }
            var lost = 0.0, least = 1.0
            for (i, q) in at { let k = q.width / max(q.height, 1e-6) / r[i]; lost += 1 - min(k, 1 / k); least = min(least, q.width * q.height / sheet) }
            all.append((c, lost / Double(r.count) + max(0, 0.6 - least * Double(r.count)) * 0.6))
        }
        return all.sorted { $0.1 < $1.1 }.prefix(count).map(\.0)
    }
}

struct Collage: Equatable, Sendable {
    enum Shape: String, CaseIterable, Sendable, Identifiable { case square, portrait, story, landscape, wide, page; var id: Self { self }
        var title: String { switch self { case .square: "Square"; case .portrait: "4:5"; case .story: "Story"; case .landscape: "3:2"; case .wide: "Wide"; case .page: "A4" } }
        var ratio: Double { switch self { case .square: 1; case .portrait: 0.8; case .story: 9.0 / 16; case .landscape: 1.5; case .wide: 16.0 / 9; case .page: 210.0 / 297 } }
    }
    /// How one photo sits in its piece: how far in, and moved by what part of the spare room.
    struct Frame: Equatable, Sendable { var zoom = 1.0; var move = CGPoint.zero; var edit = PhotoEdit() }
    var cut: Cut
    /// Which photo each piece holds.
    var order: [Int]
    var frames: [Frame]
    var shape = Shape.square
    var gap = 0.012
    var corner = 0.0
    var paper: UInt32 = 0xFFFFFF
    /// The first photo, blurred and dimmed, behind the others instead of a plain colour.
    var soft = false
    var caption = ""
    /// A real-looking scene for the photos instead of a grid, and the roll that arranges it.
    var scene: Scene? = nil
    var seed: UInt64 = 1
    /// Each photo's width over its height, by photo.
    var aspects: [Double] = []

    func size(_ long: CGFloat) -> CGSize { shape.ratio >= 1 ? CGSize(width: long, height: (long / shape.ratio).rounded()) : CGSize(width: (long * shape.ratio).rounded(), height: long) }
    func band(_ s: CGSize) -> CGFloat { caption.isEmpty ? 0 : min(s.width, s.height) * 0.11 }
    func inner(_ s: CGSize) -> CGRect { let g = gap * min(s.width, s.height); return CGRect(x: g, y: g, width: s.width - g * 2, height: s.height - g * 2 - max(0, band(s) - g)) }
    func gap(_ s: CGSize) -> CGFloat { gap * min(s.width, s.height) }
    func cells(_ s: CGSize) -> [Int: CGRect] { var o: [Int: CGRect] = [:]; cut.cells(inner(s), gap(s), &o); return o }
    func radius(_ c: CGRect) -> CGFloat { corner * min(c.width, c.height) / 2 }
    /// Where a whole photo lands so that it always fills its piece.
    static func place(_ photo: CGSize, in c: CGRect, _ f: Frame) -> CGRect {
        let k = max(c.width / photo.width, c.height / photo.height) * max(1, f.zoom), w = photo.width * k, h = photo.height * k, x = min(1, max(-1, f.move.x)), y = min(1, max(-1, f.move.y))
        return CGRect(x: c.midX - w / 2 + x * (w - c.width) / 2, y: c.midY - h / 2 + y * (h - c.height) / 2, width: w, height: h)
    }
    /// Photos come one at a time, so ten large ones never sit in memory together.
    func picture(_ long: CGFloat, photo: (Int, CGFloat) -> CGImage?) -> CGImage? {
        if scene != nil { return scenePicture(long, photo: photo) }
        let s = size(long); guard let g = CGContext(data: nil, width: Int(s.width), height: Int(s.height), bitsPerComponent: 8, bytesPerRow: 0, space: PhotoRenderer.wide, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        g.interpolationQuality = .high; g.setFillColor(UIColor(hex: paper).cgColor); g.fill(CGRect(origin: .zero, size: s))
        if soft, let first = order.first, let p = photo(first, 160), let b = Self.backdrop(p, s) { g.draw(b, in: CGRect(origin: .zero, size: s)) }
        g.translateBy(x: 0, y: s.height); g.scaleBy(x: 1, y: -1)
        for (k, c) in cells(s).sorted(by: { $0.key < $1.key }) {
            let ok: Bool = autoreleasepool {
                let f = frames[order[k]]; guard let p = photo(order[k], max(c.width, c.height) * max(1, f.zoom) * 1.6) else { return false }
                let r = Self.place(CGSize(width: p.width, height: p.height), in: c, f); g.saveGState(); g.addPath(CGPath(roundedRect: c, cornerWidth: radius(c), cornerHeight: radius(c), transform: nil)); g.clip()
                g.translateBy(x: r.minX, y: r.maxY); g.scaleBy(x: 1, y: -1); g.draw(p, in: CGRect(origin: .zero, size: r.size)); g.restoreGState(); return true
            }
            if !ok { return nil }
        }
        if !caption.isEmpty {
            UIGraphicsPushContext(g); defer { UIGraphicsPopContext() }; let b = band(s), t = Self.words(caption, b, dark: isLight), z = t.size(), k = min(1, s.width * 0.92 / max(z.width, 1))
            g.saveGState(); g.translateBy(x: s.width / 2, y: s.height - b / 2); g.scaleBy(x: k, y: k); t.draw(at: CGPoint(x: -z.width / 2, y: -z.height / 2)); g.restoreGState()
        }
        return g.makeImage()
    }
    var isLight: Bool { !soft && paperIsLight }
    var paperIsLight: Bool { Double(paper >> 16 & 255) * 0.3 + Double(paper >> 8 & 255) * 0.59 + Double(paper & 255) * 0.11 > 140 }
    /// A photo spread over the whole sheet, soft and a little darker, so the photos on top stand out.
    static func backdrop(_ p: CGImage, _ s: CGSize) -> CGImage? {
        let s = CGSize(width: max(8, (s.width / 6).rounded()), height: max(8, (s.height / 6).rounded()))
        let i = CIImage(cgImage: p), k = max(s.width / i.extent.width, s.height / i.extent.height)
        let big = i.transformed(by: CGAffineTransform(scaleX: k, y: k).concatenating(.init(translationX: (s.width - i.extent.width * k) / 2, y: (s.height - i.extent.height * k) / 2)))
        let full = CGRect(origin: .zero, size: s), soft = big.clampedToExtent().applyingGaussianBlur(sigma: Double(min(s.width, s.height)) * 0.04).cropped(to: full)
        let dim = CIFilter.exposureAdjust(); dim.inputImage = soft; dim.ev = -0.7
        let rich = CIFilter.colorControls(); rich.inputImage = dim.outputImage; rich.saturation = 1.15
        return PhotoRenderer.context.createCGImage((rich.outputImage ?? soft).cropped(to: full), from: full, format: .RGBA8, colorSpace: PhotoRenderer.wide)
    }
    static func words(_ t: String, _ band: CGFloat, dark: Bool) -> NSAttributedString {
        let d = UIFontDescriptor.preferredFontDescriptor(withTextStyle: .body).withDesign(.serif) ?? .preferredFontDescriptor(withTextStyle: .body)
        return NSAttributedString(string: t, attributes: [.font: UIFont(descriptor: d, size: band * 0.42), .foregroundColor: dark ? UIColor(hex: 0x1B1D3A) : UIColor(hex: 0xF5F0E8)])
    }
}
