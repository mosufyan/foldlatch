import SwiftUI

/// The controls under the picture for whichever tool is chosen.
struct EditorPanel: View {
    @Bindable var m: EditorModel
    @State private var adjust = Adjust.exposure
    @State private var tilt = 0
    @State private var levelMissed = false
    @State private var line = Curves.Line.all
    @State private var hue = Hue.red
    @State private var part = 0
    var body: some View {
        VStack(spacing: 10) {
            switch m.tool {
            case .adjust: adjusting
            case .looks: looks
            case .crop: cropping
            case .hide: hiding
            case .mend: hint("Tap a mark, a spot or anything small you want gone.", "bandage"); StudioSlider(title: "Size", value: $m.brush, range: 0.01...0.12, plain: 0.035, shown: { "\(Int($0 * 1000))" }) {}
            case .mark: marking
            case .area: areas
            case .curve: curve
            case .colours: colours
            }
        }.padding(.horizontal, 16).padding(.vertical, 10).frame(maxWidth: .infinity).dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .alert("No clear horizon found", isPresented: $levelMissed) { Button("OK") {} } message: { Text("Use the Straighten slider instead.") }
    }
    private func hint(_ t: String, _ i: String) -> some View { Label(t, systemImage: i).font(.subheadline).foregroundStyle(.white.opacity(0.75)).frame(maxWidth: .infinity, minHeight: 34) }
    private func strip<C: View>(@ViewBuilder _ c: () -> C) -> some View { ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 8) { c() } }.scrollBounceBehavior(.basedOnSize, axes: .horizontal) }
    private func chip(_ t: String, on: Bool, _ a: @escaping () -> Void) -> some View { Button { a(); Haptic.select() } label: { Text(t).font(.subheadline.weight(.medium)).padding(.horizontal, 14).frame(minHeight: 36).background(on ? Color.studio : .white.opacity(0.14), in: .capsule).foregroundStyle(on ? .black : .white) }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : []) }

    @ViewBuilder private var adjusting: some View {
        strip {
            Button { m.auto() } label: { knob("wand.and.stars", "Auto", 0, on: false) }.buttonStyle(.plain).accessibilityLabel("Improve automatically")
            ForEach(Adjust.allCases) { a in Button { adjust = a; Haptic.select() } label: { knob(a.icon, a.title, m.edit[a], on: adjust == a) }.buttonStyle(.plain).accessibilityLabel(a.title).accessibilityValue("\(Int(m.edit[a] * 100))").accessibilityAddTraits(adjust == a ? .isSelected : []).accessibilityIdentifier("adjust-\(a.rawValue)") }
        }
        StudioSlider(title: adjust.title, value: $m.edit[adjust], range: adjust.range) { m.commit() }
        if !m.histogram.isEmpty { Histogram(bins: m.histogram).frame(height: 34).padding(.horizontal, 4) }
    }
    /// A dial that fills as far as the change goes, so what has been touched shows at a glance.
    private func knob(_ i: String, _ t: String, _ v: Double, on: Bool) -> some View {
        VStack(spacing: 5) {
            ZStack { Circle().stroke(.white.opacity(0.2), lineWidth: 2); Circle().trim(from: 0, to: abs(v)).stroke(Color.studio, style: .init(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(-90)).scaleEffect(x: v < 0 ? -1 : 1); if on, v != 0 { Text("\(Int((v * 100).rounded()))").font(.footnote.weight(.semibold)).monospacedDigit() } else { Image(systemName: i).font(.system(size: 17)) } }.frame(width: 46, height: 46)
            Text(t).font(.caption2).lineLimit(1).fixedSize()
        }.foregroundStyle(on ? .white : .white.opacity(0.65)).frame(minWidth: 62).padding(.vertical, 2)
    }
    @ViewBuilder private var looks: some View {
        strip { ForEach(Look.allCases) { l in
            Button { m.edit.look = l; m.edit.strength = 1; m.commit(); Haptic.select() } label: { VStack(spacing: 5) { Group { if let i = m.looks[l] { Image(decorative: i, scale: 1).resizable().scaledToFill() } else { Color.white.opacity(0.1) } }.frame(width: 60, height: 60).clipShape(FoldedSheet(fold: 12, radius: 8)).contentShape(.rect).overlay { if m.edit.look == l { FoldedSheet(fold: 12, radius: 8).stroke(Color.studio, lineWidth: 2.5) } }; Text(l.title).font(.caption2) } }.buttonStyle(.plain).accessibilityLabel(l.title).accessibilityAddTraits(m.edit.look == l ? .isSelected : []).accessibilityIdentifier("look-\(l.rawValue)")
        } }
        if m.edit.look != .none { StudioSlider(title: "Strength", value: $m.edit.strength, range: 0...1, plain: 1) { m.commit() } }
    }
    @ViewBuilder private var cropping: some View {
        HStack(spacing: 0) {
            Button("Turn", systemImage: "rotate.right") { m.edit.shape.turn(); m.commit(); Haptic.crease() }; Spacer(); Button("Mirror", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right") { m.edit.shape.mirror(); m.commit(); Haptic.crease() }; Spacer()
            Picker("Which way", selection: $tilt) { Text("Straighten").tag(0); Text("Up").tag(1); Text("Across").tag(2) }.pickerStyle(.segmented).frame(maxWidth: 250)
            Spacer(); Button("Level", systemImage: "level") { Task { if await m.level() { Haptic.crease() } else { Haptic.refuse(); levelMissed = true } } }.accessibilityIdentifier("crop-level")
            Spacer(); Button("Reset", systemImage: "arrow.counterclockwise") { m.edit.shape = .init(); m.ratio = nil; m.commit() }
        }.labelStyle(.iconOnly).buttonStyle(.plain).font(.title3)
        switch tilt {
        case 0: StudioSlider(title: "Straighten", value: $m.edit.shape.straighten, range: -45...45, shown: { String(format: "%.1f°", abs($0) < 0.05 ? 0 : $0) }) { m.commit() }
        case 1: StudioSlider(title: "Tilt up or down", value: $m.edit.shape.vertical, range: -1...1) { m.commit() }
        default: StudioSlider(title: "Tilt across", value: $m.edit.shape.horizontal, range: -1...1) { m.commit() }
        }
        strip { ForEach([("Free", nil), ("Original", 0), ("Square", 1), ("4:5", 0.8), ("5:4", 1.25), ("3:4", 0.75), ("4:3", 4 / 3), ("9:16", 9 / 16), ("16:9", 16 / 9), ("2:3", 2 / 3), ("3:2", 1.5)] as [(String, Double?)], id: \.0) { n, r in
            let c = m.edit.shape.canvas(m.size), v = r == 0 ? c.width / c.height : r; chip(n, on: m.ratio == v) { m.ratio = v; if let v { withAnimation(.snappy) { m.edit.shape.fit(v, m.size) }; m.commit() } }
        } }
    }
    @ViewBuilder private var hiding: some View {
        hint("Drag over anything private. What’s under a box is erased from the saved copy.", "eye.slash")
        strip {
            if m.looking { ProgressView().tint(.white); Text("Looking, on your phone only").font(.subheadline) }
            else if let f = m.found { if f.isEmpty { Text("Nothing found. Check the photo yourself too.").font(.subheadline) }; ForEach(MediaTools.Private.allCases) { k in if let n = f[k]?.count { chip(k.boxes ? "\(k.title) (\(n))" : k.title, on: !k.boxes && m.edit.veil) { m.hide(k) }.accessibilityIdentifier("hide-\(k.rawValue)") } } }
            else { chip("Find private details", on: true) { m.look() } }
        }.frame(minHeight: 40)
    }
    @ViewBuilder private var marking: some View {
        strip {
            ForEach(EditorModel.Pen.allCases) { p in Button { m.pen = p; Haptic.select() } label: { Image(systemName: p.icon).font(.title3).frame(width: 40, height: 36).background(m.pen == p ? .white.opacity(0.22) : .clear, in: .rect(cornerRadius: 10)) }.buttonStyle(.plain).accessibilityLabel(p.rawValue.capitalized).accessibilityAddTraits(m.pen == p ? .isSelected : []) }
            Divider().overlay(.white.opacity(0.3)).frame(height: 24)
            ForEach([(0xFF5A4A, "Coral"), (0xFFD23F, "Yellow"), (0x4ED08A, "Green"), (0x4AA8FF, "Blue"), (0xFFFFFF, "White"), (0x111111, "Black")] as [(UInt32, String)], id: \.0) { c, n in Button { m.ink = c; Haptic.select() } label: { Circle().fill(Color(uiColor: UIColor(hex: c))).frame(width: 24, height: 24).overlay { Circle().stroke(.white, lineWidth: m.ink == c ? 3 : 0.7) }.frame(minWidth: 34, minHeight: 40) }.buttonStyle(.plain).accessibilityLabel(n).accessibilityAddTraits(m.ink == c ? .isSelected : []) }
        }
        if m.pen == .text { hint("Tap where the words should go.", "hand.tap") }
        StudioSlider(title: "Thickness", value: $m.width, range: 0.002...0.03, plain: 0.008, shown: { "\(Int($0 * 1000))" }) {}
    }
    @ViewBuilder private var areas: some View {
        if let k = m.edit.areas.firstIndex(where: { $0.id == m.area }) {
            HStack { Picker("Change", selection: $part) { if !m.edit.areas[k].subject { Text("Size").tag(4) }; Text("Light").tag(0); Text("Contrast").tag(1); Text("Colour").tag(2); Text("Warmth").tag(3); Text("Blur").tag(5) }.pickerStyle(.segmented)
                Menu("Area", systemImage: "ellipsis.circle") { Button(m.edit.areas[k].subject ? (m.edit.areas[k].outside ? "Change the subject instead" : "Change the background instead") : (m.edit.areas[k].outside ? "Change inside instead" : "Change outside instead"), systemImage: "circle.righthalf.filled") { m.edit.areas[k].outside.toggle(); m.commit() }; Button("Add another", systemImage: "plus") { add() }; Button("Select the subject", systemImage: "person.and.background.dotted") { subject() }; ForEach(Array(m.edit.areas.enumerated()), id: \.element.id) { n, a in Button(a.subject ? (a.outside ? "Background" : "Subject") : "Area \(n + 1)") { m.area = a.id } }; Button("Remove this area", systemImage: "trash", role: .destructive) { m.edit.areas.remove(at: k); m.area = m.edit.areas.last?.id; m.commit() } }.labelStyle(.iconOnly).font(.title3) }
            let b = Binding<Area>(get: { m.edit.areas.indices.contains(k) ? m.edit.areas[k] : Area() }, set: { if m.edit.areas.indices.contains(k) { m.edit.areas[k] = $0 } })
            switch part { case 0: StudioSlider(title: "Light", value: b.light, range: -1...1) { m.commit() }; case 1: StudioSlider(title: "Contrast", value: b.contrast, range: -1...1) { m.commit() }; case 2: StudioSlider(title: "Colour", value: b.colour, range: -1...1) { m.commit() }; case 3: StudioSlider(title: "Warmth", value: b.warmth, range: -1...1) { m.commit() }; case 5: StudioSlider(title: "Blur", value: b.blur, range: 0...1) { m.commit() }; default: StudioSlider(title: "Size", value: b.radius, range: 0.05...0.8, plain: 0.25) { m.commit() } }
        } else { hint("Brighten a face or calm a sky without touching the rest. The subject is found on your phone.", "circle.dotted.circle"); HStack(spacing: 8) { chip("Add an area", on: true) { add() }; chip("Select the subject", on: true) { subject() }.accessibilityIdentifier("area-subject"); chip("Blur the background", on: true) { subject(background: true) }.accessibilityIdentifier("area-background") } }
    }
    private func subject(background: Bool = false) {
        var a = Area(light: background ? -0.15 : 0.2); a.subject = true; a.outside = background; if background { a.blur = 0.5 }
        m.edit.areas.append(a); m.area = a.id; part = background ? 5 : 0; m.commit()
    }
    private func add() { let a = Area(centre: m.edit.shape.original(.init(x: 0.5, y: 0.5), m.size), light: 0.25); m.edit.areas.append(a); m.area = a.id; part = 0; m.commit() }
    @ViewBuilder private var curve: some View {
        HStack { Picker("Line", selection: $line) { ForEach(Curves.Line.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented); Button("Reset", systemImage: "arrow.counterclockwise") { m.edit.curves[line] = Curves.straight; m.commit() }.labelStyle(.iconOnly).buttonStyle(.plain).frame(minWidth: 44) }
        CurvePad(points: $m.edit.curves[line], colour: [.white, .red, .green, .blue][line.rawValue]) { m.commit() }.frame(height: 170)
    }
    @ViewBuilder private var colours: some View {
        HStack(spacing: 0) { ForEach(Hue.allCases) { h in Button { hue = h; Haptic.select() } label: { Circle().fill(Color(hue: h.middle / 360, saturation: 0.75, brightness: 0.95)).frame(width: 28, height: 28).overlay { Circle().stroke(.white, lineWidth: hue == h ? 3 : 0) }.frame(maxWidth: .infinity, minHeight: 40) }.buttonStyle(.plain).accessibilityLabel(h.title).accessibilityAddTraits(hue == h ? .isSelected : []) } }
        let b = Binding<Shift>(get: { m.edit.mix[hue] ?? Shift() }, set: { m.edit.mix[hue] = $0 == Shift() ? nil : $0 })
        StudioSlider(title: "Hue", value: b.hue, range: -1...1) { m.commit() }; StudioSlider(title: "Colour", value: b.colour, range: -1...1) { m.commit() }; StudioSlider(title: "Light", value: b.light, range: -1...1) { m.commit() }
    }
}

/// A slider with its name and value. It catches gently at the middle; double-tap the value to put it back.
struct StudioSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var plain = 0.0
    var shown: (Double) -> String = { "\(Int(($0 * 100).rounded()))" }
    let ended: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            Text(title).font(.subheadline).frame(width: 96, alignment: .leading).lineLimit(2).minimumScaleFactor(0.8).accessibilityHidden(true)
            Slider(value: .init(get: { min(range.upperBound, max(range.lowerBound, value)) }, set: { v in let near = abs(v - plain) < (range.upperBound - range.lowerBound) * 0.012; if near, value != plain { Haptic.select() }; value = near ? plain : v }), in: range, neutralValue: range.contains(plain) ? plain : nil) { Text(title) } onEditingChanged: { if !$0 { ended() } }.accessibilityValue(shown(value)).accessibilityIdentifier("slider-\(title)")
            Text(shown(value)).font(.subheadline.weight(.medium)).monospacedDigit().frame(width: 48, alignment: .trailing).contentShape(.rect).onTapGesture(count: 2) { value = plain; ended(); Haptic.tap() }.accessibilityHidden(true)
        }.frame(minHeight: 36)
    }
}

struct CurvePad: View {
    @Binding var points: [CGPoint]
    let colour: Color, ended: () -> Void
    @State private var held: Int?
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(.white.opacity(0.07))
                Path { p in for k in 1...3 { let f = CGFloat(k) / 4; p.move(to: .init(x: w * f, y: 0)); p.addLine(to: .init(x: w * f, y: h)); p.move(to: .init(x: 0, y: h * f)); p.addLine(to: .init(x: w, y: h * f)) } }.stroke(.white.opacity(0.13))
                Path { p in let t = Curves.table(points, 64); for (i, v) in t.enumerated() { let q = CGPoint(x: w * CGFloat(i) / 63, y: h * (1 - v)); if i == 0 { p.move(to: q) } else { p.addLine(to: q) } } }.stroke(colour, style: .init(lineWidth: 2.5, lineJoin: .round))
                ForEach(points.indices, id: \.self) { i in Circle().fill(held == i ? Color.studio : .white).frame(width: 16, height: 16).position(x: points[i].x * w, y: (1 - points[i].y) * h)
                    .accessibilityElement().accessibilityLabel("Point \(i + 1)").accessibilityValue("\(Int(points[i].y * 100))").accessibilityAdjustableAction { d in points[i].y = min(1, max(0, points[i].y + (d == .increment ? 0.03 : -0.03))); ended() } }
            }.contentShape(.rect).gesture(DragGesture(minimumDistance: 0).onChanged { v in
                let p = CGPoint(x: min(1, max(0, v.location.x / w)), y: min(1, max(0, 1 - v.location.y / h)))
                if held == nil { if let k = points.indices.min(by: { hypot((points[$0].x - p.x) * w, (points[$0].y - p.y) * h) < hypot((points[$1].x - p.x) * w, (points[$1].y - p.y) * h) }), hypot((points[k].x - p.x) * w, (points[k].y - p.y) * h) < 30 { held = k } else if points.count < 8 { let k = points.firstIndex { $0.x > p.x } ?? points.count; points.insert(p, at: k); held = k; Haptic.tap() } else { return } }
                guard let k = held, points.indices.contains(k) else { return }; let lo = k == 0 ? 0 : points[k - 1].x + 0.02, hi = k == points.count - 1 ? 1 : points[k + 1].x - 0.02; points[k] = CGPoint(x: min(hi, max(lo, p.x)), y: p.y)
            }.onEnded { v in
                // Dropping a middle point off the pad removes it.
                if let k = held, k > 0, k < points.count - 1, v.location.y < -24 || v.location.y > h + 24 { points.remove(at: k); Haptic.tap() }; held = nil; ended()
            })
        }.accessibilityIdentifier("curve")
    }
}

/// Brightness from dark to light. Red ends mean detail is lost to pure black or white.
struct Histogram: View {
    let bins: [Float]
    var body: some View {
        Canvas { c, s in
            let w = s.width / CGFloat(bins.count); var p = Path(); p.move(to: CGPoint(x: 0, y: s.height))
            for (k, v) in bins.enumerated() { p.addLine(to: CGPoint(x: CGFloat(k) * w + w / 2, y: s.height * (1 - CGFloat(v)))) }
            p.addLine(to: CGPoint(x: s.width, y: s.height)); p.closeSubpath(); c.fill(p, with: .color(.white.opacity(0.28)))
            let lo = bins.first ?? 0, hi = bins.last ?? 0
            if lo > 0.6 { c.fill(Path(CGRect(x: 0, y: 0, width: 3, height: s.height)), with: .color(.red.opacity(0.9))) }
            if hi > 0.6 { c.fill(Path(CGRect(x: s.width - 3, y: 0, width: 3, height: s.height)), with: .color(.red.opacity(0.9))) }
        }.accessibilityElement().accessibilityLabel("Brightness spread").accessibilityValue((bins.first ?? 0) > 0.6 ? "Shadows are clipped" : (bins.last ?? 0) > 0.6 ? "Highlights are clipped" : "Nothing clipped")
    }
}
