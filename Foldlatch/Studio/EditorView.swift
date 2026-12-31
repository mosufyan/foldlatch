import SwiftUI
import UniformTypeIdentifiers

/// Edits a photo inside the vault. The original stays until its owner decides otherwise.
struct EditorView: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let item: VaultItem
    var start = PhotoEdit()
    /// When another screen, such as a collage, wants the changes rather than a new photo.
    var use: ((PhotoEdit) -> Void)?
    var saved: (VaultItem, Bool) -> Void = { _, _ in }
    @State private var m = EditorModel()
    @State private var failure: Failure?
    @State private var saving = false
    @State private var leaving = false
    init(item: VaultItem, start: PhotoEdit = .init(), use: ((PhotoEdit) -> Void)? = nil, saved: @escaping (VaultItem, Bool) -> Void = { _, _ in }) { self.item = item; self.start = start; self.use = use; self.saved = saved }
    var body: some View {
        VStack(spacing: 0) {
            top.dynamicTypeSize(...DynamicTypeSize.xxLarge)
            EditorCanvas(m: m).frame(maxWidth: .infinity, maxHeight: .infinity)
            EditorPanel(m: m).frame(maxWidth: 640).frame(minHeight: 128).dynamicTypeSize(...DynamicTypeSize.xxLarge)
            tools
        }
        .background(Color.black.ignoresSafeArea()).foregroundStyle(.white).tint(.studio).environment(\.colorScheme, .dark).statusBarHidden()
        .overlay { if saving { ZStack { Color.black.opacity(0.6).ignoresSafeArea(); VStack(spacing: 14) { ProgressView().controlSize(.large).tint(.white); Text("Sealing it in your vault") } } } }
        .task { do { try await m.load(store.data(item), starting: start) } catch { failure = .init(error) } }
        .confirmationDialog("Leave without saving?", isPresented: $leaving, titleVisibility: .visible) { Button("Discard changes", role: .destructive) { dismiss() }; Button("Keep editing", role: .cancel) {} }
        .failureAlert($failure).interactiveDismissDisabled()
    }
    private var top: some View {
        HStack(spacing: 6) {
            Button("Cancel") { if m.edit != start { leaving = true } else { dismiss() } }.lineLimit(1).frame(minHeight: 44)
            Spacer()
            Button("Undo", systemImage: "arrow.uturn.backward") { m.undo() }.disabled(m.undos.isEmpty).frame(minWidth: 44, minHeight: 44)
            Button("Redo", systemImage: "arrow.uturn.forward") { m.redo() }.disabled(m.redos.isEmpty).frame(minWidth: 44, minHeight: 44)
            Image(systemName: "square.split.2x1").frame(width: 44, height: 44).foregroundStyle(m.comparing ? Color.studio : .white).contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0).onChanged { _ in if !m.comparing { m.comparing = true; Haptic.tap() } }.onEnded { _ in m.comparing = false })
                .accessibilityElement().accessibilityLabel("Compare with the original").accessibilityAddTraits(.isButton).accessibilityValue(m.comparing ? "Showing the original" : "Showing your changes").accessibilityAction { m.comparing.toggle() }
            Spacer()
            if let use { Button("Done") { use(m.edit); dismiss() }.fontWeight(.semibold).frame(minHeight: 44) } else {
                Menu("Save") {
                    Button("Save as a copy", systemImage: "plus.square.on.square") { save(false) }
                    Button("Replace the original", systemImage: "arrow.triangle.2.circlepath") { save(true) }
                    Section("The original goes to the trash for 30 days if you replace it.") {}
                    Button("Undo every change", systemImage: "arrow.counterclockwise", role: .destructive) { m.reset() }
                }.fontWeight(.semibold).frame(minHeight: 44).disabled(!m.changed || !m.ready)
            }
        }.labelStyle(.iconOnly).buttonStyle(.plain).padding(.horizontal, 16)
    }
    private var tools: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                ForEach(EditorModel.Tool.allCases) { t in
                    Button { withAnimation(.snappy(duration: 0.2)) { m.tool = t }; Haptic.select() } label: { VStack(spacing: 5) { Image(systemName: t.icon).font(.system(size: 19)).frame(height: 24); Text(t.title).font(.caption2.weight(.medium)) }.frame(minWidth: 58, minHeight: 54).foregroundStyle(m.tool == t ? Color.studio : .white.opacity(0.72)) }
                        .buttonStyle(.plain).accessibilityAddTraits(m.tool == t ? .isSelected : []).accessibilityIdentifier("tool-\(t.rawValue)")
                }
            }.padding(.horizontal, 10)
        }.scrollBounceBehavior(.basedOnSize, axes: .horizontal).dynamicTypeSize(...DynamicTypeSize.accessibility1).padding(.bottom, 4)
    }
    private func save(_ replace: Bool) {
        saving = true
        Task {
            defer { saving = false }
            do {
                let (d, ext) = try await m.finish(), base = (item.filename as NSString).deletingPathExtension
                let new = try await store.add(picture: d, name: replace ? "\(base).\(ext)" : "\(base) edited.\(ext)", type: ext == "heic" ? .heic : .jpeg, from: item, replacing: replace); Haptic.unfold(); saved(new, replace); dismiss()
            } catch { failure = .init(error) }
        }
    }
}
extension Color { static let studio = Color(red: 1, green: 0.6, blue: 0.48) }

// MARK: Picture

struct EditorCanvas: View {
    @Bindable var m: EditorModel
    @State private var zoom = 1.0
    @State private var held = 1.0
    @State private var pan = CGSize.zero
    @State private var from = CGSize.zero
    @State private var stroke: UUID?
    @State private var writing: CGPoint?
    @State private var words = ""
    var body: some View {
        GeometryReader { g in
            if let i = m.image {
                let room = CGSize(width: g.size.width - 32, height: g.size.height - 24), s = min(room.width / CGFloat(i.width), room.height / CGFloat(i.height)), box = CGSize(width: CGFloat(i.width) * s, height: CGFloat(i.height) * s)
                Image(decorative: i, scale: 1).resizable().interpolation(.high)
                    .overlay { if !m.comparing { overlay(box) } }
                    .frame(width: box.width, height: box.height).contentShape(.rect).gesture(touch(box), isEnabled: m.tool != .crop && !m.comparing)
                    .scaleEffect(zoom).offset(pan).position(x: g.size.width / 2, y: g.size.height / 2)
                    .accessibilityElement(children: m.tool == .crop || m.tool == .hide || m.tool == .area ? .contain : .ignore).accessibilityLabel("Your photo").accessibilityIdentifier("editor-photo")
            } else { ProgressView().tint(.white).position(x: g.size.width / 2, y: g.size.height / 2) }
        }
        .clipped().contentShape(.rect)
        .simultaneousGesture(MagnifyGesture().onChanged { v in guard m.tool != .crop else { return }; zoom = min(8, max(1, held * v.magnification)) }.onEnded { _ in held = zoom; if zoom < 1.05 { withAnimation(.snappy) { zoom = 1; held = 1; pan = .zero; from = .zero } } })
        .onChange(of: m.tool) { if m.tool == .crop { withAnimation(.snappy) { zoom = 1; held = 1; pan = .zero; from = .zero } } }
        .overlay(alignment: .top) { if m.comparing { Text("Original").font(.caption.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 6).background(.black.opacity(0.7), in: .capsule).padding(10) } }
        .alert("Add words", isPresented: .init(get: { writing != nil }, set: { if !$0 { writing = nil } })) {
            TextField("Your words", text: $words); Button("Add") { if let p = writing, !words.trimmingCharacters(in: .whitespaces).isEmpty { m.edit.marks.append(.init(kind: .text(String(words.prefix(200))), points: [p], width: m.width, colour: m.ink, upright: m.edit.shape.isPlain ? nil : m.edit.shape)); m.commit() }; words = ""; writing = nil }; Button("Cancel", role: .cancel) { words = ""; writing = nil }
        }
    }
    @ViewBuilder private func overlay(_ b: CGSize) -> some View {
        switch m.tool {
        case .crop: CropBox(m: m, size: b)
        case .area: ForEach(m.edit.areas.filter { !$0.subject }) { a in
            let c = m.edit.shape.finished(a.centre, m.size), r = a.radius * max(b.width, b.height) / max(0.05, max(m.edit.shape.crop.width, m.edit.shape.crop.height)), on = m.area == a.id
            Circle().strokeBorder(on ? Color.studio : .white.opacity(0.6), style: .init(lineWidth: on ? 2 : 1, dash: [6, 5])).frame(width: r * 2, height: r * 2).overlay { Circle().fill(on ? Color.studio : .white).frame(width: 14, height: 14) }.position(x: c.x * b.width, y: c.y * b.height).allowsHitTesting(false)
        }.clipped()
        case .hide: ForEach(m.edit.marks.filter { $0.kind == .cover }) { k in removeCover(k, in: b) }
        default: EmptyView()
        }
    }
    /// A tap target over a cover, shown where the cover now sits after any crop or turn.
    private func removeCover(_ k: Mark, in b: CGSize) -> some View {
        let corners: [CGPoint] = [k.box.origin, CGPoint(x: k.box.maxX, y: k.box.maxY), CGPoint(x: k.box.maxX, y: k.box.minY), CGPoint(x: k.box.minX, y: k.box.maxY)]
        let q: [CGPoint] = corners.map { m.edit.shape.finished($0, m.size) }
        let left: CGFloat = q.map(\.x).min() ?? 0, right: CGFloat = q.map(\.x).max() ?? 0
        let top: CGFloat = q.map(\.y).min() ?? 0, bottom: CGFloat = q.map(\.y).max() ?? 0
        let width: CGFloat = max(24, (right - left) * b.width), height: CGFloat = max(24, (bottom - top) * b.height)
        let centre = CGPoint(x: (left + right) / 2 * b.width, y: (top + bottom) / 2 * b.height)
        return Button { m.edit.marks.removeAll { $0.id == k.id }; m.commit(); Haptic.tap() } label: {
            Rectangle().fill(.white.opacity(0.001)).overlay(alignment: .topTrailing) { Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette).foregroundStyle(.black, .white).offset(x: 8, y: -8) }
        }
        .buttonStyle(.plain).frame(width: width, height: height).position(centre).accessibilityLabel("Remove this cover")
    }
    private func touch(_ b: CGSize) -> some Gesture {
        func place(_ p: CGPoint) -> CGPoint { m.edit.shape.original(CGPoint(x: min(1, max(0, p.x / b.width)), y: min(1, max(0, p.y / b.height))), m.size) }
        return DragGesture(minimumDistance: 0, coordinateSpace: .local).onChanged { v in
            let p = place(v.location), begin = place(v.startLocation), moved = hypot(v.translation.width, v.translation.height)
            switch m.tool {
            case .hide: guard moved > 6 else { return }
                if let k = m.edit.marks.lastIndex(where: { $0.id == stroke }) { m.edit.marks[k].points = [begin, p] } else { let k = Mark(kind: .cover, points: [begin, p]); stroke = k.id; m.edit.marks.append(k) }
            case .mark where m.pen != .text:
                if let k = m.edit.marks.lastIndex(where: { $0.id == stroke }) { if m.pen == .arrow { m.edit.marks[k].points = [begin, p] } else { m.edit.marks[k].points.append(p) } }
                else if moved > 2 { let k = Mark(kind: m.pen == .pen ? .pen : m.pen == .highlighter ? .highlighter : .arrow, points: [begin, p], width: m.width, colour: m.ink); stroke = k.id; m.edit.marks.append(k) }
            case .area: if let k = m.edit.areas.firstIndex(where: { $0.id == m.area }) { m.edit.areas[k].centre = p }
            case .mend, .mark: break
            default: if zoom > 1 { let l = CGSize(width: b.width * (zoom - 1) / 2, height: b.height * (zoom - 1) / 2); pan = CGSize(width: min(l.width, max(-l.width, from.width + v.translation.width * zoom)), height: min(l.height, max(-l.height, from.height + v.translation.height * zoom))) }
            }
        }.onEnded { v in
            stroke = nil; from = pan; let still = hypot(v.translation.width, v.translation.height) < 8
            if m.tool == .mend, still { m.mend(place(v.location)) } else if m.tool == .mark, m.pen == .text, still { writing = place(v.location) } else { m.commit() }
        }
    }
}

private struct CropBox: View {
    @Bindable var m: EditorModel
    let size: CGSize
    @State private var start: CGRect?
    var body: some View {
        let c = m.edit.shape.crop, r = CGRect(x: c.minX * size.width, y: c.minY * size.height, width: c.width * size.width, height: c.height * size.height)
        ZStack {
            Path { p in p.addRect(CGRect(origin: .zero, size: size)); p.addRect(r) }.fill(.black.opacity(0.62), style: .init(eoFill: true)).allowsHitTesting(false)
            Path { p in for k in 1...2 { let f = CGFloat(k) / 3; p.move(to: .init(x: r.minX + r.width * f, y: r.minY)); p.addLine(to: .init(x: r.minX + r.width * f, y: r.maxY)); p.move(to: .init(x: r.minX, y: r.minY + r.height * f)); p.addLine(to: .init(x: r.maxX, y: r.minY + r.height * f)) } }.stroke(.white.opacity(start == nil ? 0.25 : 0.7), lineWidth: 0.7).allowsHitTesting(false)
            Rectangle().fill(.white.opacity(0.001)).frame(width: r.width, height: r.height).position(x: r.midX, y: r.midY).gesture(drag(nil))
            Rectangle().strokeBorder(.white, lineWidth: 1.5).frame(width: r.width, height: r.height).position(x: r.midX, y: r.midY).allowsHitTesting(false)
            ForEach(0..<4, id: \.self) { k in let right = k % 2 == 1, low = k > 1
                Path { p in let x: CGFloat = right ? 32 : 12, y: CGFloat = low ? 32 : 12, d: CGFloat = 20; p.move(to: .init(x: x, y: y + (low ? -d : d))); p.addLine(to: .init(x: x, y: y)); p.addLine(to: .init(x: x + (right ? -d : d), y: y)) }.stroke(.white, style: .init(lineWidth: 4, lineCap: .round, lineJoin: .round)).frame(width: 44, height: 44).contentShape(.rect)
                    .position(x: right ? r.maxX - 10 : r.minX + 10, y: low ? r.maxY - 10 : r.minY + 10).gesture(drag(k)).accessibilityElement().accessibilityLabel(["Top left", "Top right", "Bottom left", "Bottom right"][k] + " corner").accessibilityIdentifier("corner-\(k)")
                    .accessibilityAdjustableAction { d in let s = d == .increment ? 1.05 : 0.95; var n = m.edit.shape.crop; let w = max(0.05, min(1, n.width * s)), h = max(0.05, min(1, n.height * s)); n = CGRect(x: min(1 - w, max(0, right ? n.minX : n.maxX - w)), y: min(1 - h, max(0, low ? n.minY : n.maxY - h)), width: w, height: h); m.edit.shape.crop = n; m.commit() }
            }
        }
    }
    private func drag(_ corner: Int?) -> some Gesture {
        DragGesture(minimumDistance: 1).onChanged { v in
            let s = start ?? m.edit.shape.crop; if start == nil { start = s }; let dx = v.translation.width / size.width, dy = v.translation.height / size.height
            guard let corner else { m.edit.shape.crop.origin = CGPoint(x: min(1 - s.width, max(0, s.minX + dx)), y: min(1 - s.height, max(0, s.minY + dy))); return }
            let right = corner % 2 == 1, low = corner > 1, still = CGPoint(x: right ? s.minX : s.maxX, y: low ? s.minY : s.maxY)
            var w = min(right ? 1 - still.x : still.x, max(0.05, s.width + (right ? dx : -dx))), h = min(low ? 1 - still.y : still.y, max(0.05, s.height + (low ? dy : -dy)))
            if let k = m.ratio { let u = k * size.height / size.width; if w / h > u { w = h * u } else { h = w / u } }
            m.edit.shape.crop = CGRect(x: right ? still.x : still.x - w, y: low ? still.y : still.y - h, width: w, height: h)
        }.onEnded { _ in start = nil; m.commit(); Haptic.tap() }
    }
}
