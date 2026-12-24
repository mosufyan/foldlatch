import UIKit

/// The same numbers every time for the same seed, so a scene looks the same on screen and when saved.
struct SceneDice {
    var s: UInt64
    init(_ seed: UInt64) { s = seed == 0 ? 0x9E3779B97F4A7C15 : seed }
    mutating func next() -> Double { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return Double(s % 1_000_000) / 1_000_000 }
    mutating func range(_ a: Double, _ b: Double) -> CGFloat { CGFloat(a + (b - a) * next()) }
}

extension Collage {
    /// Photos set into a real-looking scene, rather than cut into a grid.
    enum Scene: String, CaseIterable, Identifiable, Sendable {
        case table, scrapbook, cork, film, gallery
        var id: Self { self }
        var title: String { switch self { case .table: "Polaroids"; case .scrapbook: "Scrapbook"; case .cork: "Corkboard"; case .film: "Film"; case .gallery: "Gallery" } }
    }
    /// Where one photo's card lies: its middle and size on the sheet, its tilt, and the photo's window inside the card.
    struct Spot: Sendable { var center: CGPoint; var size: CGSize; var angle: CGFloat; var window: CGRect; var strip = 0 }
    private func aspect(_ k: Int) -> Double { let i = order[k]; return aspects.indices.contains(i) ? aspects[i] : 1 }
    private func dice(_ scene: Scene) -> SceneDice { SceneDice(seed &* 0x2545F4914F6CDD1D &+ UInt64(Scene.allCases.firstIndex(of: scene)! + 1) &* 0x9E3779B97F4A7C15) }
    private func hand(_ size: CGFloat) -> UIFont { UIFont(name: "Noteworthy-Bold", size: size) ?? .systemFont(ofSize: size, weight: .semibold) }

    func spots(_ s: CGSize) -> [Spot] {
        guard let scene else { return [] }
        let n = order.count, u = min(s.width, s.height); var r = dice(scene)
        switch scene {
        case .film: return film(s).spots
        case .gallery:
            let inner = CGRect(x: s.width * 0.1, y: s.height * 0.09, width: s.width * 0.8, height: s.height * (caption.isEmpty ? 0.8 : 0.74)); var cells: [Int: CGRect] = [:]; cut.cells(inner, u * 0.05, &cells)
            return (0..<n).map { k in
                let c = cells[k] ?? .zero, m = min(c.width, c.height), edge = m * 0.055 + m * 0.09
                return Spot(center: CGPoint(x: c.midX, y: c.midY), size: c.size, angle: 0, window: CGRect(x: edge, y: edge, width: c.width - edge * 2, height: c.height - edge * 2))
            }
        default:
            let room = scene == .scrapbook && !caption.isEmpty ? u * 0.14 : 0, area = CGRect(x: u * 0.07, y: u * 0.07, width: s.width - u * 0.14, height: s.height - u * 0.14 - room)
            var best = (c: 1, rows: n, side: CGFloat(0))
            for c in 1...max(1, n) { let rows = (n + c - 1) / c, side = min(area.width / CGFloat(c), area.height / CGFloat(rows)); if side > best.side { best = (c, rows, side) } }
            let cw = area.width / CGFloat(best.c), ch = area.height / CGFloat(best.rows)
            let grow: CGFloat = switch scene { case .table: 1.04; case .scrapbook: 0.9; default: 0.86 }, tilt: Double = switch scene { case .table: 9; case .scrapbook: 5; default: 4 }
            return (0..<n).map { k in
                let row = k / best.c, col = k % best.c, inRow = row == best.rows - 1 ? n - best.c * (best.rows - 1) : best.c
                let x = area.minX + (CGFloat(col) + 0.5 + CGFloat(best.c - inRow) / 2) * cw + r.range(-0.09, 0.09) * cw, y = area.minY + (CGFloat(row) + 0.5) * ch + r.range(-0.08, 0.08) * ch
                let base = min(cw, ch) * grow, a: CGFloat = scene == .table ? 0.83 : CGFloat(min(1.5, max(0.67, aspect(k))))
                let size = a >= 1 ? CGSize(width: base, height: base / a) : CGSize(width: base * a, height: base)
                let window: CGRect
                if scene == .table { let side = size.width * 0.07; window = CGRect(x: side, y: side, width: size.width - side * 2, height: size.width - side * 2) }
                else { let b = min(size.width, size.height) * (scene == .cork ? 0.05 : 0.035); window = CGRect(x: b, y: b, width: size.width - b * 2, height: size.height - b * 2) }
                return Spot(center: CGPoint(x: x, y: y), size: size, angle: r.range(-tilt, tilt) * .pi / 180, window: window)
            }
        }
    }

    /// One or two strips of 35mm film, with a frame for each photo.
    private func film(_ s: CGSize) -> (strips: [(center: CGPoint, length: CGFloat, width: CGFloat, angle: CGFloat)], spots: [Spot]) {
        let n = order.count, tall = s.height >= s.width, two = n > 5, counts = two ? [(n + 1) / 2, n / 2] : [n]
        let across = tall ? s.width : s.height, along = tall ? s.height : s.width, w = across * (two ? 0.36 : 0.46), length = along * 1.25
        var r = dice(.film), strips: [(center: CGPoint, length: CGFloat, width: CGFloat, angle: CGFloat)] = [], spots: [Spot] = []
        for (i, count) in counts.enumerated() {
            let pos: CGFloat = two ? (i == 0 ? 0.29 : 0.71) : 0.5, c = tall ? CGPoint(x: s.width * pos, y: s.height / 2 + (two ? (i == 0 ? -1 : 1) * s.height * 0.03 : 0)) : CGPoint(x: s.width / 2 + (two ? (i == 0 ? -1 : 1) * s.width * 0.03 : 0), y: s.height * pos)
            let angle = r.range(-4, 4) * .pi / 180; strips.append((c, length, w, angle))
            let fw = w * 0.74, slot = min(along * 0.92 / CGFloat(max(count, 1)), fw * 0.78), fh = slot * 0.9
            for j in 0..<count {
                let offset = (CGFloat(j) - CGFloat(count - 1) / 2) * slot
                let local = tall ? CGPoint(x: 0, y: offset) : CGPoint(x: offset, y: 0), rot = local.applying(CGAffineTransform(rotationAngle: angle))
                let size = tall ? CGSize(width: fw, height: fh) : CGSize(width: fh, height: fw)
                spots.append(Spot(center: CGPoint(x: c.x + rot.x, y: c.y + rot.y), size: size, angle: angle, window: CGRect(origin: .zero, size: size), strip: i))
            }
        }
        return (strips, spots)
    }

    /// The finished scene. Photos come one at a time, so ten large ones never sit in memory together.
    func scenePicture(_ long: CGFloat, photo: (Int, CGFloat) -> CGImage?) -> CGImage? {
        guard let scene else { return nil }
        let s = size(long), u = min(s.width, s.height); guard let g = CGContext(data: nil, width: Int(s.width), height: Int(s.height), bitsPerComponent: 8, bytesPerRow: 0, space: PhotoRenderer.wide, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        g.interpolationQuality = .high; g.translateBy(x: 0, y: s.height); g.scaleBy(x: 1, y: -1)
        UIGraphicsPushContext(g); defer { UIGraphicsPopContext() }
        var r = dice(scene); backdrop(scene, g, s, &r)
        let spots = spots(s)
        if scene == .film { for st in film(s).strips { strip(g, st, u) } }
        if scene == .gallery { for sp in spots { glow(g, sp) } }
        for (k, sp) in spots.enumerated() {
            let ok: Bool = autoreleasepool {
                let f = frames[order[k]]; guard let p = photo(order[k], max(sp.window.width, sp.window.height) * max(1, f.zoom) * 1.6) else { return false }
                card(scene, g, sp, p, f, u, k, &r); return true
            }
            if !ok { return nil }
        }
        words(scene, g, s, spots, &r)
        return g.makeImage()
    }

    // MARK: Backdrops
    private func backdrop(_ scene: Scene, _ g: CGContext, _ s: CGSize, _ r: inout SceneDice) {
        let all = CGRect(origin: .zero, size: s), u = min(s.width, s.height)
        func fill(_ c: UIColor, _ rect: CGRect = all) { g.setFillColor(c.cgColor); g.fill(rect) }
        func specks(_ count: Int, _ colors: [UIColor], _ size: ClosedRange<Double>, in rect: CGRect = all) { for _ in 0..<count { let d = r.range(size.lowerBound, size.upperBound) * u; g.setFillColor(colors[Int(r.next() * Double(colors.count)) % colors.count].cgColor); g.fillEllipse(in: CGRect(x: rect.minX + r.next() * rect.width, y: rect.minY + r.next() * rect.height, width: d, height: d)) } }
        func shade(_ inner: UIColor, _ outer: UIColor, _ rect: CGRect = all) { let sp = CGColorSpaceCreateDeviceRGB(); guard let gr = CGGradient(colorsSpace: sp, colors: [inner.cgColor, outer.cgColor] as CFArray, locations: [0, 1]) else { return }; g.saveGState(); g.clip(to: rect); g.drawRadialGradient(gr, startCenter: CGPoint(x: rect.midX, y: rect.midY), startRadius: 0, endCenter: CGPoint(x: rect.midX, y: rect.midY), endRadius: hypot(rect.width, rect.height) / 2, options: [.drawsAfterEndLocation]); g.restoreGState() }
        let area = Double(s.width * s.height) / Double(u * u)
        switch scene {
        case .table:
            let count = max(4, Int(s.height / (u * 0.2))), h = s.height / CGFloat(count)
            for i in 0..<count {
                let band = CGRect(x: 0, y: CGFloat(i) * h, width: s.width, height: h); fill(UIColor(hue: r.range(0.065, 0.085), saturation: r.range(0.42, 0.55), brightness: r.range(0.44, 0.54), alpha: 1), band)
                for _ in 0..<38 {
                    let y = band.minY + r.next() * h, amp = r.range(0.002, 0.012) * u, p = UIBezierPath(); p.move(to: CGPoint(x: 0, y: y))
                    var x: CGFloat = 0; while x < s.width { let step = r.range(0.08, 0.2) * u; p.addQuadCurve(to: CGPoint(x: x + step, y: y + r.range(-1, 1) * amp), controlPoint: CGPoint(x: x + step / 2, y: y + r.range(-1.5, 1.5) * amp)); x += step }
                    g.setStrokeColor(UIColor(hue: 0.06, saturation: 0.6, brightness: r.range(0.18, 0.32), alpha: r.range(0.08, 0.22)).cgColor); g.setLineWidth(r.range(0.0008, 0.003) * u); g.addPath(p.cgPath); g.strokePath()
                }
                g.setFillColor(UIColor(white: 0, alpha: 0.45).cgColor); g.fill(CGRect(x: 0, y: band.minY, width: s.width, height: max(1, u * 0.0025)))
                g.setFillColor(UIColor(white: 1, alpha: 0.08).cgColor); g.fill(CGRect(x: 0, y: band.minY + u * 0.0025, width: s.width, height: max(1, u * 0.002)))
            }
            shade(UIColor(white: 1, alpha: 0.1), UIColor(white: 0, alpha: 0.45))
        case .scrapbook:
            fill(UIColor(red: 0.94, green: 0.9, blue: 0.82, alpha: 1)); specks(Int(area * 2600), [UIColor(red: 0.45, green: 0.35, blue: 0.22, alpha: 0.12), UIColor(white: 1, alpha: 0.35)], 0.001...0.003)
            for _ in 0..<Int(area * 260) { let x = r.next() * s.width, y = r.next() * s.height, a = r.range(0, .pi * 2), l = r.range(0.004, 0.014) * u; g.setStrokeColor(UIColor(red: 0.5, green: 0.4, blue: 0.28, alpha: 0.1).cgColor); g.setLineWidth(u * 0.0008); g.move(to: CGPoint(x: x, y: y)); g.addLine(to: CGPoint(x: x + cos(a) * l, y: y + sin(a) * l)); g.strokePath() }
            shade(UIColor(white: 1, alpha: 0), UIColor(red: 0.45, green: 0.32, blue: 0.15, alpha: 0.22))
        case .cork:
            let frame = u * 0.035, board = all.insetBy(dx: frame, dy: frame)
            fill(UIColor(red: 0.6, green: 0.42, blue: 0.24, alpha: 1)); for _ in 0..<60 { let y = r.next() * s.height; g.setFillColor(UIColor(red: 0.42, green: 0.27, blue: 0.13, alpha: 0.18).cgColor); g.fill(CGRect(x: 0, y: y, width: s.width, height: u * 0.002)) }
            fill(UIColor(red: 0.72, green: 0.54, blue: 0.35, alpha: 1), board)
            specks(Int(area * 9000), [UIColor(red: 0.47, green: 0.31, blue: 0.17, alpha: 0.55), UIColor(red: 0.85, green: 0.68, blue: 0.47, alpha: 0.6), UIColor(red: 0.36, green: 0.22, blue: 0.11, alpha: 0.5)], 0.0015...0.0045, in: board)
            g.saveGState(); g.clip(to: board); g.setShadow(offset: CGSize(width: 0, height: -u * 0.004), blur: u * 0.02, color: UIColor(white: 0, alpha: 0.6).cgColor); g.setStrokeColor(UIColor.black.cgColor); g.setLineWidth(u * 0.02); g.stroke(board.insetBy(dx: -u * 0.01, dy: -u * 0.01)); g.restoreGState()
            shade(UIColor(white: 1, alpha: 0.06), UIColor(white: 0, alpha: 0.25), board)
        case .film:
            fill(UIColor(red: 0.075, green: 0.075, blue: 0.09, alpha: 1)); specks(Int(area * 1500), [UIColor(white: 1, alpha: 0.03)], 0.001...0.003); shade(UIColor(white: 1, alpha: 0.09), UIColor(white: 0, alpha: 0.35))
        case .gallery:
            let sp = CGColorSpaceCreateDeviceRGB()
            if let gr = CGGradient(colorsSpace: sp, colors: [UIColor(red: 0.93, green: 0.91, blue: 0.87, alpha: 1).cgColor, UIColor(red: 0.84, green: 0.8, blue: 0.74, alpha: 1).cgColor] as CFArray, locations: [0, 1]) { g.drawLinearGradient(gr, start: .zero, end: CGPoint(x: 0, y: s.height), options: []) }
            specks(Int(area * 2000), [UIColor(white: 0, alpha: 0.025), UIColor(white: 1, alpha: 0.05)], 0.001...0.004)
        }
    }
    private func glow(_ g: CGContext, _ sp: Spot) {
        let sp2 = CGColorSpaceCreateDeviceRGB(), c = CGPoint(x: sp.center.x, y: sp.center.y - sp.size.height * 0.45)
        guard let gr = CGGradient(colorsSpace: sp2, colors: [UIColor(red: 1, green: 0.97, blue: 0.9, alpha: 0.55).cgColor, UIColor(white: 1, alpha: 0).cgColor] as CFArray, locations: [0, 1]) else { return }
        g.drawRadialGradient(gr, startCenter: c, startRadius: 0, endCenter: c, endRadius: max(sp.size.width, sp.size.height) * 0.85, options: [])
    }
    private func strip(_ g: CGContext, _ st: (center: CGPoint, length: CGFloat, width: CGFloat, angle: CGFloat), _ u: CGFloat) {
        g.saveGState(); g.translateBy(x: st.center.x, y: st.center.y); g.rotate(by: st.angle)
        let tall = true, l = st.length, w = st.width
        // The strip always runs along its own length; a wide sheet turns it on its side.
        let flat = g.ctm.a.magnitude > 0 && st.length > 0 && false; _ = flat; _ = tall
        let body = CGRect(x: -w / 2, y: -l / 2, width: w, height: l)
        g.setShadow(offset: CGSize(width: 0, height: -u * 0.006), blur: u * 0.03, color: UIColor(white: 0, alpha: 0.7).cgColor)
        g.setFillColor(UIColor(red: 0.1, green: 0.085, blue: 0.07, alpha: 1).cgColor); g.fill(body); g.setShadow(offset: .zero, blur: 0, color: nil)
        let hole = CGSize(width: w * 0.055, height: w * 0.075), gap = hole.height * 1.9, inset = w * 0.045
        var y = -l / 2 + gap / 2
        while y < l / 2 { for x in [-w / 2 + inset, w / 2 - inset - hole.width] { g.setFillColor(UIColor(red: 0.075, green: 0.075, blue: 0.09, alpha: 1).cgColor); g.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: hole.width, height: hole.height), cornerWidth: hole.width * 0.25, cornerHeight: hole.width * 0.25, transform: nil)); g.fillPath() }; y += gap }
        let label = (caption.isEmpty ? "FOLDLATCH 400" : caption.uppercased()) as NSString, font = UIFont.monospacedSystemFont(ofSize: w * 0.032, weight: .semibold)
        g.saveGState(); g.translateBy(x: w / 2 - inset * 0.45, y: -l * 0.3); g.rotate(by: .pi / 2)
        label.draw(at: CGPoint(x: 0, y: -font.lineHeight / 2), withAttributes: [.font: font, .foregroundColor: UIColor(red: 0.95, green: 0.55, blue: 0.2, alpha: 0.85), .kern: w * 0.01]); g.restoreGState()
        g.restoreGState()
    }

    // MARK: Cards
    private func card(_ scene: Scene, _ g: CGContext, _ sp: Spot, _ p: CGImage, _ f: Frame, _ u: CGFloat, _ k: Int, _ r: inout SceneDice) {
        g.saveGState(); g.translateBy(x: sp.center.x, y: sp.center.y); g.rotate(by: sp.angle)
        let box = CGRect(x: -sp.size.width / 2, y: -sp.size.height / 2, width: sp.size.width, height: sp.size.height), win = sp.window.offsetBy(dx: box.minX, dy: box.minY)
        let m = min(box.width, box.height)
        switch scene {
        case .film: break
        case .gallery:
            let woods: [UIColor] = [UIColor(white: 0.1, alpha: 1), UIColor(red: 0.62, green: 0.45, blue: 0.27, alpha: 1), UIColor(white: 0.97, alpha: 1)], wood = woods[k % woods.count], edge = m * 0.055
            g.setShadow(offset: CGSize(width: 0, height: -u * 0.012), blur: u * 0.035, color: UIColor(white: 0, alpha: 0.45).cgColor); g.setFillColor(wood.cgColor); g.fill(box); g.setShadow(offset: .zero, blur: 0, color: nil)
            g.setStrokeColor(UIColor(white: 1, alpha: 0.18).cgColor); g.setLineWidth(max(1, edge * 0.12)); g.stroke(box.insetBy(dx: edge * 0.1, dy: edge * 0.1))
            let mat = box.insetBy(dx: edge, dy: edge); g.setFillColor(UIColor(red: 0.97, green: 0.96, blue: 0.93, alpha: 1).cgColor); g.fill(mat)
            g.setStrokeColor(UIColor(white: 0, alpha: 0.25).cgColor); g.setLineWidth(max(1, edge * 0.15)); g.stroke(mat)
        default:
            let paper = scene == .table ? UIColor(red: 0.985, green: 0.98, blue: 0.965, alpha: 1) : .white
            g.setShadow(offset: CGSize(width: 0, height: -u * (scene == .table ? 0.01 : 0.006)), blur: u * (scene == .table ? 0.03 : 0.018), color: UIColor(white: 0, alpha: scene == .table ? 0.5 : 0.35).cgColor)
            g.setFillColor(paper.cgColor); g.fill(box); g.setShadow(offset: .zero, blur: 0, color: nil)
        }
        // The photo itself, filling its window.
        g.saveGState(); g.clip(to: win); let place = Collage.place(CGSize(width: p.width, height: p.height), in: win, f); g.translateBy(x: place.minX, y: place.maxY); g.scaleBy(x: 1, y: -1); g.draw(p, in: CGRect(origin: .zero, size: place.size)); g.restoreGState()
        if scene == .film { g.setStrokeColor(UIColor(white: 0, alpha: 0.6).cgColor); g.setLineWidth(max(1, m * 0.012)); g.stroke(win) }
        else {
            // A faint sheen and edge, as a print has.
            let sp2 = CGColorSpaceCreateDeviceRGB()
            if let gr = CGGradient(colorsSpace: sp2, colors: [UIColor(white: 1, alpha: 0.1).cgColor, UIColor(white: 1, alpha: 0).cgColor] as CFArray, locations: [0, 1]) { g.saveGState(); g.clip(to: win); g.drawLinearGradient(gr, start: CGPoint(x: win.minX, y: win.minY), end: CGPoint(x: win.midX, y: win.midY), options: []); g.restoreGState() }
            g.setStrokeColor(UIColor(white: 0, alpha: 0.12).cgColor); g.setLineWidth(max(1, m * 0.003)); g.stroke(win)
        }
        switch scene {
        case .scrapbook:
            let tones: [UIColor] = [UIColor(red: 0.95, green: 0.55, blue: 0.48, alpha: 0.78), UIColor(red: 0.55, green: 0.75, blue: 0.62, alpha: 0.78), UIColor(red: 0.95, green: 0.8, blue: 0.4, alpha: 0.78), UIColor(red: 0.5, green: 0.72, blue: 0.82, alpha: 0.78)]
            let tone = tones[k % tones.count]
            if k % 2 == 0 { tape(g, CGPoint(x: r.range(-0.08, 0.08) * box.width, y: box.minY), box.width * 0.42, u * 0.05, r.range(-6, 6) * .pi / 180, tone, &r) }
            else { tape(g, CGPoint(x: box.minX + box.width * 0.06, y: box.minY + box.height * 0.05), box.width * 0.3, u * 0.045, -.pi / 4.2, tone, &r); tape(g, CGPoint(x: box.maxX - box.width * 0.06, y: box.maxY - box.height * 0.05), box.width * 0.3, u * 0.045, -.pi / 4.2, tone, &r) }
        case .cork: pin(g, CGPoint(x: 0, y: box.minY + box.height * 0.045), u, k)
        case .table where k == order.count - 1 && !caption.isEmpty:
            let band = CGRect(x: box.minX, y: win.maxY, width: box.width, height: box.maxY - win.maxY), font = hand(band.height * 0.36), t = caption as NSString, at: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor(red: 0.17, green: 0.18, blue: 0.36, alpha: 0.92)]
            let z = t.size(withAttributes: at), k2 = min(1, band.width * 0.86 / max(z.width, 1)); g.saveGState(); g.translateBy(x: band.midX, y: band.midY); g.scaleBy(x: k2, y: k2); g.rotate(by: -0.02); t.draw(at: CGPoint(x: -z.width / 2, y: -z.height / 2), withAttributes: at); g.restoreGState()
        default: break
        }
        g.restoreGState()
    }
    private func tape(_ g: CGContext, _ c: CGPoint, _ w: CGFloat, _ h: CGFloat, _ a: CGFloat, _ tone: UIColor, _ r: inout SceneDice) {
        g.saveGState(); g.translateBy(x: c.x, y: c.y); g.rotate(by: a)
        let p = CGMutablePath(), teeth = 5, step = h / CGFloat(teeth); p.move(to: CGPoint(x: -w / 2, y: -h / 2)); p.addLine(to: CGPoint(x: w / 2, y: -h / 2))
        for i in 1...teeth { p.addLine(to: CGPoint(x: w / 2 - (i % 2 == 1 ? r.range(0.012, 0.03) * w : 0), y: -h / 2 + step * CGFloat(i))) }
        p.addLine(to: CGPoint(x: -w / 2, y: h / 2)); for i in stride(from: teeth - 1, through: 0, by: -1) { p.addLine(to: CGPoint(x: -w / 2 + (i % 2 == 1 ? r.range(0.012, 0.03) * w : 0), y: -h / 2 + step * CGFloat(i))) }
        p.closeSubpath(); g.setShadow(offset: CGSize(width: 0, height: -h * 0.06), blur: h * 0.2, color: UIColor(white: 0, alpha: 0.18).cgColor); g.setFillColor(tone.cgColor); g.addPath(p); g.fillPath(); g.setShadow(offset: .zero, blur: 0, color: nil)
        g.saveGState(); g.addPath(p); g.clip(); g.setStrokeColor(UIColor(white: 1, alpha: 0.22).cgColor); g.setLineWidth(h * 0.09); var x = -w / 2; while x < w / 2 { g.move(to: CGPoint(x: x, y: -h / 2)); g.addLine(to: CGPoint(x: x + h, y: h / 2)); x += h * 0.45 }; g.strokePath(); g.restoreGState()
        g.restoreGState()
    }
    private func pin(_ g: CGContext, _ c: CGPoint, _ u: CGFloat, _ k: Int) {
        let tones: [UIColor] = [UIColor(red: 0.85, green: 0.22, blue: 0.2, alpha: 1), UIColor(red: 0.2, green: 0.45, blue: 0.85, alpha: 1), UIColor(red: 0.95, green: 0.75, blue: 0.15, alpha: 1), UIColor(red: 0.2, green: 0.65, blue: 0.4, alpha: 1)], tone = tones[k % tones.count], rad = u * 0.02
        g.setFillColor(UIColor(white: 0, alpha: 0.35).cgColor); g.fillEllipse(in: CGRect(x: c.x - rad * 0.6, y: c.y + rad * 0.5, width: rad * 2.2, height: rad * 1.3))
        let sp = CGColorSpaceCreateDeviceRGB(); var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0; tone.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        if let gr = CGGradient(colorsSpace: sp, colors: [UIColor(hue: h, saturation: s * 0.55, brightness: min(1, b * 1.25), alpha: 1).cgColor, tone.cgColor, UIColor(hue: h, saturation: s, brightness: b * 0.55, alpha: 1).cgColor] as CFArray, locations: [0, 0.45, 1]) {
            g.saveGState(); g.addEllipse(in: CGRect(x: c.x - rad, y: c.y - rad, width: rad * 2, height: rad * 2)); g.clip(); g.drawRadialGradient(gr, startCenter: CGPoint(x: c.x - rad * 0.35, y: c.y - rad * 0.35), startRadius: 0, endCenter: c, endRadius: rad * 1.1, options: [.drawsAfterEndLocation]); g.restoreGState()
        }
        g.setFillColor(UIColor(white: 1, alpha: 0.75).cgColor); g.fillEllipse(in: CGRect(x: c.x - rad * 0.55, y: c.y - rad * 0.6, width: rad * 0.45, height: rad * 0.35))
    }

    // MARK: Words
    private func words(_ scene: Scene, _ g: CGContext, _ s: CGSize, _ spots: [Spot], _ r: inout SceneDice) {
        guard !caption.isEmpty, scene != .table, scene != .film else { return }
        let u = min(s.width, s.height), t = caption as NSString
        switch scene {
        case .scrapbook:
            let at: [NSAttributedString.Key: Any] = [.font: hand(u * 0.068), .foregroundColor: UIColor(red: 0.2, green: 0.18, blue: 0.3, alpha: 0.9)], z = t.size(withAttributes: at), k = min(1, s.width * 0.86 / max(z.width, 1))
            g.saveGState(); g.translateBy(x: s.width / 2, y: s.height - u * 0.1); g.rotate(by: -0.03); g.scaleBy(x: k, y: k); t.draw(at: CGPoint(x: -z.width / 2, y: -z.height / 2), withAttributes: at); g.restoreGState()
        case .cork:
            let side = u * 0.28, c = CGPoint(x: s.width - u * 0.07 - side / 2, y: s.height - u * 0.07 - side / 2)
            g.saveGState(); g.translateBy(x: c.x, y: c.y); g.rotate(by: 0.06); let note = CGRect(x: -side / 2, y: -side / 2, width: side, height: side)
            g.setShadow(offset: CGSize(width: 0, height: -u * 0.006), blur: u * 0.02, color: UIColor(white: 0, alpha: 0.4).cgColor); g.setFillColor(UIColor(red: 0.98, green: 0.88, blue: 0.45, alpha: 1).cgColor); g.fill(note); g.setShadow(offset: .zero, blur: 0, color: nil)
            let para = NSMutableParagraphStyle(); para.alignment = .center
            let at: [NSAttributedString.Key: Any] = [.font: hand(side * 0.14), .foregroundColor: UIColor(red: 0.17, green: 0.18, blue: 0.36, alpha: 0.92), .paragraphStyle: para]
            let inner = note.insetBy(dx: side * 0.1, dy: side * 0.16), b = t.boundingRect(with: inner.size, options: [.usesLineFragmentOrigin], attributes: at, context: nil)
            t.draw(with: CGRect(x: inner.minX, y: inner.midY - b.height / 2, width: inner.width, height: b.height), options: [.usesLineFragmentOrigin], attributes: at, context: nil)
            g.restoreGState(); pin(g, CGPoint(x: c.x, y: c.y - side * 0.4), u, 0)
        case .gallery:
            let at: [NSAttributedString.Key: Any] = [.font: UIFont(descriptor: UIFontDescriptor.preferredFontDescriptor(withTextStyle: .body).withDesign(.serif) ?? .preferredFontDescriptor(withTextStyle: .body), size: u * 0.03), .foregroundColor: UIColor(white: 0.15, alpha: 1)]
            let z = t.size(withAttributes: at), w = min(s.width * 0.8, z.width + u * 0.06), plate = CGRect(x: (s.width - w) / 2, y: s.height - u * 0.11, width: w, height: z.height + u * 0.03)
            g.setShadow(offset: CGSize(width: 0, height: -u * 0.003), blur: u * 0.01, color: UIColor(white: 0, alpha: 0.25).cgColor); g.setFillColor(UIColor(white: 0.99, alpha: 1).cgColor); g.fill(plate); g.setShadow(offset: .zero, blur: 0, color: nil)
            let k = min(1, (w - u * 0.04) / max(z.width, 1)); g.saveGState(); g.translateBy(x: plate.midX, y: plate.midY); g.scaleBy(x: k, y: k); t.draw(at: CGPoint(x: -z.width / 2, y: -z.height / 2), withAttributes: at); g.restoreGState()
        default: break
        }
    }
}
