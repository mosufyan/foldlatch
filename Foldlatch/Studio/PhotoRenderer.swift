import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit
import Vision
import simd

/// Turns a photo and its list of changes into a new picture. Sizes follow the picture, so what's shown while editing is what gets saved.
final class PhotoRenderer: @unchecked Sendable {
    enum Stage: Sendable { case finished, uncropped, original }
    static let wide = CGColorSpace(name: CGColorSpace.displayP3)!
    private static let linear = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)!
    static let context = CIContext(options: [.workingColorSpace: linear, .workingFormat: CIFormat.RGBAh, .name: "studio"])
    let source: CIImage
    let size: CGSize
    private let lock = NSLock()
    private var table: (key: TableKey, data: Data)?
    private var mended: (spots: [Spot], covers: [Mark], image: CIImage)?
    private var people: CIImage??, subject: CIImage??
    private struct TableKey: Equatable { let look: Look, strength: Double, curves: Curves, mix: [Hue: Shift], tone: [Double] }

    init(_ image: CIImage) {
        let e = image.extent.integral
        source = image.transformed(by: .init(translationX: -e.minX, y: -e.minY)).settingProperties([:]); size = e.size
    }
    convenience init(_ image: CGImage) { self.init(CIImage(cgImage: image)) }
    /// Full size, the right way up, with nothing read from the file but its pixels.
    convenience init?(data: Data) {
        if let i = CIImage(data: data, options: [.applyOrientationProperty: true]), !i.extent.isInfinite, i.extent.width >= 1, i.extent.height >= 1 { self.init(i) }
        else if let c = MediaTools.downsample(data, max: 6000) { self.init(c) } else { return nil }
    }

    func picture(_ e: PhotoEdit, _ stage: Stage = .finished, max side: CGFloat? = nil) -> CGImage? {
        var i = render(e, stage); let long = max(i.extent.width, i.extent.height)
        var r = i.extent.integral
        // Weighs every pixel when making it smaller. Plain scaling skips some, which leaves small print and fine patterns jagged on an iPhone.
        if let side, long > side { let k = side / long; r = i.extent.applying(.init(scaleX: k, y: k)).integral; i = i.clampedToExtent().applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: k, kCIInputAspectRatioKey: 1]) }
        return Self.context.createCGImage(i.cropped(to: r), from: r, format: .RGBA8, colorSpace: Self.wide)
    }
    /// The finished file. It carries no place, camera, date or any other note.
    func file(_ e: PhotoEdit, quality: Double = 0.93) -> (Data, String)? {
        let i = render(e, .finished).settingProperties([:]), o = [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): quality]
        if let d = Self.context.heifRepresentation(of: i, format: .RGBA8, colorSpace: Self.wide, options: o) { return (d, "heic") }
        return Self.context.jpegRepresentation(of: i, colorSpace: Self.wide, options: o).map { ($0, "jpg") }
    }

    /// Only the light, colour and look, for a picture this renderer's size, such as one frame of a video.
    func grade(_ frame: CIImage, _ e: PhotoEdit) -> CIImage { finish(light(frame, e).cropped(to: CGRect(origin: .zero, size: size)), e) }
    func render(_ e: PhotoEdit, _ stage: Stage = .finished) -> CIImage {
        guard stage != .original else { return source }
        let covers = e.marks.filter { $0.kind == .cover }
        // Covered parts go first, so nothing that blurs or sharpens later can carry a trace of them outside the box. They're painted again at the end.
        var i = mend(e.spots, covers)
        if e.veil { i = veil(i) }
        i = light(i, e); i = i.cropped(to: CGRect(origin: .zero, size: size))
        for a in e.areas { i = local(i, a) }
        i = ink(i, e.marks.filter { $0.kind != .cover }); i = cover(i, covers)
        let c = e.shape.canvas(size)
        if !e.shape.isPlain { i = bend(i, e.shape, c) }
        if stage == .finished, e.shape.crop != CGRect(x: 0, y: 0, width: 1, height: 1) {
            let k = e.shape.crop, r = CGRect(x: k.minX * c.width, y: (1 - k.maxY) * c.height, width: k.width * c.width, height: k.height * c.height).integral.intersection(CGRect(origin: .zero, size: c))
            if r.width >= 1, r.height >= 1 { i = i.cropped(to: r).transformed(by: .init(translationX: -r.minX, y: -r.minY)) }
        }
        return finish(i, e)
    }

    // MARK: Light and colour
    private func light(_ start: CIImage, _ e: PhotoEdit) -> CIImage {
        var i = start; let long = max(size.width, size.height), full = CGRect(origin: .zero, size: size)
        func edge(_ f: (CIImage) -> CIImage?) { if let o = f(i.clampedToExtent()) { i = o.cropped(to: full) } }
        if e[.noise] > 0 { edge { let f = CIFilter.noiseReduction(); f.inputImage = $0; f.noiseLevel = Float(e[.noise] * 0.06); f.sharpness = 0.3; return f.outputImage } }
        if e[.exposure] != 0 { let f = CIFilter.exposureAdjust(); f.inputImage = i; f.ev = Float(e[.exposure] * 2); i = f.outputImage ?? i }
        if e[.warmth] != 0 || e[.tint] != 0 { let f = CIFilter.temperatureAndTint(); f.inputImage = i; f.neutral = CIVector(x: 6500 + e[.warmth] * 2600, y: e[.tint] * 60); f.targetNeutral = CIVector(x: 6500, y: 0); i = f.outputImage ?? i }
        let up = max(0, e[.shadows]) * 0.75 + e[.brilliance] * 0.35, down = max(0, -e[.highlights]) * 0.7 + max(0, e[.brilliance]) * 0.3
        if up != 0 || down > 0 { edge { let f = CIFilter.highlightShadowAdjust(); f.inputImage = $0; f.shadowAmount = Float(min(1, max(-1, up))); f.highlightAmount = Float(1 - min(0.9, down)); f.radius = Float(long * 0.012); return f.outputImage } }
        if let t = cube(e) { let f = CIFilter.colorCubeWithColorSpace(); f.inputImage = i; f.cubeDimension = Float(Self.steps); f.cubeData = t; f.colorSpace = Self.wide; i = f.outputImage ?? i }
        if e[.vibrance] != 0 { let f = CIFilter.vibrance(); f.inputImage = i; f.amount = Float(e[.vibrance]); i = f.outputImage ?? i }
        if e[.definition] > 0 { edge { let f = CIFilter.unsharpMask(); f.inputImage = $0; f.radius = Float(long * 0.015); f.intensity = Float(e[.definition] * 0.6); return f.outputImage } }
        if e[.sharpness] > 0 { edge { let f = CIFilter.unsharpMask(); f.inputImage = $0; f.radius = Float(max(0.6, long * 0.0006)); f.intensity = Float(e[.sharpness] * 1.4); return f.outputImage } }
        return i
    }
    private func finish(_ i: CIImage, _ e: PhotoEdit) -> CIImage {
        var i = i; let r = i.extent, long = max(r.width, r.height)
        if e[.vignette] != 0 {
            let g = CIFilter.radialGradient(); g.center = CGPoint(x: r.midX, y: r.midY); let half = hypot(r.width, r.height) / 2; g.radius0 = Float(half * 0.35); g.radius1 = Float(half * 1.02)
            let v = abs(e[.vignette]) * 0.75, tone = e[.vignette] > 0 ? 0.0 : 1.0; g.color0 = CIColor(red: tone, green: tone, blue: tone, alpha: 0); g.color1 = CIColor(red: tone, green: tone, blue: tone, alpha: v)
            if let o = g.outputImage { i = o.cropped(to: r).composited(over: i) }
        }
        if e[.grain] > 0, let n = CIFilter.randomGenerator().outputImage {
            // Grain the size of film's, whatever the picture's size.
            let s = max(1, long / 1800), a = e[.grain] * 0.22, m = CIFilter.colorMatrix(); m.inputImage = n.transformed(by: .init(scaleX: s, y: s)).cropped(to: r)
            m.rVector = CIVector(x: a, y: 0, z: 0, w: 0); m.gVector = CIVector(x: a, y: 0, z: 0, w: 0); m.bVector = CIVector(x: a, y: 0, z: 0, w: 0); m.aVector = CIVector(x: 0, y: 0, z: 0, w: 0); m.biasVector = CIVector(x: 0.5 - a / 2, y: 0.5 - a / 2, z: 0.5 - a / 2, w: 1)
            if let g = m.outputImage { let b = CIFilter.softLightBlendMode(); b.inputImage = g; b.backgroundImage = i; i = (b.outputImage ?? i).cropped(to: r) }
        }
        return i
    }

    static let steps = 33
    private func cube(_ e: PhotoEdit) -> Data? {
        let tone = [e[.contrast] + max(0, e[.brilliance]) * 0.15, e[.brightness], e[.blackPoint], e[.saturation], max(0, e[.highlights]), min(0, e[.shadows])]
        let k = TableKey(look: e.look, strength: e.strength, curves: e.curves, mix: e.mix.filter { $0.value != Shift() }, tone: tone)
        if k.look == .none, k.curves == Curves(), k.mix.isEmpty, tone.allSatisfy({ $0 == 0 }) { return nil }
        lock.lock(); defer { lock.unlock() }; if let table, table.key == k { return table.data }
        let d = Self.build(k.look.recipe, k.look == .none ? 0 : k.strength, k.curves, k.mix, tone); table = (k, d); return d
    }
    static func build(_ look: Look.Recipe, _ strength: Double, _ curves: Curves, _ mix: [Hue: Shift], _ tone: [Double]) -> Data {
        let n = steps, lines = Curves.Line.allCases.map { Curves.table(curves[$0], 1024) }, bends = Hue.allCases.map { mix[$0] ?? Shift() }, mixes = !mix.isEmpty
        func through(_ t: [Double], _ x: Double) -> Double { t[Int((min(1, max(0, x)) * 1023).rounded())] }
        func curve(_ x: Double, _ c: Double) -> Double { c >= 0 ? x + (x * x * (3 - 2 * x) - x) * c * 0.9 : x + (0.5 - x) * -c * 0.45 }
        func point(_ v: Double) -> Double {
            var x = min(1, max(0, v)); let b = tone[2] * 0.14
            x = b >= 0 ? max(0, (x - b) / (1 - b)) : x - b * (1 - x)
            if tone[1] != 0 { x = pow(x, pow(2, -tone[1] * 0.8)) }
            x += tone[4] * x * x * (1 - x) + tone[5] * x * (1 - x) * (1 - x); return min(1, max(0, curve(x, tone[0])))
        }
        var out = [Float](); out.reserveCapacity(n * n * n * 4); let grid = (0..<n).map { Double($0) / Double(n - 1) }, ready = grid.map(point)
        for b in 0..<n { for g in 0..<n { for r in 0..<n {
            var c = SIMD3(ready[r], ready[g], ready[b])
            if tone[3] != 0 { let y = luma(c); c = y + (c - y) * (tone[3] > 0 ? 1 + tone[3] * 0.9 : 1 + tone[3]) }
            if mixes { c = shift(c, bends) }
            c = SIMD3(through(lines[1], through(lines[0], c.x)), through(lines[2], through(lines[0], c.y)), through(lines[3], through(lines[0], c.z)))
            if strength > 0 {
                let y = luma(c); var l = y + (c - y) * look.colour; l = SIMD3(curve(min(1, max(0, l.x)), look.contrast), curve(min(1, max(0, l.y)), look.contrast), curve(min(1, max(0, l.z)), look.contrast))
                l = l + look.lift * (1 - l) + look.low * (1 - y) * (1 - y) * 4 * max(0.15, y) + look.high * y * y; c = c + (l - c) * strength
            }
            out += [Float(min(1, max(0, c.x))), Float(min(1, max(0, c.y))), Float(min(1, max(0, c.z))), 1]
        } } }
        return out.withUnsafeBytes { Data($0) }
    }
    private static func luma(_ c: SIMD3<Double>) -> Double { 0.2290 * c.x + 0.6917 * c.y + 0.0793 * c.z }
    /// Moves one band of colour and leaves the others, blending between neighbours. Greys never change.
    private static func shift(_ c: SIMD3<Double>, _ bends: [Shift]) -> SIMD3<Double> {
        let hi = c.max(), lo = c.min(), d = hi - lo; guard d > 1e-5 else { return c }
        var h = hi == c.x ? (c.y - c.z) / d : hi == c.y ? (c.z - c.x) / d + 2 : (c.x - c.y) / d + 4; h = (h * 60 + 360).truncatingRemainder(dividingBy: 360)
        let k = Hue.allCases.lastIndex { $0.middle <= h } ?? 7, next = (k + 1) % 8, a = Hue(rawValue: k)!.middle, z = next == 0 ? 360 : Hue(rawValue: next)!.middle, t = (h - a) / (z - a), w = t * t * (3 - 2 * t)
        let hue = bends[k].hue * (1 - w) + bends[next].hue * w, col = bends[k].colour * (1 - w) + bends[next].colour * w, lig = bends[k].light * (1 - w) + bends[next].light * w
        let sat = d / max(hi, 1e-6), nh = (h + hue * 30 + 360).truncatingRemainder(dividingBy: 360) / 60, ns = min(1, max(0, sat * (1 + col))), nv = min(1, max(0, hi * (1 + lig * 0.6 * sat)))
        let cc = nv * ns, x = cc * (1 - abs(nh.truncatingRemainder(dividingBy: 2) - 1)), m = nv - cc
        let p: SIMD3<Double> = switch Int(nh) { case 0: [cc, x, 0]; case 1: [x, cc, 0]; case 2: [0, cc, x]; case 3: [0, x, cc]; case 4: [x, 0, cc]; default: [cc, 0, x] }
        return p + m
    }

    // MARK: Places
    private func at(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * size.width, y: (1 - p.y) * size.height) }
    private func local(_ i: CIImage, _ a: Area) -> CIImage {
        var o = i; if a.light != 0 { let f = CIFilter.exposureAdjust(); f.inputImage = o; f.ev = Float(a.light * 1.6); o = f.outputImage ?? o }
        if a.contrast != 0 || a.colour != 0 { let f = CIFilter.colorControls(); f.inputImage = o; f.contrast = Float(1 + a.contrast * 0.35); f.saturation = Float(1 + a.colour); o = f.outputImage ?? o }
        if a.warmth != 0 { let f = CIFilter.temperatureAndTint(); f.inputImage = o; f.neutral = CIVector(x: 6500 + a.warmth * 2600, y: 0); f.targetNeutral = CIVector(x: 6500, y: 0); o = f.outputImage ?? o }
        if a.blur > 0 { o = o.clampedToExtent().applyingGaussianBlur(sigma: a.blur * Double(max(size.width, size.height)) * 0.02).cropped(to: i.extent) }
        var mask: CIImage?
        if a.subject {
            // Nothing found means nothing changes, rather than the whole photo.
            guard let s = subjectMask() else { return i }
            mask = a.outside ? s.applyingFilter("CIColorInvert") : s
        } else {
            let g = CIFilter.radialGradient(), r = a.radius * max(size.width, size.height); g.center = at(a.centre); g.radius0 = Float(r * 0.35); g.radius1 = Float(r)
            g.color0 = a.outside ? .black : .white; g.color1 = a.outside ? .white : .black; mask = g.outputImage
        }
        let b = CIFilter.blendWithMask(); b.inputImage = o; b.backgroundImage = i; b.maskImage = mask?.cropped(to: i.extent); return (b.outputImage ?? i).cropped(to: i.extent)
    }
    /// Averaged with a wide blur so no fine detail survives, made blocky so nothing can be sharpened back, then softened so it reads as a background rather than a mosaic. The people stay sharp.
    private func veil(_ i: CIImage) -> CIImage { Self.veil(i, size: size, keep: peopleMask()) }
    /// `keep` is white where the picture stays sharp.
    static func veil(_ i: CIImage, size: CGSize, keep m: CIImage?) -> CIImage {
        let r = CGRect(origin: .zero, size: size), long = max(size.width, size.height)
        let a = CIFilter.gaussianBlur(); a.inputImage = i.clampedToExtent(); a.radius = Float(long / 50)
        let p = CIFilter.pixellate(); p.inputImage = a.outputImage; p.scale = Float(max(8, long / 40)); p.center = .zero
        let b = CIFilter.gaussianBlur(); b.inputImage = p.outputImage; b.radius = Float(long / 80)
        let back = (b.outputImage ?? i).cropped(to: r)
        guard let m else { return back }
        let f = CIFilter.blendWithMask(); f.inputImage = i; f.backgroundImage = back; f.maskImage = m
        return (f.outputImage ?? back).cropped(to: r)
    }
    /// White over the photo's main subject (people, pets or things), with soft edges. Worked out once per photo, on the phone; people alone if nothing else is found.
    func subjectMask() -> CIImage? {
        lock.lock(); if let subject { lock.unlock(); return subject }; lock.unlock()
        var m: CIImage?
        let q = VNGenerateForegroundInstanceMaskRequest(), h = VNImageRequestHandler(ciImage: source)
        if (try? h.perform([q])) != nil, let r = q.results?.first, let b = try? r.generateScaledMaskForImage(forInstances: r.allInstances, from: h) { m = CIImage(cvPixelBuffer: b) }
        if m == nil { m = peopleMask() }
        if let k = m, Self.empty(k) { m = nil }
        m = m.map { k in k.transformed(by: .init(scaleX: size.width / k.extent.width, y: size.height / k.extent.height)) }
            .map { $0.clampedToExtent().applyingGaussianBlur(sigma: Double(max(size.width, size.height)) * 0.002).cropped(to: CGRect(origin: .zero, size: size)) }
        lock.lock(); subject = .some(m); lock.unlock(); return m
    }
    /// Whether a mask has nothing in it, as person-finding gives when there's nobody there.
    static func empty(_ m: CIImage) -> Bool {
        let f = CIFilter.areaMaximum(); f.inputImage = m; f.extent = m.extent; guard let o = f.outputImage else { return true }
        var p = [UInt8](repeating: 0, count: 4); context.render(o, toBitmap: &p, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil); return p[0] < 16
    }
    /// White where people are. Worked out once per photo, on the phone.
    private func peopleMask() -> CIImage? {
        lock.lock(); defer { lock.unlock() }
        if let people { return people }
        let q = VNGeneratePersonSegmentationRequest(); q.qualityLevel = .accurate; q.outputPixelFormat = kCVPixelFormatType_OneComponent8
        try? VNImageRequestHandler(ciImage: source).perform([q])
        let m = q.results?.first.map { CIImage(cvPixelBuffer: $0.pixelBuffer) }.map { $0.transformed(by: .init(scaleX: size.width / $0.extent.width, y: size.height / $0.extent.height)) }
        people = .some(m); return m
    }
    private func cover(_ i: CIImage, _ m: [Mark]) -> CIImage {
        m.reduce(i) { i, m in
            let b = m.box, r = CGRect(x: b.minX * size.width, y: (1 - b.maxY) * size.height, width: b.width * size.width, height: b.height * size.height).integral.insetBy(dx: -1, dy: -1).intersection(i.extent)
            return r.isNull || r.isEmpty ? i : CIImage(color: .black).cropped(to: r).composited(over: i)
        }
    }
    /// Only the part of the picture that was drawn on is held in memory.
    private func ink(_ i: CIImage, _ marks: [Mark]) -> CIImage {
        marks.reduce(i) { i, m in
            let long = max(size.width, size.height), w = m.width * long, p = m.points.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }; guard let first = p.first else { return i }
            var words: NSAttributedString?, area = p.reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }.insetBy(dx: -w * 5, dy: -w * 5), upright = CGAffineTransform.identity
            if case .text(let t) = m.kind {
                let s = NSShadow(); s.shadowColor = UIColor.black.withAlphaComponent(0.45); s.shadowBlurRadius = w * 0.5; let para = NSMutableParagraphStyle(); para.alignment = .center
                let a = NSAttributedString(string: t, attributes: [.font: UIFont.systemFont(ofSize: w * 6, weight: .semibold), .foregroundColor: UIColor(hex: m.colour), .shadow: s, .paragraphStyle: para]), b = a.size(); words = a
                if let g = m.upright, !g.isPlain { upright = g.undone }
                area = CGRect(x: -b.width / 2, y: -b.height / 2, width: b.width, height: b.height).insetBy(dx: -w, dy: -w).applying(upright).offsetBy(dx: first.x, dy: first.y)
            }
            area = area.integral.intersection(CGRect(origin: .zero, size: size)); guard area.width >= 1, area.height >= 1, !area.isNull else { return i }
            let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = false; f.preferredRange = .standard
            let layer = UIGraphicsImageRenderer(size: area.size, format: f).image { c in
                let g = c.cgContext; g.translateBy(x: -area.minX, y: -area.minY); if let words { let b = words.size(); g.translateBy(x: first.x, y: first.y); g.concatenate(upright); words.draw(in: CGRect(x: -b.width / 2, y: -b.height / 2, width: b.width, height: b.height)); return }
                g.setLineCap(m.kind == .highlighter ? .butt : .round); g.setLineJoin(.round); g.setStrokeColor(UIColor(hex: m.colour).cgColor); g.setLineWidth(m.kind == .highlighter ? w * 3 : w)
                if m.kind == .arrow, let last = p.last, last != first {
                    let a = atan2(last.y - first.y, last.x - first.x), h = w * 4; g.move(to: first); g.addLine(to: last)
                    for t in [a + 2.55, a - 2.55] { g.move(to: last); g.addLine(to: CGPoint(x: last.x + cos(t) * h, y: last.y + sin(t) * h)) }
                } else { g.move(to: first); if p.count == 1 { g.addLine(to: CGPoint(x: first.x + 0.1, y: first.y)) }; for k in 1..<max(1, p.count) { let a = p[k - 1], b = p[k]; g.addQuadCurve(to: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), control: a) }; if p.count > 1 { g.addLine(to: p[p.count - 1]) } }
                g.strokePath()
            }
            guard let c = layer.cgImage else { return i }
            var top = CIImage(cgImage: c).transformed(by: .init(translationX: area.minX, y: size.height - area.maxY))
            if m.kind == .highlighter { let k = CIFilter.colorMatrix(); k.inputImage = top; k.aVector = CIVector(x: 0, y: 0, z: 0, w: 0.4); top = k.outputImage ?? top }
            return top.composited(over: i).cropped(to: i.extent)
        }
    }
    private func bend(_ i: CIImage, _ g: Geometry, _ c: CGSize) -> CIImage {
        let m = g.matrix(size); func to(_ x: Double, _ y: Double) -> CGPoint { let q = m * SIMD3(x, y, 1); return CGPoint(x: q.x / q.z, y: c.height - q.y / q.z) }
        let f = CIFilter.perspectiveTransform(); let e = 4.0
        // The outermost row is repeated a little beyond the edge, so smoothing never mixes it with nothing.
        f.inputImage = i.clampedToExtent().cropped(to: CGRect(origin: .zero, size: size).insetBy(dx: -e, dy: -e)); f.topLeft = to(-e, -e); f.topRight = to(size.width + e, -e); f.bottomLeft = to(-e, size.height + e); f.bottomRight = to(size.width + e, size.height + e)
        return (f.outputImage ?? i).cropped(to: CGRect(origin: .zero, size: c))
    }

    // MARK: Mending
    private func mend(_ spots: [Spot], _ covers: [Mark]) -> CIImage {
        guard !spots.isEmpty || !covers.isEmpty else { return source }
        lock.lock(); defer { lock.unlock() }; if let mended, mended.spots == spots, mended.covers == covers { return mended.image }
        var i: CIImage, rest = spots[...]
        // Carries on from the last mend, so adding a tenth spot doesn't redo the first nine.
        if let mended, mended.covers == covers, spots.starts(with: mended.spots) { i = mended.image; rest = spots.dropFirst(mended.spots.count) } else { i = cover(source, covers) }
        for s in rest { i = heal(i, s) }
        mended = (spots, covers, i); return i
    }
    private func ring(_ s: Spot) -> CGRect { let r = s.radius * max(size.width, size.height), c = at(s.centre); return CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2).insetBy(dx: -2, dy: -2).integral }
    private func pixels(_ i: CIImage, _ r: CGRect) -> [Float] {
        let w = Int(r.width), h = Int(r.height); var out = [Float](repeating: 0, count: w * h * 4)
        out.withUnsafeMutableBytes { Self.context.render(i.clampedToExtent(), toBitmap: $0.baseAddress!, rowBytes: w * 16, bounds: r, format: .RGBAf, colorSpace: Self.linear) }; return out
    }
    /// Copies texture from a clean place nearby and bends its colour to meet the edge of the spot, so no patch shows.
    private func heal(_ i: CIImage, _ s: Spot) -> CIImage {
        let box = ring(s), w = Int(box.width), h = Int(box.height); guard w > 4, h > 4, w < 4000, h < 4000 else { return i }
        let old = pixels(i, box), new = pixels(i, box.offsetBy(dx: s.from.dx * size.width, dy: -s.from.dy * size.height)), n = 40, r2 = 0.9 * 0.9
        var gap = [SIMD4<Float>](repeating: .zero, count: n * n), inside = [Bool](repeating: false, count: n * n)
        func px(_ a: [Float], _ x: Int, _ y: Int) -> SIMD4<Float> { let k = (y * w + x) * 4; return SIMD4(a[k], a[k + 1], a[k + 2], 0) }
        for y in 0..<n { for x in 0..<n { let u = (Double(x) + 0.5) / Double(n) * 2 - 1, v = (Double(y) + 0.5) / Double(n) * 2 - 1; inside[y * n + x] = u * u + v * v < r2; let a = min(w - 1, x * w / n), b = min(h - 1, y * h / n); gap[y * n + x] = px(old, a, b) - px(new, a, b) } }
        var sum = SIMD4<Float>.zero, count: Float = 0; for k in gap.indices where !inside[k] { sum += gap[k]; count += 1 }; for k in gap.indices where inside[k] { gap[k] = sum / max(1, count) }
        for _ in 0..<220 { for y in 1..<(n - 1) { for x in 1..<(n - 1) where inside[y * n + x] { let k = y * n + x, m = (gap[k - 1] + gap[k + 1] + gap[k - n] + gap[k + n]) * 0.25; gap[k] += (m - gap[k]) * 1.8 } } }
        var out = [Float](repeating: 0, count: w * h * 4)
        for y in 0..<h { for x in 0..<w {
            let u = (Float(x) + 0.5) / Float(w) * 2 - 1, v = (Float(y) + 0.5) / Float(h) * 2 - 1, d = (u * u + v * v).squareRoot(); guard d < 1 else { continue }
            let e = min(1, max(0, (1 - d) / 0.12)), a = e * e * (3 - 2 * e), gx = min(Float(n) - 1.001, max(0, (u + 1) / 2 * Float(n) - 0.5)), gy = min(Float(n) - 1.001, max(0, (v + 1) / 2 * Float(n) - 0.5)), x0 = Int(gx), y0 = Int(gy), fx = gx - Float(x0), fy = gy - Float(y0), k = y0 * n + x0
            let top = gap[k] + (gap[k + 1] - gap[k]) * fx, low = gap[k + n] + (gap[k + n + 1] - gap[k + n]) * fx, c = simd_max(px(new, x, y) + top + (low - top) * fy, .zero) * a, o = (y * w + x) * 4
            out[o] = c.x; out[o + 1] = c.y; out[o + 2] = c.z; out[o + 3] = a
        } }
        let patch = CIImage(bitmapData: out.withUnsafeBytes { Data($0) }, bytesPerRow: w * 16, size: box.size, format: .RGBAf, colorSpace: Self.linear).transformed(by: .init(translationX: box.minX, y: box.minY))
        return patch.composited(over: i).cropped(to: i.extent)
    }
    /// The best nearby place to borrow from: one whose edge already looks like the spot's edge, and which is itself plain.
    func spot(at centre: CGPoint, radius: Double, after e: PhotoEdit) -> Spot {
        let i = mend(e.spots, e.marks.filter { $0.kind == .cover }), long = max(size.width, size.height); var best = Spot(centre: centre, radius: radius, from: CGVector(dx: radius * 2.2 * long / size.width, dy: 0)), low = Float.infinity
        let box = ring(best), w = Int(box.width), h = Int(box.height); guard w > 4, h > 4, w < 2000 else { return best }; let old = pixels(i, box), full = CGRect(origin: .zero, size: size)
        let step = max(1, w / 24)
        for far in [2.2, 3.2] { for k in 0..<12 {
            let a = Double(k) / 12 * 2 * .pi, v = CGVector(dx: cos(a) * radius * far * long / size.width, dy: sin(a) * radius * far * long / size.height), r = box.offsetBy(dx: v.dx * size.width, dy: -v.dy * size.height); guard full.contains(r) else { continue }
            let new = pixels(i, r); var edge: Float = 0, n: Float = 0, mean = SIMD4<Float>.zero, square = SIMD4<Float>.zero, m: Float = 0
            for y in stride(from: 0, to: h, by: step) { for x in stride(from: 0, to: w, by: step) {
                let u = (Float(x) + 0.5) / Float(w) * 2 - 1, q = (Float(y) + 0.5) / Float(h) * 2 - 1, d = u * u + q * q, o = (y * w + x) * 4, b = SIMD4(new[o], new[o + 1], new[o + 2], 0)
                if d > 0.8, d < 1.15 { edge += abs(simd_reduce_add(simd_abs(SIMD4(old[o], old[o + 1], old[o + 2], 0) - b))); n += 1 } else if d < 0.8 { mean += b; square += b * b; m += 1 }
            } }
            let spread = simd_reduce_add(simd_max(square / max(1, m) - (mean / max(1, m)) * (mean / max(1, m)), .zero)).squareRoot(), score = edge / max(1, n) + spread * 1.5
            if score < low { low = score; best.from = v }
        } }
        return best
    }

    /// A starting point worked out from the picture's own light. It sets the same sliders you can move.
    func auto() -> [Adjust: Double] {
        let s = 128 / max(size.width, size.height), i = source.transformed(by: .init(scaleX: s, y: s)), r = i.extent.integral, w = Int(r.width), h = Int(r.height); guard w > 0, h > 0 else { return [:] }
        var p = [UInt8](repeating: 0, count: w * h * 4); Self.context.render(i, toBitmap: &p, rowBytes: w * 4, bounds: r, format: .RGBA8, colorSpace: Self.wide)
        var y = [Double](), sat = 0.0; for k in stride(from: 0, to: p.count, by: 4) { let c = SIMD3(Double(p[k]), Double(p[k + 1]), Double(p[k + 2])) / 255; y.append(Self.luma(c)); sat += c.max() - c.min() }
        y.sort(); sat /= Double(y.count); func at(_ f: Double) -> Double { y[min(y.count - 1, Int(f * Double(y.count)))] }
        let dark = at(0.02), mid = at(0.5), bright = at(0.98); func hold(_ v: Double, _ a: Double, _ b: Double) -> Double { let c = min(b, max(a, v)); return abs(c) < 0.03 ? 0 : (c * 100).rounded() / 100 }
        var o: [Adjust: Double] = [.exposure: hold((0.45 - mid) * 0.9, -0.3, 0.45), .blackPoint: hold((dark - 0.03) * 2.5, 0, 0.45), .highlights: hold(-(bright - 0.93) * 6, -0.45, 0), .shadows: hold((0.12 - at(0.2)) * 2.5, 0, 0.4), .contrast: hold((0.75 - (bright - dark)) * 0.6, 0, 0.3), .vibrance: hold((0.3 - sat) * 0.8, 0, 0.3), .definition: 0.12]
        o = o.filter { $0.value != 0 }; return o
    }
}
extension UIColor { convenience init(hex: UInt32) { self.init(red: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1) } }
