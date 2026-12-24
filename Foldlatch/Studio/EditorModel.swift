import Vision
import SwiftUI

@MainActor @Observable final class EditorModel {
    enum Tool: String, CaseIterable, Identifiable {
        case adjust, looks, crop, hide, mend, mark, area, curve, colours
        var id: Self { self }
        var title: String { switch self { case .adjust: "Adjust"; case .looks: "Looks"; case .crop: "Crop"; case .hide: "Hide"; case .mend: "Repair"; case .mark: "Draw"; case .area: "Area"; case .curve: "Curves"; case .colours: "Colours" } }
        var icon: String { switch self { case .adjust: "slider.horizontal.3"; case .looks: "camera.filters"; case .crop: "crop.rotate"; case .hide: "eye.slash"; case .mend: "bandage"; case .mark: "pencil.tip"; case .area: "circle.dotted.circle"; case .curve: "point.topleft.down.to.point.bottomright.curvepath"; case .colours: "paintpalette" } }
    }
    enum Pen: String, CaseIterable, Identifiable { case pen, highlighter, arrow, text; var id: Self { self }; var icon: String { switch self { case .pen: "pencil.tip"; case .highlighter: "highlighter"; case .arrow: "arrow.up.right"; case .text: "textformat" } } }

    var edit = PhotoEdit() { didSet { if edit != oldValue { refresh() } } }
    var tool = Tool.adjust { didSet { if (tool == .crop) != (oldValue == .crop) { refresh() } } }
    var comparing = false { didSet { refresh() } }
    var pen = Pen.pen
    var ink: UInt32 = 0xFF5A4A
    var width = 0.008
    var brush = 0.035
    var area: UUID?
    var ratio: Double?
    private(set) var image: CGImage?
    /// How much of the picture sits at each brightness, dark to light, as shares of the tallest bar. Clipping shows at the ends.
    private(set) var histogram: [Float] = []
    private(set) var size = CGSize(width: 3, height: 4)
    private(set) var looks: [Look: CGImage] = [:]
    private(set) var found: [MediaTools.Private: [CGRect]]?
    private(set) var looking = false
    private(set) var undos: [PhotoEdit] = []
    private(set) var redos: [PhotoEdit] = []
    @ObservationIgnored private var settled = PhotoEdit()
    @ObservationIgnored private var small: PhotoRenderer?
    @ObservationIgnored private var data: Data?
    @ObservationIgnored private var stale = false
    @ObservationIgnored private var drawing = false

    var ready: Bool { small != nil }
    var changed: Bool { edit != PhotoEdit() }

    func load(_ d: Data, starting e: PhotoEdit = .init()) async throws {
        guard let r = await MediaTools.work({ MediaTools.downsample(d, max: 1800).map(PhotoRenderer.init) }) else { throw VaultError.unsupported }
        data = d; small = r; size = r.size; settled = e; edit = e; refresh()
        guard let mini = await MediaTools.work({ MediaTools.downsample(d, max: 180).map(PhotoRenderer.init) }) else { return }
        looks = await MediaTools.work { Dictionary(uniqueKeysWithValues: Look.allCases.compactMap { l in var e = PhotoEdit(); e.look = l; return mini.picture(e).map { (l, $0) } }) }
    }
    /// Draws the newest state and skips any it has no time for, so a slider never lags behind the finger.
    private func refresh() {
        stale = true; guard !drawing, let small else { return }; drawing = true
        Task {
            while stale { stale = false; let e = edit, s: PhotoRenderer.Stage = comparing ? .original : tool == .crop ? .uncropped : .finished; if let i = await MediaTools.work({ small.picture(e, s) }) { image = i; if s == .finished { histogram = await MediaTools.work({ Self.histogram(i) }) } } }
            drawing = false
        }
    }
    /// Levels a tilted horizon or building edge, found on the phone. False when nothing clear was found.
    func level() async -> Bool {
        guard let small else { return false }
        var e = PhotoEdit(); e.shape.turns = edit.shape.turns; e.shape.flip = edit.shape.flip
        guard let a = await MediaTools.work({ small.picture(e, max: 1024).flatMap(Self.horizon) }) else { return false }
        edit.shape.straighten = max(-45, min(45, -a)); commit(); return true
    }
    nonisolated static func horizon(_ i: CGImage) -> Double? {
        let r = VNDetectHorizonRequest(); try? VNImageRequestHandler(cgImage: i).perform([r])
        guard let o = r.results?.first else { return nil }; let d = Double(o.angle) * 180 / .pi; return abs(d) < 0.15 || abs(d) > 45 ? nil : d
    }
    nonisolated static func histogram(_ i: CGImage, bins: Int = 64) -> [Float] {
        let w = 160, h = max(1, Int(Double(w) * Double(i.height) / Double(max(i.width, 1))))
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue), let p = c.data else { return [] }
        c.interpolationQuality = .low; c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
        let px = p.bindMemory(to: UInt8.self, capacity: w * h * 4); var out = [Float](repeating: 0, count: bins)
        let scale: Float = Float(bins) / 256
        for k in 0..<(w * h) {
            let r: Float = Float(px[k * 4]), g: Float = Float(px[k * 4 + 1]), b: Float = Float(px[k * 4 + 2])
            let light: Float = 0.2126 * r + 0.7152 * g + 0.0722 * b // how bright it looks, not the plain average
            out[min(bins - 1, Int(light * scale))] += 1
        }
        let top = max(out.max() ?? 1, 1); return out.map { $0 / top }
    }
    /// Marks the end of one change, such as letting go of a slider.
    func commit() { guard edit != settled else { return }; undos.append(settled); if undos.count > 100 { undos.removeFirst() }; redos = []; settled = edit }
    func undo() { guard let e = undos.popLast() else { return }; redos.append(settled); settled = e; edit = e; Haptic.tap() }
    func redo() { guard let e = redos.popLast() else { return }; undos.append(settled); settled = e; edit = e; Haptic.tap() }
    func reset() { edit = .init(); area = nil; commit() }

    func auto() { guard let small else { return }; Task { let a = await MediaTools.work { small.auto() }; for k in Adjust.allCases { edit[k] = a[k] ?? 0 }; commit(); Haptic.crease() } }
    func mend(_ p: CGPoint) { guard let small else { return }; let e = edit, r = brush; Task { let s = await MediaTools.work { small.spot(at: p, radius: r, after: e) }; edit.spots.append(s); commit(); Haptic.tap() } }
    func look() {
        guard found == nil, !looking, let small else { return }; looking = true
        Task { found = await MediaTools.work { small.picture(.init(), .original).map(MediaTools.details) ?? [:] }; looking = false }
    }
    func hide(_ k: MediaTools.Private) {
        if !k.boxes { edit.veil.toggle(); commit(); Haptic.crease(); return }
        let all = found?[k] ?? [], have = edit.marks.filter { $0.kind == .cover }.map(\.box)
        for r in all where !have.contains(where: { $0.contains(r.insetBy(dx: 0.001, dy: 0.001)) }) { edit.marks.append(.init(kind: .cover, points: [r.origin, CGPoint(x: r.maxX, y: r.maxY)])) }
        commit(); Haptic.crease()
    }
    /// The whole picture at full size.
    func finish() async throws -> (Data, String) {
        guard let data else { throw VaultError.unsupported }; let e = edit
        guard let f = await MediaTools.work({ PhotoRenderer(data: data)?.file(e) }) else { throw VaultError.unsupported }; return f
    }
}
