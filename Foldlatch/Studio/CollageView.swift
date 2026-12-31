import SwiftUI
import UniformTypeIdentifiers

@MainActor @Observable final class CollageModel {
    let items: [VaultItem]
    var c: Collage
    var picked: Int?
    var swapping = false
    private(set) var shown: [Int: CGImage] = [:]
    private(set) var ideas: [Cut] = []
    private(set) var ready = false
    /// The scene as it will be saved, drawn from the small copies, and a small picture of each scene to choose from.
    private(set) var sceneShot: CGImage?
    private(set) var sceneTiles: [Collage.Scene: CGImage] = [:]
    @ObservationIgnored private var small: [Int: PhotoRenderer] = [:]
    @ObservationIgnored private var ratios: [Double] = []
    /// Set when the sheet will move: videos play in their frames.
    let desk: ClipDesk?
    var pieces: [Clip.Piece] = []
    var extra = 1.0
    var clip: Clip { Clip(pieces: pieces, sheet: c, extra: extra) }
    /// The clip as it was first laid out, to know whether leaving would lose anything.
    @ObservationIgnored private var start: Clip?
    var changed: Bool { start.map { $0 != clip } ?? false || desk?.sound != nil }
    func isFilm(_ k: Int) -> Bool { items[k].kind == .video }
    init(_ i: [VaultItem], moving: Bool = false) { desk = moving ? ClipDesk(i) : nil; items = i; c = Collage(cut: .photo(0), order: Array(i.indices), frames: i.map { _ in .init() }) }
    func load(_ store: VaultStore) async throws {
        guard !ready else { return }
        if let desk {
            try await desk.load(store); var p = desk.pieces, heard = false
            // Several videos talking at once is noise, so only the first one starts with its sound on.
            for k in p.indices where p[k].sound { if heard { p[k].volume = 0 }; heard = true }
            var n = Clip(pieces: p, sheet: c); n.fit(); pieces = n.pieces
        }
        for (k, i) in items.enumerated() {
            if isFilm(k) { shown[k] = desk?.posters[k]; continue }
            let d = try await store.data(i); guard let r = await MediaTools.work({ MediaTools.downsample(d, max: 1000).map(PhotoRenderer.init) }) else { throw VaultError.unsupported }
            small[k] = r; shown[k] = await MediaTools.work { r.picture(.init()) }
        }
        fresh(); ready = true; start = clip; if desk == nil { await tiles() }
    }
    private func ratio(_ k: Int) -> Double { shown[k].map { Double($0.width) / Double($0.height) } ?? 1 }
    /// New layouts for the photos as they now are.
    func fresh() {
        ratios = c.order.map(ratio); c.aspects = items.indices.map(ratio); let s = c.size(1000), r = c.inner(s)
        ideas = Cut.suggest(ratios, sheet: r.width / r.height); if let f = ideas.first { c.cut = f }
    }
    func shape(_ s: Collage.Shape) { c.shape = s; for k in c.frames.indices { c.frames[k].move = .zero; c.frames[k].zoom = 1 }; fresh() }
    func shuffle() { c.order.shuffle(); c.seed &+= 1; picked = nil; fresh(); Task { await tiles() } }
    func scene(_ s: Collage.Scene?) { c.scene = s; picked = nil; swapping = false }
    func drawScene() async {
        guard let scene = c.scene else { sceneShot = nil; return }; _ = scene
        let c = c, shown = shown; sceneShot = await MediaTools.work { c.picture(1200) { k, _ in shown[k] } }
    }
    func tiles() async {
        var c = c; c.caption = ""; let shown = shown
        for s in Collage.Scene.allCases { c.scene = s; let one = c; if let i = await MediaTools.work({ one.picture(220) { k, _ in shown[k] } }) { sceneTiles[s] = i } }
    }
    func swap(_ a: Int, _ b: Int) { guard a != b, c.order.indices.contains(a), c.order.indices.contains(b) else { return }; c.order.swapAt(a, b); for k in [a, b] { c.frames[c.order[k]].move = .zero; c.frames[c.order[k]].zoom = 1 }; Haptic.crease() }
    func touchUp(_ photo: Int, _ e: PhotoEdit) { c.frames[photo].edit = e; guard let r = small[photo] else { return }; Task { shown[photo] = await MediaTools.work { r.picture(e) } } }
    func poster(_ k: Int) async { guard let desk else { return }; try? await desk.poster(k, pieces[k].start); shown[k] = desk.posters[k] }
    func finish(_ store: VaultStore) async throws -> VaultItem {
        // Read one at a time, straight from the vault, at the size each piece needs.
        store.beginWork(); defer { store.endWork() }
        let c = c, files = store.files, blobs = items.map(\.blobID)
        guard let d = await MediaTools.work({ () -> Data? in
            c.picture(3200) { k, side in (try? files.reader(blobs[k]).readAll()).flatMap(PhotoRenderer.init(data:))?.picture(c.frames[k].edit, max: side) }.flatMap { MediaTools.encode($0, quality: 0.93) }
        }) else { throw VaultError.unsupported }
        let heic = MediaTools.imageType(d)?.conforms(to: .heic) == true
        let made = try await store.add(picture: d, name: "Collage \(Date.now.formatted(date: .abbreviated, time: .shortened)).\(heic ? "heic" : "jpg")", type: heic ? .heic : .jpeg)
        try store.shelter(made, for: items); return made
    }
}

struct CollageView: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var m: CollageModel
    @State private var tab: Int
    @State private var failure: Failure?
    @State private var saving = false
    @State private var leaving = false
    @State private var made: VaultItem?
    @State private var editing: Int?
    @State private var draft: ClipDraft?
    init(items: [VaultItem], moving: Bool = false) { _m = State(initialValue: CollageModel(items, moving: moving)); _tab = State(initialValue: moving ? 0 : 5) }
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                CollageCanvas(m: m).padding(18).frame(maxWidth: .infinity, maxHeight: .infinity)
                if let k = m.picked { piece(k) } else { panel }
            }
            .background(Color.black.ignoresSafeArea()).foregroundStyle(.white).tint(.studio)
            .navigationTitle(m.swapping ? "Tap the one to swap with" : m.desk != nil ? "Moving collage" : "Collage").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { if m.changed { leaving = true } else { dismiss() } } }; if let desk = m.desk { ToolbarItem(placement: .topBarTrailing) { Button("Play", systemImage: "play.fill") { play(desk) }.disabled(!m.ready) }; ToolbarItem(placement: .confirmationAction) { ClipSave(total: m.clip.total) { save(desk, gif: $0) }.disabled(!m.ready || desk.progress != nil) } }
                else { ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.disabled(!m.ready || saving) } } }
            .overlay { if saving || !m.ready { ZStack { Color.black.opacity(0.7).ignoresSafeArea(); VStack(spacing: 14) { ProgressView().controlSize(.large).tint(.white); Text(saving ? "Sealing it in your vault" : "Laying out your sheet").foregroundStyle(.white) } } }; if let desk = m.desk { ClipProgress(desk: desk) } }
            .confirmationDialog("Leave without saving?", isPresented: $leaving, titleVisibility: .visible) { Button("Discard changes", role: .destructive) { dismiss() }; Button("Keep editing", role: .cancel) {} }
            .fullScreenCover(item: $draft) { ClipPlayer(url: $0.url) }
            .fullScreenCover(item: $editing) { k in EditorView(item: m.items[k], start: m.c.frames[k].edit, use: { m.touchUp(k, $0) }) }
            .navigationDestination(item: $made) { i in CollageDone(item: i, clip: m.desk != nil) { dismiss() } }
        }
        .environment(\.colorScheme, .dark).interactiveDismissDisabled().failureAlert($failure)
        .task { do { try await m.load(store) } catch { failure = .init(error) } }
    }
    private var panel: some View {
        VStack(spacing: 12) {
            Picker("Change", selection: $tab) { if m.desk == nil { Text("Theme").tag(5) }; Text("Layout").tag(0); Text("Shape").tag(1); Text("Style").tag(2); Text("Words").tag(3); if m.desk != nil { Text("Sound").tag(4) } }.pickerStyle(.segmented)
            Group {
                switch tab {
                case 0: strip { Button { m.shuffle(); Haptic.crease() } label: { VStack(spacing: 4) { Image(systemName: "shuffle").font(.title3) ; Text("Shuffle").font(.caption2) }.frame(width: 62, height: 66).background(.white.opacity(0.12), in: .rect(cornerRadius: 10)) }; ForEach(Array(m.ideas.enumerated()), id: \.offset) { n, i in idea(n, i) } }
                case 1: strip { ForEach(Collage.Shape.allCases.filter { m.desk == nil || $0 != .page }) { s in Button { m.shape(s); Haptic.select() } label: { VStack(spacing: 6) { RoundedRectangle(cornerRadius: 3).strokeBorder(m.c.shape == s ? Color.studio : .white, lineWidth: 2).aspectRatio(s.ratio, contentMode: .fit).frame(width: 38, height: 38); Text(s.title).font(.caption) }.frame(minWidth: 64, minHeight: 66) }.accessibilityAddTraits(m.c.shape == s ? .isSelected : []) } }
                case 2: VStack(spacing: 4) { StudioSlider(title: "Spacing", value: $m.c.gap, range: 0...0.06, plain: 0.012, shown: { "\(Int($0 * 1000))" }) {}; StudioSlider(title: "Corners", value: $m.c.corner, range: 0...0.6) {}
                    strip { Button { m.c.soft.toggle(); Haptic.select() } label: { ZStack { if let f = m.c.order.first, let i = m.shown[f] { Image(decorative: i, scale: 1).resizable().scaledToFill().blur(radius: 4) } else { Color.gray }; Image(systemName: "drop.halffull").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white) }.frame(width: 32, height: 32).clipShape(.circle).overlay { Circle().stroke(m.c.soft ? Color.studio : .white.opacity(0.5), lineWidth: m.c.soft ? 3 : 1) }.frame(width: 42, height: 42).contentShape(.rect) }.accessibilityLabel("Soft photo background").accessibilityIdentifier("collage-soft").accessibilityAddTraits(m.c.soft ? .isSelected : [])
                        ForEach([(0xFFFFFF, "White"), (0xF7F2EA, "Paper"), (0x111111, "Black"), (0x191A35, "Night"), (0xD94F45, "Coral"), (0xDB9A34, "Honey"), (0x5D9B78, "Sage"), (0x3C8FA3, "Lagoon"), (0x6C63BE, "Dusk")] as [(UInt32, String)], id: \.0) { c, n in Button { m.c.paper = c; m.c.soft = false; Haptic.select() } label: { Circle().fill(Color(uiColor: UIColor(hex: c))).frame(width: 32, height: 32).overlay { Circle().stroke(m.c.paper == c && !m.c.soft ? Color.studio : .white.opacity(0.5), lineWidth: m.c.paper == c && !m.c.soft ? 3 : 1) }.frame(width: 42, height: 42) }.accessibilityLabel(n).accessibilityAddTraits(m.c.paper == c && !m.c.soft ? .isSelected : []) } } }
                case 5:
                    strip {
                        themeTile(nil, "Grid"); ForEach(Collage.Scene.allCases) { s in themeTile(s, s.title) }
                        Button { m.shuffle(); Haptic.crease() } label: { VStack(spacing: 4) { Image(systemName: "shuffle").font(.title3); Text("Shuffle").font(.caption2) }.frame(width: 62, height: 84).background(.white.opacity(0.12), in: .rect(cornerRadius: 10)) }.accessibilityIdentifier("scene-shuffle")
                    }
                case 4: if let desk = m.desk { ClipSound(desk: desk, volume: $m.extra, limit: max(1, m.clip.total)) }
                default: HStack { TextField("A few words or a date", text: .init(get: { m.c.caption }, set: { m.c.caption = String($0.prefix(60)) })).padding(12).background(.white.opacity(0.12), in: .rect(cornerRadius: 12)).submitLabel(.done).accessibilityIdentifier("collage-caption"); Button("Date", systemImage: "calendar") { m.c.caption = (m.items.map(\.createdAt).max() ?? .now).formatted(date: .long, time: .omitted) }.labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44) }
                }
            }.buttonStyle(.plain).frame(minHeight: 84)
            Text(m.desk == nil ? m.c.scene != nil ? "Tap a photo to zoom it, swap it or edit it." : "Drag a photo to move it, pinch to zoom, or tap it for more." : "\(String(format: "%.1f", m.clip.total)) seconds. Tap a piece to change it.").font(.caption).foregroundStyle(.white.opacity(0.65))
        }.padding(16).frame(maxWidth: 640).dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }
    private func themeTile(_ s: Collage.Scene?, _ title: String) -> some View {
        let on = m.c.scene == s
        return Button { withAnimation(.snappy) { m.scene(s) }; Haptic.select() } label: {
            VStack(spacing: 5) {
                Group { if let s, let i = m.sceneTiles[s] { Image(decorative: i, scale: 1).resizable().scaledToFill() } else { ZStack { Color.white.opacity(0.1); Image(systemName: "square.grid.2x2").font(.title3) } } }
                    .frame(width: 66, height: 66).clipShape(.rect(cornerRadius: 10)).overlay { if on { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.studio, lineWidth: 2.5) } }.contentShape(.rect)
                Text(title).font(.caption2).foregroundStyle(on ? .white : .white.opacity(0.7))
            }
        }.accessibilityLabel(title).accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier("scene-\(s?.rawValue ?? "grid")")
    }
    private func strip<C: View>(@ViewBuilder _ c: () -> C) -> some View { ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 10) { c() } }.scrollBounceBehavior(.basedOnSize, axes: .horizontal) }
    private func idea(_ n: Int, _ cut: Cut) -> some View {
        var c = m.c; c.cut = cut; c.caption = ""; let s = c.size(62), r = c.cells(s), on = m.c.cut == cut
        return Button { withAnimation(.snappy) { m.c.cut = cut }; Haptic.select() } label: { ZStack { ForEach(r.keys.sorted(), id: \.self) { k in RoundedRectangle(cornerRadius: 2).fill(on ? Color.studio : .white.opacity(0.6)).frame(width: max(1, r[k]!.width - 1.5), height: max(1, r[k]!.height - 1.5)).position(x: r[k]!.midX, y: r[k]!.midY) } }.frame(width: s.width, height: s.height).frame(minHeight: 66) }.accessibilityLabel("Layout \(n + 1)").accessibilityAddTraits(on ? .isSelected : [])
    }
    private func piece(_ k: Int) -> some View {
        let photo = m.c.order[k]
        return VStack(spacing: 12) {
            if m.isFilm(photo), let desk = m.desk {
                TrimBar(strip: desk.strips[photo] ?? [], length: m.pieces[photo].whole, start: $m.pieces[photo].start, end: .init(get: { m.pieces[photo].end }, set: { m.pieces[photo].end = min($0, m.pieces[photo].start + Clip.longest) })) { _ in }.frame(height: 46).task(id: photo) { await desk.strip(photo, m.pieces[photo].whole) }
                    .task(id: m.pieces[photo].start) { try? await Task.sleep(for: .milliseconds(120)); if !Task.isCancelled { m.pieces[photo].end = min(m.pieces[photo].end, m.pieces[photo].start + Clip.longest); await m.poster(photo) } }
                if m.pieces[photo].sound { StudioSlider(title: "Sound", value: $m.pieces[photo].volume, range: 0...1, plain: 1) {} }
            }
            StudioSlider(title: "Zoom", value: $m.c.frames[photo].zoom, range: 1...4, plain: 1, shown: { String(format: "%.1f×", $0) }) {}
            HStack { Button("Swap", systemImage: "arrow.left.arrow.right") { m.swapping.toggle() }.foregroundStyle(m.swapping ? Color.studio : .white); Spacer(); if !m.isFilm(photo) { Button("Edit photo", systemImage: "slider.horizontal.3") { editing = photo }; Spacer() }; Button("Centre", systemImage: "scope") { withAnimation(.snappy) { m.c.frames[photo].move = .zero; m.c.frames[photo].zoom = 1 } }; Spacer(); Button("Done", systemImage: "checkmark") { withAnimation(.snappy) { m.picked = nil; m.swapping = false } } }.font(.subheadline.weight(.medium)).buttonStyle(.plain).frame(minHeight: 44)
        }.padding(16).frame(maxWidth: 640, minHeight: 150)
    }
    private func play(_ d: ClipDesk) { Task { do { draft = .init(url: try await d.draft(store, m.clip)) } catch is CancellationError {} catch { failure = .init(error) } } }
    private func save(_ d: ClipDesk, gif: Bool) { m.picked = nil; Task { do { made = try await d.save(store, m.clip, gif: gif); Haptic.unfold() } catch is CancellationError {} catch { failure = .init(error) } } }
    private func save() { saving = true; m.picked = nil; Task { defer { saving = false }; do { made = try await m.finish(store); Haptic.unfold() } catch { failure = .init(error) } } }
}
extension Int: @retroactive Identifiable { public var id: Int { self } }

private struct CollageCanvas: View {
    @Bindable var m: CollageModel
    @State private var base: Collage.Frame?
    @State private var lifted: (cell: Int, at: CGPoint)?
    var body: some View {
        GeometryReader { g in
            let k = m.c.shape.ratio, w = min(g.size.width, g.size.height * k), s = CGSize(width: w, height: w / k), cells = m.c.cells(s)
            if m.c.scene != nil { scene(s).position(x: g.size.width / 2, y: g.size.height / 2) } else {
            ZStack {
                Rectangle().fill(Color(uiColor: UIColor(hex: m.c.paper)))
                if m.c.soft, let f = m.c.order.first, let i = m.shown[f] { Image(decorative: i, scale: 1).resizable().scaledToFill().frame(width: s.width, height: s.height).blur(radius: min(s.width, s.height) * 0.04).brightness(-0.18).saturation(1.15).clipped() }
                if m.ready {
                    ForEach(cells.keys.sorted(), id: \.self) { i in cell(i, cells[i]!, cells) }
                    ForEach(m.c.cut.seams(m.c.inner(s), m.c.gap(s))) { seam($0) }
                    if !m.c.caption.isEmpty { Text(m.c.caption).font(.system(size: m.c.band(s) * 0.42, design: .serif)).foregroundStyle(Color(uiColor: UIColor(hex: m.c.isLight ? 0x1B1D3A : 0xF5F0E8))).lineLimit(1).minimumScaleFactor(0.3).frame(width: s.width * 0.92).position(x: s.width / 2, y: s.height - m.c.band(s) / 2) }
                    if let l = lifted, let i = m.shown[m.c.order[l.cell]] { Image(decorative: i, scale: 1).resizable().scaledToFill().frame(width: 96, height: 96).clipShape(.rect(cornerRadius: 12)).shadow(radius: 10).position(l.at).allowsHitTesting(false) }
                }
            }.frame(width: s.width, height: s.height).coordinateSpace(.named("sheet")).position(x: g.size.width / 2, y: g.size.height / 2)
            }
        }
    }
    /// A scene shows as it will be saved. Tap a photo to zoom it, swap it or edit it.
    private func scene(_ s: CGSize) -> some View {
        let spots = m.c.spots(s)
        return ZStack {
            if let shot = m.sceneShot { Image(decorative: shot, scale: 1).resizable().frame(width: s.width, height: s.height) } else { Color.white.opacity(0.06); ProgressView().tint(.white) }
            if let p = m.picked, spots.indices.contains(p) { let sp = spots[p]; RoundedRectangle(cornerRadius: 4).strokeBorder(Color.studio, lineWidth: 3).frame(width: sp.size.width + 6, height: sp.size.height + 6).rotationEffect(.radians(sp.angle)).position(sp.center).allowsHitTesting(false) }
            ForEach(Array(spots.enumerated()), id: \.offset) { i, sp in
                Color.clear.frame(width: sp.size.width, height: sp.size.height).contentShape(.rect).rotationEffect(.radians(sp.angle)).position(sp.center)
                    .onTapGesture { withAnimation(.snappy) { if m.swapping, let a = m.picked { m.swap(a, i); m.swapping = false; m.picked = i } else { m.picked = m.picked == i ? nil : i } }; Haptic.select() }
                    .accessibilityElement().accessibilityLabel("Photo \(i + 1) of \(m.items.count)").accessibilityAddTraits(.isButton).accessibilityIdentifier("piece-\(i)")
            }
        }
        .frame(width: s.width, height: s.height).clipShape(.rect(cornerRadius: 4)).shadow(color: .black.opacity(0.4), radius: 12, y: 6)
        .task(id: m.c) { try? await Task.sleep(for: .milliseconds(60)); if !Task.isCancelled { await m.drawScene() } }
    }
    @ViewBuilder private func cell(_ i: Int, _ r: CGRect, _ all: [Int: CGRect]) -> some View {
        let photo = m.c.order[i], f = m.c.frames[photo]
        if let p = m.shown[photo] {
            let q = Collage.place(CGSize(width: p.width, height: p.height), in: CGRect(origin: .zero, size: r.size), f)
            Image(decorative: p, scale: 1).resizable().frame(width: q.width, height: q.height).position(x: q.midX, y: q.midY).frame(width: r.width, height: r.height).clipShape(.rect(cornerRadius: m.c.radius(r)))
                .overlay { if m.picked == i { RoundedRectangle(cornerRadius: m.c.radius(r)).strokeBorder(Color.studio, lineWidth: 3) } }.opacity(lifted?.cell == i ? 0.35 : 1).contentShape(.rect)
                .onTapGesture { withAnimation(.snappy) { if m.swapping, let a = m.picked { m.swap(a, i); m.swapping = false; m.picked = i } else { m.picked = m.picked == i ? nil : i } }; Haptic.select() }
                .gesture(LongPressGesture(minimumDuration: 0.35).sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named("sheet"))).onChanged { v in if case .second(true, let d) = v { if lifted == nil { Haptic.crease() }; lifted = (i, d?.location ?? CGPoint(x: r.midX, y: r.midY)) } }.onEnded { _ in if let l = lifted, let to = all.first(where: { $0.value.contains(l.at) })?.key { withAnimation(.snappy) { m.swap(l.cell, to) } }; lifted = nil })
                .simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { v in
                    guard lifted == nil else { return }; let b = base ?? f; if base == nil { base = b }; let x = max(1, q.width - r.width) / 2, y = max(1, q.height - r.height) / 2
                    m.c.frames[photo].move = CGPoint(x: q.width - r.width < 1 ? 0 : min(1, max(-1, b.move.x + v.translation.width / x)), y: q.height - r.height < 1 ? 0 : min(1, max(-1, b.move.y + v.translation.height / y)))
                }.onEnded { _ in base = nil })
                .simultaneousGesture(MagnifyGesture().onChanged { v in let b = base ?? f; if base == nil { base = b }; m.c.frames[photo].zoom = min(4, max(1, b.zoom * v.magnification)) }.onEnded { _ in base = nil })
                .position(x: r.midX, y: r.midY)
                .accessibilityElement().accessibilityLabel("\(m.isFilm(photo) ? "Video" : "Photo") \(i + 1) of \(m.items.count)").accessibilityAddTraits(m.picked == i ? [.isButton, .isSelected] : .isButton).accessibilityIdentifier("piece-\(i)")
                .accessibilityAction { m.picked = i }.accessibilityAction(named: "Swap with the next photo") { m.swap(i, (i + 1) % m.items.count) }
        }
    }
    private func seam(_ s: Cut.Seam) -> some View {
        Capsule().fill(.white.opacity(0.85)).frame(width: s.side ? 4 : 30, height: s.side ? 30 : 4).shadow(radius: 2).frame(width: s.side ? 26 : 56, height: s.side ? 56 : 26).contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("sheet")).onChanged { v in m.c.cut = m.c.cut.moving(s.id[...], to: s.side ? (v.location.x - s.room.minX) / s.room.width : (v.location.y - s.room.minY) / s.room.height) }.onEnded { _ in Haptic.tap() })
            .position(x: s.line.midX, y: s.line.midY).opacity(lifted == nil ? 1 : 0).accessibilityHidden(true)
    }
}

/// What next? Sealed sharing first, because that's what a private collage is for.
struct CollageDone: View {
    let item: VaultItem; var clip = false; let done: () -> Void
    @State private var sending = false
    @State private var linking = false
    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Thumb(item: item).aspectRatio(CGFloat(item.width ?? 1) / CGFloat(max(1, item.height ?? 1)), contentMode: .fit).frame(maxHeight: 340).clipShape(.rect(cornerRadius: 10)).shadow(radius: 12)
                Text("It’s in your vault").font(.display(.title)); Text(clip ? "Your photos and videos weren’t changed. The clip carries no location, camera or date details from them." : "Your photos weren’t changed. The collage carries no location, camera or date details.").font(.subheadline).foregroundStyle(.white.opacity(0.75)).multilineTextAlignment(.center)
                Button("Send privately") { sending = true }.buttonStyle(PrimaryButton()); Button("Share by link") { linking = true }.frame(minHeight: 44)
                Text(clip ? "Whoever you send it to can still save it or record their screen." : "Whoever sees it can still take a picture of their screen.").font(.footnote).foregroundStyle(.white.opacity(0.65)).multilineTextAlignment(.center)
            }.padding(24).frame(maxWidth: 480).frame(maxWidth: .infinity)
        }.background(Color.black.ignoresSafeArea()).foregroundStyle(.white).navigationBarBackButtonHidden().toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", action: done) } }
        .sheet(isPresented: $sending) { NavigationStack { SendView(items: [item]) } }.sheet(isPresented: $linking) { NavigationStack { LinkView(items: [item], records: []) } }
    }
}

/// Picks photos from the vault for a tool, starting from the Tools tab.
struct StudioPicker: View {
    @Environment(VaultStore.self) private var store
    let collage: Bool
    @State private var selection: Set<UUID> = []
    @State private var editing: VaultItem?
    @State private var making = false
    private var photos: [VaultItem] { store.visible.filter { $0.kind == .photo && !$0.isRestricted } }
    var body: some View {
        ScrollView {
            if photos.isEmpty { EmptyFold(title: "No photos yet", message: "Add some in your library first.").padding(.top, 60) } else {
                Text(collage ? "Choose 2 to 10 photos." : "Choose a photo.").font(.subheadline).foregroundStyle(Color.inkSoft).padding(.vertical, 8); ItemGrid(items: photos, selecting: true, selection: $selection)
            }
        }.foregroundStyle(Color.ink).paperBackground().navigationTitle(collage ? "Collage" : "Edit a photo").navigationBarTitleDisplayMode(.inline)
        .toolbar { if collage { ToolbarItem(placement: .confirmationAction) { Button("Next") { making = true }.disabled(!(2...10).contains(selection.count)) } } }
        .onChange(of: selection) { old, new in if !collage, let i = new.first { editing = photos.first { $0.id == i }; selection = [] } else if new.count > 10 { selection = old; Haptic.refuse() } }
        .fullScreenCover(item: $editing) { EditorView(item: $0) }.fullScreenCover(isPresented: $making, onDismiss: { selection = [] }) { CollageView(items: photos.filter { selection.contains($0.id) }) }
    }
}
