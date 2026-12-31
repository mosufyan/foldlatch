import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit
import Vision

/// Draws one frame of an edited video: faces hidden first, then the look, the turn, the frame and the words.
/// The player and the export share it, so what's shown while editing is what gets saved.
final class VideoGrader: @unchecked Sendable {
    private let lock = NSLock()
    private var change: VideoWork.Change
    private var renderer: PhotoRenderer?
    /// Each face hidden lately, where it was and when it was last found.
    private var seen: [Face] = []
    struct Face: Equatable { var box: CGRect, time: Double }
    private var label: (key: String, image: CIImage)?, said: (key: String, image: CIImage)?
    /// The saved film starts at the trim and runs at its speed; the preview plays the original's own time.
    private let trimmed: Bool
    private let finder: @Sendable (CIImage) -> [CGRect]
    /// How long a face stays hidden after the phone loses sight of it, so a turned head or a blink never shows it.
    static let hold = 0.75

    init(_ c: VideoWork.Change, faces: @escaping @Sendable (CIImage) -> [CGRect] = VideoGrader.faces, trimmed: Bool = false) { change = c; finder = faces; self.trimmed = trimmed }
    /// While cropping, the whole turned picture shows so the frame can be dragged over it.
    private var whole = false
    func showWhole(_ on: Bool) { lock.withLock { whole = on } }
    func set(_ c: VideoWork.Change) { lock.withLock { if c.faces != change.faces { seen = [] }; change = c } }
    /// Another one for the same moment, which remembers the faces this one is still hiding. For a still of what's on screen.
    func twin(_ c: VideoWork.Change) -> VideoGrader { let g = VideoGrader(c, faces: finder, trimmed: trimmed); g.seen = lock.withLock { seen }; return g }

    /// The finished size: turned, then cut to the chosen shape around the middle. Always even, as video needs.
    static func size(_ shown: CGSize, _ c: VideoWork.Change, whole: Bool = false) -> CGSize {
        var s = (c.turns % 2 + 2) % 2 == 1 ? CGSize(width: shown.height, height: shown.width) : shown
        if whole {} else if let b = clamp(c.box) { s = CGSize(width: s.width * b.width, height: s.height * b.height) } else if let r = c.frame.ratio { if s.width / s.height > r { s.width = s.height * r } else { s.height = s.width / r } }
        return CGSize(width: max(2, (s.width / 2).rounded(.down) * 2), height: max(2, (s.height / 2).rounded(.down) * 2))
    }

    static func clamp(_ b: CGRect?) -> CGRect? {
        guard let b else { return nil }; let w = min(1, max(0.1, b.width)), h = min(1, max(0.1, b.height))
        return CGRect(x: min(max(0, b.minX), 1 - w), y: min(max(0, b.minY), 1 - h), width: w, height: h)
    }
    func frame(_ source: CIImage, at t: Double) -> CIImage {
        let (c, whole) = lock.withLock { (change, self.whole) }, e = source.extent, size = e.size
        var i = source.transformed(by: .init(translationX: -e.minX, y: -e.minY))
        if c.faces { i = hide(i, size, at: trimmed ? t * min(4, max(0.25, c.speed)) : t) }
        if c.grade != PhotoEdit() { i = grader(size).grade(i, c.grade) }
        let q = (c.turns % 4 + 4) % 4
        if c.mirror || q != 0 {
            var m = CGAffineTransform.identity
            if c.mirror { m = m.concatenating(.init(scaleX: -1, y: 1)) }
            if q != 0 { m = m.concatenating(.init(rotationAngle: -CGFloat(q) * .pi / 2)) }
            i = i.transformed(by: m); let x = i.extent; i = i.transformed(by: .init(translationX: -x.minX, y: -x.minY))
        }
        let out = Self.size(size, c, whole: whole), full = i.extent
        var r = CGRect(x: ((full.width - out.width) / 2).rounded(), y: ((full.height - out.height) / 2).rounded(), width: out.width, height: out.height)
        if !whole, let b = Self.clamp(c.box) { r.origin = CGPoint(x: min(max(0, (b.minX * full.width).rounded()), full.width - out.width), y: min(max(0, ((1 - b.maxY) * full.height).rounded()), full.height - out.height)) }
        i = i.cropped(to: r).transformed(by: .init(translationX: -r.minX, y: -r.minY))
        let title = words(c, out); if let title { i = title.composited(over: i) }
        let at = trimmed ? c.start + t * min(4, max(0.25, c.speed)) : t
        if let line = c.captions.first(where: { at >= $0.start && at < $0.end }) {
            let floor = c.place == .bottom ? title.map { $0.extent.maxY + out.height * 0.02 } : nil
            if let w = caption(line.text, out, above: floor) { i = w.composited(over: i) }
        }
        return i.cropped(to: CGRect(origin: .zero, size: out))
    }

    private func grader(_ size: CGSize) -> PhotoRenderer {
        lock.withLock {
            if let renderer, renderer.size == size { return renderer }
            let r = PhotoRenderer(CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: size))); renderer = r; return r
        }
    }

    // MARK: Faces
    /// Every face Vision finds, in parts of the frame from 0 to 1 with the origin at the bottom left.
    static let faces: @Sendable (CIImage) -> [CGRect] = { i in
        let long = max(i.extent.width, i.extent.height), s = min(1, 720 / max(long, 1)), small = i.transformed(by: .init(scaleX: s, y: s))
        let q = VNDetectFaceRectanglesRequest(); try? VNImageRequestHandler(ciImage: small).perform([q])
        return (q.results ?? []).map(\.boundingBox)
    }
    /// Follows each face by itself. One the phone has just lost stays hidden where it was last seen, whoever else is still in view.
    /// A face counts as followed only when a new box is close to its old place; anything less certain stays hidden too.
    static func follow(_ before: [Face], _ now: [CGRect], at t: Double) -> [Face] {
        var lost = before.filter { abs(t - $0.time) <= hold }
        let near = now.indices.flatMap { n in lost.indices.map { k in (n, k, hypot(now[n].midX - lost[k].box.midX, now[n].midY - lost[k].box.midY)) } }
            .filter { n, k, far in far <= 0.6 * max(now[n].width, now[n].height, lost[k].box.width, lost[k].box.height) }.sorted { $0.2 < $1.2 }
        var taken: Set<Int> = [], found: Set<Int> = []
        for (n, k, _) in near where !taken.contains(n) && !found.contains(k) { taken.insert(n); found.insert(k) }
        lost = lost.indices.filter { !found.contains($0) }.map { lost[$0] }
        return now.map { Face(box: $0, time: t) } + lost
    }
    /// `t` is the original film's own time, so slow motion hides a lost face for as many frames as the preview does.
    private func hide(_ i: CIImage, _ size: CGSize, at t: Double) -> CIImage {
        let now = finder(i), boxes = lock.withLock { seen = Self.follow(seen, now, at: t); return seen.map(\.box) }
        guard !boxes.isEmpty else { return i }
        let whole = CGRect(origin: .zero, size: size)
        let areas: [CGRect] = boxes.map { (b: CGRect) -> CGRect in
            let r = CGRect(x: b.minX * size.width, y: b.minY * size.height, width: b.width * size.width, height: b.height * size.height)
            // Wider than the face, and taller still, to take in hair, ears and chin.
            return r.insetBy(dx: -r.width * 0.35, dy: -r.height * 0.45).intersection(whole)
        }.filter { (a: CGRect) in !a.isNull && a.width >= 1 && a.height >= 1 }
        guard let widest = areas.map({ $0.width }).max() else { return i }
        // Four blocks across the face, then softened: too little is left to recognise anyone, or to undo.
        let block = max(8, widest / 4)
        let hidden = i.clampedToExtent().applyingFilter("CIPixellate", parameters: [kCIInputScaleKey: block, kCIInputCenterKey: CIVector(x: 0, y: 0)]).applyingGaussianBlur(sigma: block).cropped(to: whole)
        var mask = CIImage.empty()
        for a in areas { let g = CIFilter.roundedRectangleGenerator(); g.extent = a; g.radius = Float(min(a.width, a.height) * 0.35); g.color = .white; if let o = g.outputImage { mask = o.composited(over: mask) } }
        let b = CIFilter.blendWithMask(); b.inputImage = hidden; b.backgroundImage = i; b.maskImage = mask.cropped(to: whole)
        return (b.outputImage ?? i).cropped(to: whole)
    }

    // MARK: Words
    /// A caption: white words on a soft dark band near the bottom, out of the way of a title placed there.
    private func caption(_ t: String, _ size: CGSize, above floor: CGFloat?) -> CIImage? {
        let key = "\(t)|\(size.width)x\(size.height)|\(floor ?? -1)"
        if let s = lock.withLock({ said }), s.key == key { return s.image }
        let h = min(size.width, size.height), text = NSMutableParagraphStyle(); text.alignment = .center
        let a: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: h * 0.05, weight: .semibold), .paragraphStyle: text, .foregroundColor: UIColor.white]
        let inner = (t as NSString).boundingRect(with: CGSize(width: size.width * 0.86, height: size.height * 0.3), options: [.usesLineFragmentOrigin], attributes: a, context: nil).integral
        let pad = h * 0.02, box = CGSize(width: inner.width + pad * 2.4, height: inner.height + pad * 1.4), f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = false
        let picture = UIGraphicsImageRenderer(size: box, format: f).image { _ in
            UIColor.black.withAlphaComponent(0.6).setFill(); UIBezierPath(roundedRect: CGRect(origin: .zero, size: box), cornerRadius: pad).fill()
            (t as NSString).draw(with: CGRect(x: pad * 1.2, y: pad * 0.7, width: inner.width, height: inner.height), options: .usesLineFragmentOrigin, attributes: a, context: nil)
        }
        guard let cg = picture.cgImage else { return nil }
        let y = floor ?? size.height * 0.06
        let i = CIImage(cgImage: cg).transformed(by: .init(translationX: ((size.width - box.width) / 2).rounded(), y: y.rounded()))
        lock.withLock { said = (key, i) }; return i
    }
    private func words(_ c: VideoWork.Change, _ size: CGSize) -> CIImage? {
        let t = c.words.trimmingCharacters(in: .whitespacesAndNewlines); guard !t.isEmpty else { return nil }
        let key = "\(t)|\(c.style)|\(c.place)|\(size.width)x\(size.height)"
        if let l = lock.withLock({ label }), l.key == key { return l.image }
        let h = min(size.width, size.height), boxed = c.style == .label, text = NSMutableParagraphStyle(); text.alignment = .center
        let font: UIFont = switch c.style {
        case .clean: .systemFont(ofSize: h * 0.07, weight: .bold)
        case .label: .systemFont(ofSize: h * 0.055, weight: .semibold)
        case .serif: UIFont(descriptor: UIFontDescriptor.preferredFontDescriptor(withTextStyle: .title1).withDesign(.serif)?.withSymbolicTraits(.traitBold) ?? .preferredFontDescriptor(withTextStyle: .title1), size: h * 0.075)
        }
        var a: [NSAttributedString.Key: Any] = [.font: font, .paragraphStyle: text, .foregroundColor: boxed ? UIColor(white: 0.08, alpha: 1) : UIColor.white]
        if !boxed { let s = NSShadow(); s.shadowColor = UIColor.black.withAlphaComponent(0.55); s.shadowBlurRadius = h * 0.012; s.shadowOffset = CGSize(width: 0, height: h * 0.003); a[.shadow] = s }
        let inner = (t as NSString).boundingRect(with: CGSize(width: size.width * 0.84, height: size.height * 0.5), options: [.usesLineFragmentOrigin], attributes: a, context: nil).integral
        let pad = h * (boxed ? 0.028 : 0.02), box = CGSize(width: inner.width + pad * 2, height: inner.height + pad * 2), f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = false
        let picture = UIGraphicsImageRenderer(size: box, format: f).image { _ in
            if boxed { UIColor.white.withAlphaComponent(0.94).setFill(); UIBezierPath(roundedRect: CGRect(origin: .zero, size: box), cornerRadius: pad).fill() }
            (t as NSString).draw(with: CGRect(x: pad, y: pad, width: inner.width, height: inner.height), options: .usesLineFragmentOrigin, attributes: a, context: nil)
        }
        guard let cg = picture.cgImage else { return nil }
        let margin = size.height * 0.07, y: CGFloat = switch c.place { case .top: size.height - box.height - margin; case .middle: (size.height - box.height) / 2; case .bottom: margin }
        let i = CIImage(cgImage: cg).transformed(by: .init(translationX: ((size.width - box.width) / 2).rounded(), y: y.rounded()))
        lock.withLock { label = (key, i) }; return i
    }
}
