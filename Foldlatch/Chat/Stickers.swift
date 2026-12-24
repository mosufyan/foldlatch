import CoreImage
import SwiftUI
import Vision

/// Foldlatch's own stickers: small folded papers, drawn and moved by code, so sending one is only sending its name.
struct PaperSticker: View {
    @Environment(\.accessibilityReduceMotion) private var still
    let name: String
    var size: CGFloat = 120
    var moves = true
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 40, paused: still || !moves)) { t in
            let s = still || !moves ? 0 : t.date.timeIntervalSinceReferenceDate
            Canvas { c, z in Self.draw(name, in: &c, size: z, at: s) }
        }.frame(width: size, height: size).accessibilityElement().accessibilityLabel("Sticker, \(name)")
    }
    /// One flat piece of paper. `part` 1 and 2 are the pieces that move by themselves.
    struct Facet { let points: [CGPoint], tint: Int, shade: Double; var part = 0 }
    private static func f(_ s: String, _ tint: Int, _ shade: Double, _ part: Int = 0) -> Facet { .init(points: s.split(separator: " ").map { let p = $0.split(separator: ","); return CGPoint(x: Double(p[0])!, y: Double(p[1])!) }, tint: tint, shade: shade, part: part) }
    private static func ring(_ n: Int, _ r: Double, _ k: Int, turn: Double = 0) -> CGPoint { let a = Double(k) / Double(n) * 2 * .pi - .pi / 2 + turn; return .init(x: 50 + cos(a) * r, y: 50 + sin(a) * r) }
    static let white = -1, dark = -2
    static let facets: [String: [Facet]] = {
        let page = [f("14,16 70,16 88,34 88,86 14,86", 1, 0), f("70,16 88,34 70,34", 1, 0.32), f("14,86 88,86 88,60", 1, 0.08)]
        return [
            "heart": [f("50,90 10,48 10,28 28,12 50,30", 0, 0), f("50,90 90,48 90,28 72,12 50,30", 0, 0.22), f("10,28 28,12 50,30 34,44", 0, -0.14), f("90,28 72,12 50,30 66,44", 0, 0.1), f("50,90 34,44 50,30 66,44", 0, 0.12)],
            "crane": [f("44,48 32,8 62,54", 4, 0.3, 1), f("30,60 52,46 70,60 50,76", 4, 0.08), f("30,60 8,26 38,54", 4, -0.05), f("8,26 2,36 14,35", 4, 0.35), f("70,60 98,30 60,53", 4, 0.2), f("50,46 80,10 68,58", 4, -0.12, 1)],
            "boat": [f("8,62 92,62 74,86 26,86", 0, 0.05), f("8,62 50,62 26,86", 0, -0.1), f("48,10 48,58 14,58", 1, -0.05), f("52,20 52,58 84,58", 1, 0.2)],
            "plane": [f("4,50 96,12 38,60", 3, -0.08), f("38,60 96,12 62,86", 3, 0.12), f("38,60 96,12 34,86", 3, 0.38), f("34,86 38,60 50,71", 3, 0.25)],
            "star": (0..<5).flatMap { k -> [Facet] in let o = ring(10, 46, k * 2), a = ring(10, 20, k * 2 - 1), b = ring(10, 20, k * 2 + 1), m = CGPoint(x: 50, y: 50); return [Facet(points: [m, a, o], tint: 1, shade: -0.08), Facet(points: [m, o, b], tint: 1, shade: 0.2)] },
            "sun": (0..<12).map { k in Facet(points: [ring(12, 28, k), ring(24, 47, k * 2 + 1), ring(12, 28, k + 1)], tint: 0, shade: k % 2 == 0 ? 0 : 0.18, part: 1) } + (0..<8).map { k in Facet(points: [.init(x: 50, y: 50), ring(8, 28, k), ring(8, 28, k + 1)], tint: 1, shade: Double(k % 3) * 0.09) },
            "moon": [f("66,8 38,18 24,42 48,40 54,22", 4, -0.12), f("24,42 28,68 50,58 48,40", 4, 0.08), f("28,68 48,88 78,86 60,74 50,58", 4, 0.24), f("80,22 83,30 91,33 83,36 80,44 77,36 69,33 77,30", 1, 0, 1)],
            "hug": [f("30,8 44,16 44,32 30,40 16,32 16,16", 1, 0), f("30,40 44,32 44,16", 1, 0.16), f("12,92 18,46 46,44 54,92", 3, 0), f("70,8 84,16 84,32 70,40 56,32 56,16", 1, 0.06), f("70,40 84,32 84,16", 1, 0.22), f("88,92 82,46 54,44 46,92", 0, 0.05), f("20,52 80,60 80,70 18,64", 3, 0.2, 1), f("80,72 26,76 26,85 82,84", 0, 0.26, 1)],
            "laugh": page + [f("26,44 34,34 42,44 38,46 34,41 30,46", dark, 0), f("58,44 66,34 74,44 70,46 66,41 62,46", dark, 0), f("28,56 74,56 64,76 38,76", dark, 0, 1), f("38,70 64,70 60,76 42,76", 0, 0, 1)],
            "wow": page + [f("30,34 38,34 40,42 34,48 28,42", dark, 0), f("62,34 70,34 72,42 66,48 60,42", dark, 0), f("50,54 58,60 58,72 50,78 42,72 42,60", dark, 0, 1)],
            "sad": page + [f("28,38 40,42 38,48 28,46", dark, 0), f("72,38 60,42 62,48 72,46", dark, 0), f("34,74 50,62 66,74 62,76 50,68 38,76", dark, 0), f("32,50 37,60 32,65 27,60", 3, 0.1, 1)],
            "thanks": [f("48,52 52,52 53,94 47,94", 2, 0.3), f("50,88 26,66 34,84", 2, 0), f("50,88 76,64 66,84", 2, 0.2), f("50,56 24,42 28,14 44,30", 0, -0.08, 1), f("50,56 76,42 72,14 56,30", 0, 0.16, 1), f("50,58 38,36 50,8 62,36", 0, 0.04, 1)],
        ]
    }()
    private static func fill(_ x: Facet) -> Color {
        if x.tint == white { return .white }; if x.tint == dark { return Color(red: 0.1, green: 0.1, blue: 0.21) }
        let t = Color.tint(x.tint); return x.shade < 0 ? t.front.mix(with: .white, by: -x.shade * 2) : t.front.mix(with: t.back, by: min(1, x.shade * 2.4))
    }
    static func draw(_ name: String, in c: inout GraphicsContext, size z: CGSize, at t: Double) {
        guard let all = facets[name] else { return }; let k = min(z.width, z.height) / 100, wave = sin(t * 2.4), m = CGPoint(x: 50, y: 50)
        var whole = CGAffineTransform.identity; func about(_ p: CGPoint, _ x: CGAffineTransform) -> CGAffineTransform { CGAffineTransform(translationX: -p.x, y: -p.y).concatenating(x).concatenating(.init(translationX: p.x, y: p.y)) }
        var part = CGAffineTransform.identity
        switch name {
        case "heart": let b = pow(max(0, sin(t * 4.2)), 6) * 0.1; whole = about(m, .init(scaleX: 0.92 + b, y: 0.92 + b))
        case "crane": whole = .init(translationX: 0, y: wave * 2.5); part = about(.init(x: 52, y: 52), .init(scaleX: 1, y: 0.62 + 0.38 * cos(t * 4.2)))
        case "boat": whole = about(.init(x: 50, y: 80), .init(rotationAngle: wave * 0.09)).concatenating(.init(translationX: 0, y: sin(t * 1.7) * 2))
        case "plane": whole = .init(translationX: sin(t * 1.3) * 3, y: wave * 4).concatenating(about(m, .init(rotationAngle: cos(t * 2.4) * 0.07)))
        case "star": whole = about(m, CGAffineTransform(rotationAngle: wave * 0.16).scaledBy(x: 0.94 + 0.05 * cos(t * 3), y: 0.94 + 0.05 * cos(t * 3)))
        case "sun": part = about(m, .init(rotationAngle: t * 0.5))
        case "moon": whole = about(m, .init(rotationAngle: wave * 0.05)); let s = 0.75 + 0.3 * abs(sin(t * 2)); part = about(.init(x: 80, y: 33), .init(scaleX: s, y: s))
        case "hug": let s = 1 - 0.03 * (1 + wave); whole = about(.init(x: 50, y: 92), .init(scaleX: s, y: 2 - s)); part = .init(translationX: 0, y: wave)
        case "laugh": whole = about(.init(x: 50, y: 80), .init(rotationAngle: sin(t * 9) * 0.035)); part = about(.init(x: 50, y: 56), .init(scaleX: 1, y: 0.85 + 0.15 * sin(t * 9)))
        case "wow": let s = 1 + 0.12 * wave; part = about(.init(x: 50, y: 66), .init(scaleX: s, y: s))
        case "sad": whole = about(.init(x: 50, y: 86), .init(rotationAngle: wave * 0.03)); part = .init(translationX: 0, y: (t * 0.45).truncatingRemainder(dividingBy: 1) * 18)
        case "thanks": whole = about(.init(x: 50, y: 94), .init(rotationAngle: wave * 0.06)); let s = 0.95 + 0.05 * cos(t * 2); part = about(.init(x: 50, y: 56), .init(scaleX: s, y: s))
        default: break
        }
        for x in all { let how = (x.part == 0 ? whole : part.concatenating(whole)).concatenating(.init(scaleX: k, y: k)); var p = Path(); p.addLines(x.points); p.closeSubpath(); let q = p.applying(how), color = fill(x); c.fill(q, with: .color(color)); c.stroke(q, with: .color(color), lineWidth: 0.6) }
    }
}

/// Cuts someone or something out of a private photo and gives it a white paper edge. It all happens on this phone.
enum StickerMaker {
    static func make(from data: Data) async throws -> Data { try await MediaTools.work {
        guard let i = MediaTools.downsample(data, max: 900) else { throw VaultError.unsupported }
        for side in [360, 280, 200] { if let s = sheet(cut(i) ?? i, side: side, cut: true), let d = MediaTools.encode(s, quality: 0.75), d.count <= ChatSticker.maxBytes { return d } }; throw VaultError.tooBig
    } }
    private static func cut(_ i: CGImage) -> CGImage? {
        let r = VNGenerateForegroundInstanceMaskRequest(), h = VNImageRequestHandler(cgImage: i); guard (try? h.perform([r])) != nil, let o = r.results?.first, !o.allInstances.isEmpty, let b = try? o.generateMaskedImage(ofInstances: o.allInstances, from: h, croppedToInstancesExtent: true) else { return nil }
        let c = CIImage(cvPixelBuffer: b); return CIContext().createCGImage(c, from: c.extent)
    }
    /// The picture's own outline, drawn in white around itself.
    private static func sheet(_ i: CGImage, side: Int, cut: Bool) -> CGImage? {
        guard let c = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let edge = CGFloat(side) * 0.03, room = CGFloat(side) - edge * 4, k = min(room / CGFloat(i.width), room / CGFloat(i.height)), w = CGFloat(i.width) * k, h = CGFloat(i.height) * k, r = CGRect(x: (CGFloat(side) - w) / 2, y: (CGFloat(side) - h) / 2, width: w, height: h)
        c.interpolationQuality = .high; c.saveGState(); let whole = CGRect(x: 0, y: 0, width: side, height: side)
        c.beginTransparencyLayer(auxiliaryInfo: nil); for a in 0..<24 { let t = Double(a) / 24 * 2 * .pi; c.draw(i, in: r.offsetBy(dx: cos(t) * edge, dy: sin(t) * edge)) }; c.setBlendMode(.sourceIn); c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(whole); c.endTransparencyLayer(); c.restoreGState(); c.draw(i, in: r); return c.makeImage()
    }
}
struct StickerView: View {
    let name: String?, image: Data?
    var size: CGFloat = 130
    var moves = true
    @State private var shown: CGImage?
    var body: some View {
        if let name { if let p = StickerPack.all[name] { PackSticker(item: p, size: size, moves: moves) } else { PaperSticker(name: name, size: size, moves: moves) } }
        else { ZStack { if let shown { Image(decorative: shown, scale: 1).resizable().scaledToFit() } }.frame(width: size, height: size).accessibilityElement().accessibilityLabel("Sticker made from a photo").task { if let image { shown = await MediaTools.work { MediaTools.downsample(image, max: 400) } } } }
    }
}
