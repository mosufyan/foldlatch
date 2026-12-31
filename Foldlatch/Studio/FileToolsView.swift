import AVKit
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

/// Chooses items from the vault for a tool.
struct VaultPicker<Next: View>: View {
    @Environment(VaultStore.self) private var store
    let title: String, hint: String, range: ClosedRange<Int>, fits: (VaultItem) -> Bool
    @ViewBuilder let next: ([VaultItem]) -> Next
    @State private var selection: Set<UUID> = []
    @State private var chosen: Chosen?
    private struct Chosen: Identifiable { let id = UUID(), items: [VaultItem] }
    private var items: [VaultItem] { store.visible.filter { !$0.isRestricted && fits($0) } }
    var body: some View {
        ScrollView {
            if items.isEmpty { EmptyFold(title: "Nothing to use here yet", message: "Add something to your library first.").padding(.top, 60) } else { Text(hint).font(.subheadline).foregroundStyle(Color.inkSoft).multilineTextAlignment(.center).padding(); ItemGrid(items: items, selecting: true, selection: $selection) }
        }.foregroundStyle(Color.ink).paperBackground().navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .toolbar { if range.upperBound > 1 { ToolbarItem(placement: .confirmationAction) { Button("Next") { go() }.disabled(!range.contains(selection.count)) } } }
        .onChange(of: selection) { old, new in if range.upperBound == 1, !new.isEmpty { go() } else if new.count > range.upperBound { selection = old; Haptic.refuse() } }
        .fullScreenCover(item: $chosen, onDismiss: { selection = [] }) { next($0.items) }
    }
    private func go() { chosen = .init(items: items.filter { selection.contains($0.id) }) }
}

// MARK: PDF

struct PDFStudio: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let items: [VaultItem]
    @State private var files: [PDFDocument] = []
    @State private var pages: [PDFWork.Page] = []
    @State private var shown: [UUID: CGImage] = [:]
    @State private var kind = PDFWork.Kind.keep
    @State private var name = "Document"
    @State private var hiding: PDFWork.Page?
    @State private var signing: PDFWork.Page?
    @State private var cropping: PDFWork.Page?
    @State private var finishing = false
    @State private var saved: String?
    @State private var locked: (item: Int, data: Data)?
    /// The file whose password was wrong, asked for again once that's been read.
    @State private var again: (item: Int, data: Data)?
    @State private var password = ""
    @State private var failure: Failure?
    @State private var busy = true
    /// Set once every chosen file is in. Until then there's no saving, so a document is never missing files without a word.
    @State private var start: Start?
    @State private var leaving = false
    @State private var last: (output: PDFOutput, extras: PDFWork.Extras, locked: Bool)?
    @State private var missing: Missing?
    private struct Start: Equatable { let name: String, kind: PDFWork.Kind, pages: [PDFWork.Page] }
    /// A finished document waiting for a decision, because some words to black out weren't in it.
    private struct Missing { let words: [String], data: Data, output: PDFOutput, extras: PDFWork.Extras }
    private var changed: Bool { start.map { $0 != Start(name: name, kind: kind, pages: pages) } ?? false }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    TextField("Name", text: $name).font(.headline).padding(12).background(Color.sheet, in: .rect(cornerRadius: 12)).accessibilityIdentifier("pdf-name")
                    Picker("Kind", selection: $kind) { ForEach(PDFWork.Kind.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented); Text(kind.note).font(.footnote).foregroundStyle(Color.inkSoft)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 16)], spacing: 20) { ForEach(Array(pages.enumerated()), id: \.element.id) { n, p in card(n, p) } }
                }.padding()
            }.foregroundStyle(Color.ink).paperBackground().navigationTitle(String.inflect("^[\(pages.count) page](inflect: true)")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { if changed { leaving = true } else { dismiss() } } }; ToolbarItem(placement: .confirmationAction) { Button("Save") { finishing = true }.disabled(pages.isEmpty || busy || start == nil) } }
            .sheet(isPresented: $finishing) { PDFSaveSheet(pages: pages.count, cropped: pages.count { $0.crop != nil }, last: last) { o, x in save(o, x) } }
            .confirmationDialog("Leave without saving?", isPresented: $leaving, titleVisibility: .visible) { Button("Discard changes", role: .destructive) { dismiss() }; Button("Keep editing", role: .cancel) {} }

            .alert("Some words weren’t found", isPresented: .init(get: { missing != nil }, set: { if !$0 { missing = nil } }), presenting: missing) { m in
                Button("Go back", role: .cancel) { finishing = true }
                Button("Save anyway") { busy = true; Task { await keep(m.data, m.output, m.extras) } }
            } message: { m in Text("Nothing was blacked out for \(m.words.map { "“\($0)”" }.formatted(.list(type: .and))). Nothing is saved yet. Check the spelling, or look for it on the pages and cover it with Hide something.") }
            .onChange(of: failure == nil) { if failure == nil, let a = again { again = nil; Task { try? await Task.sleep(for: .milliseconds(350)); locked = a } } } // once the first message has left the screen
            .fullScreenCover(item: $signing) { p in PDFSign(image: { await picture(p, 1800) }, marks: p.marks) { m in if let k = at(p) { pages[k].marks = m } } }
            .fullScreenCover(item: $cropping) { p in PDFCrop(image: { await picture(p, 1800) }, crop: p.crop ?? CGRect(x: 0, y: 0, width: 1, height: 1)) { c in if let k = at(p) { withAnimation(.snappy) { pages[k].crop = c } } } }
            .overlay(alignment: .bottom) { if let saved { Label(saved, systemImage: "checkmark.circle.fill").font(.subheadline.weight(.semibold)).padding(.horizontal, 18).padding(.vertical, 12).glassEffect(in: .capsule).padding(.bottom, 24).transition(.move(edge: .bottom).combined(with: .opacity)) } }
            .overlay { if busy { ProgressView().controlSize(.large).padding(30).glassEffect(in: .rect(cornerRadius: 20)) } }
            .fullScreenCover(item: $hiding) { p in PDFHide(image: { await picture(p, 1800) }, covers: p.covers) { c in if let k = pages.firstIndex(where: { $0.id == p.id }) { pages[k].covers = c; draw(pages[k]) } } }
            .alert("This PDF has a password", isPresented: .init(get: { locked != nil }, set: { if !$0, locked != nil { locked = nil } })) { SecureField("Password", text: $password); Button("Open") { unlock() }; Button("Cancel", role: .cancel) { password = ""; dismiss() } } message: { Text("The copy you save here won’t need it. Your vault protects it instead.") }
        }.failureAlert($failure).interactiveDismissDisabled().task { if files.isEmpty { await load(0) } }
    }
    private func card(_ n: Int, _ p: PDFWork.Page) -> some View {
        VStack(spacing: 8) {
            ZStack { if let i = shown[p.id] { Image(decorative: i, scale: 1).resizable().scaledToFit().overlay { GeometryReader { g in ForEach(Array(p.covers.enumerated()), id: \.offset) { _, c in Rectangle().fill(.black).frame(width: c.width * g.size.width, height: c.height * g.size.height).position(x: c.midX * g.size.width, y: c.midY * g.size.height) } } }.overlay { MarkLayer(marks: p.marks) }.overlay { CropShade(crop: p.crop) } } else { Color.white.aspectRatio(0.71, contentMode: .fit) } }.shadow(color: .black.opacity(0.15), radius: 5, y: 3)
            HStack(spacing: 0) {
                Text("\(n + 1)").font(.subheadline.weight(.semibold)).monospacedDigit(); Spacer()
                Menu("Page \(n + 1) options", systemImage: "ellipsis.circle") {
                    Button("Fill and sign", systemImage: "signature") { signing = p }; Button("Hide something", systemImage: "eye.slash") { hiding = p }; Button("Crop", systemImage: "crop") { cropping = p }
                    Button("Turn", systemImage: "rotate.right") { if let k = at(p) { turn(k) } }
                    if n > 0 { Button("Move earlier", systemImage: "arrow.left") { withAnimation { pages.swapAt(n, n - 1) } }; Button("Move to the start", systemImage: "arrow.left.to.line") { withAnimation { pages.insert(pages.remove(at: n), at: 0) } } }; if n < pages.count - 1 { Button("Move later", systemImage: "arrow.right") { withAnimation { pages.swapAt(n, n + 1) } } }
                    Button("Leave this page out", systemImage: "trash", role: .destructive) { withAnimation { pages.removeAll { $0.id == p.id } } }
                }.labelStyle(.iconOnly).font(.title3).frame(minWidth: 44, minHeight: 36)
            }
        }.accessibilityElement(children: .contain).accessibilityLabel("Page \(n + 1)").task(id: p.id) { if shown[p.id] == nil { draw(p) } }
    }
    /// Turning keeps what was hidden, cropped and added in the same place on the page, and signatures the same size.
    private func turn(_ k: Int) {
        let a = shown[pages[k].id].map { CGFloat($0.width) / CGFloat(max(1, $0.height)) } ?? 0.71, r = { (c: CGRect) in CGRect(x: 1 - c.maxY, y: c.minX, width: c.height, height: c.width) }
        pages[k].turns = (pages[k].turns + 1) % 4; pages[k].covers = pages[k].covers.map(r); pages[k].crop = pages[k].crop.map(r)
        pages[k].marks = pages[k].marks.map { m in var m = m; let w = m.frame.width * a, h = m.frame.height / a, cx = 1 - m.frame.midY, cy = m.frame.midX; m.frame = CGRect(x: min(max(0, cx - w / 2), max(0, 1 - w)), y: min(max(0, cy - h / 2), max(0, 1 - h)), width: w, height: h); return m }
        draw(pages[k])
    }
    private func at(_ p: PDFWork.Page) -> Int? { pages.firstIndex { $0.id == p.id } }
    private func picture(_ p: PDFWork.Page, _ side: CGFloat) async -> CGImage? { let f = files; return await MediaTools.work { guard let q = f[p.file].page(at: p.page)?.copy() as? PDFPage else { return nil }; q.rotation = (q.rotation + p.turns * 90) % 360; return PDFWork.image(q, side: side) } }
    private func draw(_ p: PDFWork.Page) { Task { shown[p.id] = await picture(p, 420) } }
    private func load(_ from: Int) async {
        busy = true; defer { busy = false }
        do {
            let photos = items.allSatisfy { $0.kind == .photo }; if photos, items.count > 0, from == 0 { name = "Photos \(Date.now.formatted(date: .abbreviated, time: .omitted))" } else if let f = items.first, from == 0 { name = (f.filename as NSString).deletingPathExtension }
            for k in from..<items.count {
                let d = try await store.data(items[k])
                if items[k].kind == .photo { guard let p = await MediaTools.work({ PDFWork.pages(from: [d]) })?.first, let f = PDFDocument(data: p) else { throw unread(items[k]) }; add(f) }
                else if PDFWork.isOffice(items[k].utType) { let pdf = try await store.withCopy(of: items[k]) { u, _ in try await OfficePrinter.pdf(u) }; guard let f = PDFDocument(data: pdf) else { throw unread(items[k]) }; add(f) }
                else if PDFWork.isLocked(d) { locked = (k, d); return } else if let f = PDFWork.open(d) { add(f) } else { throw unread(items[k]) }
            }
            start = Start(name: name, kind: kind, pages: pages)
        } catch { failure = .init(error) }
    }
    private func unread(_ i: VaultItem) -> Failure.Problem { .init("“\(i.filename)” couldn’t be read, so this document can’t be saved. Start again without it.") }
    private func add(_ f: PDFDocument) { files.append(f); pages += (0..<f.pageCount).map { .init(file: files.count - 1, page: $0) } }
    private func unlock() { guard let l = locked else { return }; let p = password; password = ""; locked = nil; if let f = PDFWork.open(l.data, password: p) { add(f); Task { await load(l.item + 1) } } else { again = l; failure = .init("That password didn’t open it. Try again.") } }
    private func save(_ output: PDFOutput, _ x: PDFWork.Extras) {
        busy = true; let p = pages, f = files, k = kind
        Task {
            defer { busy = false }
            guard let made = await MediaTools.work({ PDFWork.build(p, f, k).flatMap { PDFWork.finish($0, p, x, k) } }) else { failure = .init(VaultError.unsupported); return }
            guard made.missing.isEmpty else {
                try? await Task.sleep(for: .milliseconds(500)) // the sheet has to be gone before a message can show
                var kept = x; kept.password = ""; last = (output, kept, !x.password.isEmpty); Haptic.refuse(); missing = .init(words: made.missing, data: made.data, output: output, extras: x); return
            }
            await keep(made.data, output, x)
        }
    }
    private func keep(_ made: Data, _ output: PDFOutput, _ x: PDFWork.Extras) async {
        defer { busy = false }; let base = name.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "/", with: "-"), n = base.isEmpty ? "Document" : base, album = items.first?.albumID
        do {
            let lock = { (d: Data) throws -> Data in x.password.isEmpty ? d : try PDFWork.protect(d, password: x.password) ?? { throw VaultError.unsupported }() }
            var new: [VaultItem] = []
            switch output {
            case .one: new.append(try await store.add(.init(file: TemporaryCopy.write(try lock(made), "x.pdf"), name: "\(n).pdf"), to: album))
            case .pages:
                guard let parts = await MediaTools.work({ PDFWork.split(made) }) else { throw VaultError.unsupported }
                for (i, d) in parts.enumerated() { new.append(try await store.add(.init(file: TemporaryCopy.write(try lock(d), "x.pdf"), name: "\(n) page \(i + 1).pdf"), to: album)) }
            case .pictures:
                guard let pics = await MediaTools.work({ PDFWork.pictures(made) }) else { throw VaultError.unsupported }
                for (i, d) in pics.enumerated() { new.append(try await store.add(picture: d, name: "\(n) page \(i + 1).jpg", type: .jpeg, to: album)) }
            case .words:
                let t = await MediaTools.work { PDFWork.text(made) }; guard !t.isEmpty else { throw Failure.Problem("No words were found on these pages.") }
                new.append(try await store.add(.init(file: TemporaryCopy.write(Data(t.utf8), "x.txt"), name: "\(n).txt"), to: album))
            }
            for m in new { try store.shelter(m, for: items) }
            Haptic.unfold(); withAnimation(.snappy) { saved = new.count == 1 ? "Saved to your vault" : "\(new.count) files saved to your vault" }
            try? await Task.sleep(for: .seconds(1.1)); dismiss()
        } catch { failure = .init(error) }
    }
}

private struct PDFHide: View {
    @Environment(\.dismiss) private var dismiss
    let image: () async -> CGImage?
    @State var covers: [CGRect]
    let done: ([CGRect]) -> Void
    @State private var shown: CGImage?
    @State private var drawing: CGRect?
    var body: some View {
        NavigationStack {
            VStack {
                Text("Drag over anything private. The words under a box are erased from the saved copy.").font(.subheadline).foregroundStyle(Color.inkSoft).multilineTextAlignment(.center).padding(.horizontal)
                if let shown { Image(decorative: shown, scale: 1).resizable().scaledToFit().overlay { GeometryReader { g in
                    let all = covers + (drawing.map { [$0] } ?? []); ForEach(Array(all.enumerated()), id: \.offset) { _, c in Rectangle().fill(.black).frame(width: c.width * g.size.width, height: c.height * g.size.height).position(x: c.midX * g.size.width, y: c.midY * g.size.height) }
                    Color.white.opacity(0.001).gesture(DragGesture(minimumDistance: 4).onChanged { v in drawing = CGRect(x: min(v.startLocation.x, v.location.x) / g.size.width, y: min(v.startLocation.y, v.location.y) / g.size.height, width: abs(v.translation.width) / g.size.width, height: abs(v.translation.height) / g.size.height).intersection(CGRect(x: 0, y: 0, width: 1, height: 1)) }.onEnded { _ in if let d = drawing, !d.isNull { covers.append(d); Haptic.tap() }; drawing = nil })
                } }.shadow(radius: 6).padding().accessibilityLabel("The page").accessibilityIdentifier("pdf-page") } else { Spacer(); ProgressView(); Spacer() }
                Button("Find private details", systemImage: "sparkle.magnifyingglass") { guard let shown else { return }; Task { let f = await MediaTools.work { MediaTools.details(shown) }; let r = (f[.numbers] ?? []) + (f[.codes] ?? []); covers += r.filter { n in !covers.contains(n) }; r.isEmpty ? Haptic.refuse() : Haptic.crease() } }.frame(minHeight: 44)
            }.frame(maxWidth: .infinity, maxHeight: .infinity).foregroundStyle(Color.ink).paperBackground().navigationTitle("Hide").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }; ToolbarItem(placement: .topBarTrailing) { Button("Undo", systemImage: "arrow.uturn.backward") { covers.removeLast() }.disabled(covers.isEmpty) }; ToolbarItem(placement: .confirmationAction) { Button("Done") { done(covers); dismiss() } } }
        }.task { shown = await image() }
    }
}

// MARK: Video

struct VideoStudio: View {
    enum Tool: String, CaseIterable, Identifiable {
        case trim, looks, adjust, crop, speed, faces, text, captions, sound
        var id: Self { self }
        var title: String { rawValue.capitalized }
        var icon: String {
            switch self {
            case .trim: "timeline.selection"; case .looks: "camera.filters"; case .adjust: "slider.horizontal.3"; case .crop: "crop.rotate"
            case .speed: "gauge.with.dots.needle.67percent"; case .faces: "person.crop.circle.badge.xmark"; case .text: "textformat"; case .captions: "captions.bubble"; case .sound: "speaker.wave.2"
            }
        }
    }
    /// Light and colour that play smoothly on every frame. Noise reduction is left to photos: it's too slow for video.
    static let adjusts: [Adjust] = [.exposure, .brilliance, .highlights, .shadows, .contrast, .brightness, .blackPoint, .saturation, .vibrance, .warmth, .tint, .sharpness, .definition, .vignette, .grain]
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let item: VaultItem
    @State private var player: VaultPlayer?
    @State private var strip: [CGImage] = []
    @State private var looks: [Look: CGImage] = [:]
    @State private var length = 0.0
    @State private var c = VideoWork.Change()
    @State private var start = VideoWork.Change()
    @State private var tool = Tool.trim
    /// The turned picture's size, so the crop frame sits exactly over it.
    @State private var turned: CGSize = .zero
    @State private var adjust = Adjust.exposure
    @State private var grader = VideoGrader(.init())
    @State private var playing = false
    @State private var now = 0.0
    @State private var failure: Failure?
    @State private var saving: String?
    @State private var leaving = false
    @State private var notice: String?
    @State private var hearing = false
    @State private var listening: Task<Void, Never>?
    private let clock = Timer.publish(every: 0.1, on: .main, in: .common).autoconnect()
    var body: some View {
        VStack(spacing: 0) {
            top
            ZStack {
                if let player { PlayerSurface(player: player.player).onTapGesture { toggle() }.accessibilityLabel(playing ? "Pause" : "Play").accessibilityAddTraits(.isButton) } else { ProgressView().tint(.white) }
                if tool == .crop, turned.width > 0 { GeometryReader { g in
                    let k = min(g.size.width / turned.width, g.size.height / turned.height), w = turned.width * k, h = turned.height * k
                    CropFrame(box: Binding(get: { VideoGrader.clamp(c.box) ?? centered() }, set: { c.box = $0 })).frame(width: w, height: h).position(x: g.size.width / 2, y: g.size.height / 2)
                } }
                if player != nil, !playing { Image(systemName: "play.fill").font(.system(size: 30)).padding(22).background(.black.opacity(0.45), in: .circle).allowsHitTesting(false).accessibilityHidden(true) }
                if let notice { Text(notice).font(.subheadline.weight(.medium)).padding(.horizontal, 16).padding(.vertical, 10).background(.ultraThinMaterial, in: .capsule).frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 14).transition(.opacity) }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).padding(.horizontal, 12)
            if length > 0 {
                Text("\(time(now)) of \(time(length))").font(.caption.weight(.medium)).monospacedDigit().foregroundStyle(.white.opacity(0.6)).padding(.top, 8)
                panel.frame(maxWidth: 640).frame(minHeight: 132)
            }
            tools
        }
        .background(Color.black.ignoresSafeArea()).foregroundStyle(.white).tint(.studio).environment(\.colorScheme, .dark).statusBarHidden()
        .overlay { if let saving { ZStack { Color.black.opacity(0.7).ignoresSafeArea(); VStack(spacing: 14) { ProgressView().controlSize(.large).tint(.white); Text(saving) } } } }
        .confirmationDialog("Leave without saving?", isPresented: $leaving, titleVisibility: .visible) { Button("Discard changes", role: .destructive) { dismiss() }; Button("Keep editing", role: .cancel) {} }
        .interactiveDismissDisabled().failureAlert($failure).onDisappear { player?.player.pause(); listening?.cancel() }
        .onReceive(clock) { _ in tick() }
        .onChange(of: c) { old, new in changed(old, new) }
        .onChange(of: tool) { old, new in if old == .crop || new == .crop { Task { await preview(); redraw() } } }
        .task { await load() }
    }

    // MARK: Bars
    private var top: some View {
        HStack {
            Button("Cancel") { if c != start { leaving = true } else { dismiss() } }.frame(minHeight: 44)
            Spacer()
            Button(playing ? "Pause" : "Play", systemImage: playing ? "pause.fill" : "play.fill") { toggle() }.labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44).disabled(player == nil)
            Spacer()
            Menu("Save") {
                Button("Save as a copy", systemImage: "plus.square.on.square") { save(false) }
                Button("Replace the original", systemImage: "arrow.triangle.2.circlepath") { save(true) }
                Button("Save this frame as a photo", systemImage: "photo.badge.plus") { saveFrame() }
                Section("The saved video never carries the place, camera or date it was filmed. If you replace the original, it goes to the trash for 30 days.") {}
            }.fontWeight(.semibold).frame(minHeight: 44).disabled(length == 0).accessibilityIdentifier("video-save")
        }.buttonStyle(.plain).padding(.horizontal, 16)
    }
    /// All eight in one row where they fit, so none is hidden off the edge; a row that scrolls on the smallest screens.
    private var tools: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) { toolButtons(fill: true) }.padding(.horizontal, 6)
            ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 2) { toolButtons(fill: false) }.padding(.horizontal, 10) }.scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        }.dynamicTypeSize(...DynamicTypeSize.accessibility1).padding(.bottom, 4)
    }
    @ViewBuilder private func toolButtons(fill: Bool) -> some View {
                ForEach(Tool.allCases) { t in
                    Button { withAnimation(.snappy(duration: 0.2)) { tool = t }; Haptic.select() } label: {
                        VStack(spacing: 5) { Image(systemName: t.icon).font(.system(size: 19)).frame(height: 24); Text(t.title).font(.caption2.weight(.medium)).lineLimit(1).fixedSize() }
                            .frame(minWidth: 46, maxWidth: fill ? .infinity : nil, minHeight: 54).foregroundStyle(tool == t ? Color.studio : .white.opacity(used(t) ? 0.95 : 0.6))
                            .overlay(alignment: .topTrailing) { if used(t), tool != t { Circle().fill(Color.studio).frame(width: 6, height: 6).offset(x: -6, y: 4) } }
                    }.buttonStyle(.plain).accessibilityAddTraits(tool == t ? .isSelected : []).accessibilityIdentifier("vtool-\(t.rawValue)")
                }
    }
    /// A dot marks each tool that has changed something, so nothing is forgotten before saving.
    private func used(_ t: Tool) -> Bool {
        switch t {
        case .trim: c.start > 0.05 || c.end < length - 0.05 || c.size != .same
        case .looks: c.grade.look != .none
        case .adjust: Self.adjusts.contains { c.grade[$0] != 0 }
        case .crop: c.frame != .original || c.box != nil || c.turns % 4 != 0 || c.mirror
        case .speed: c.speed != 1
        case .faces: c.faces
        case .text: !c.words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .captions: !c.captions.isEmpty
        case .sound: c.silent || c.volume != 1 || c.fadeIn || c.fadeOut
        }
    }

    // MARK: Panels
    @ViewBuilder private var panel: some View {
        VStack(spacing: 12) {
            switch tool {
            case .trim:
                TrimBar(strip: strip, length: length, start: $c.start, end: $c.end) { t in seek(t) }.frame(height: 56)
                HStack { Text("\(time(c.start)) to \(time(c.end)), \(time((c.end - c.start) / c.speed)) long").font(.subheadline).monospacedDigit().foregroundStyle(.white.opacity(0.8)); Spacer() }
                HStack(spacing: 12) { Text("Size").font(.subheadline); Picker("Size", selection: $c.size) { ForEach(VideoWork.Size.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented) }
            case .looks:
                strip { ForEach(Look.allCases) { l in
                    Button { c.grade.look = l; c.grade.strength = 1; Haptic.select() } label: {
                        VStack(spacing: 5) {
                            Group { if let i = looks[l] { Image(decorative: i, scale: 1).resizable().scaledToFill() } else { Color.white.opacity(0.1) } }.frame(width: 60, height: 60).clipShape(FoldedSheet(fold: 12, radius: 8)).contentShape(.rect)
                                .overlay { if c.grade.look == l { FoldedSheet(fold: 12, radius: 8).stroke(Color.studio, lineWidth: 2.5) } }
                            Text(l.title).font(.caption2).foregroundStyle(c.grade.look == l ? .white : .white.opacity(0.65))
                        }
                    }.buttonStyle(.plain).accessibilityLabel(l.title).accessibilityAddTraits(c.grade.look == l ? .isSelected : []).accessibilityIdentifier("vlook-\(l.rawValue)")
                } }
                if c.grade.look != .none { StudioSlider(title: "Strength", value: $c.grade.strength, range: 0...1, plain: 1) {} }
            case .adjust:
                strip { ForEach(Self.adjusts) { a in Button { adjust = a; Haptic.select() } label: { knob(a.icon, a.title, c.grade[a], on: adjust == a) }.buttonStyle(.plain).accessibilityLabel(a.title).accessibilityValue("\(Int(c.grade[a] * 100))").accessibilityAddTraits(adjust == a ? .isSelected : []) } }
                StudioSlider(title: adjust.title, value: $c.grade[adjust], range: adjust.range) {}
            case .crop:
                strip { ForEach(VideoWork.Frame.allCases) { f in chip(f.title, on: c.box == nil && c.frame == f) { c.box = nil; c.frame = f } }; if c.box != nil { chip("Custom", on: true) {} } }
                hint("Drag the edges or corners to crop.", "crop")
                HStack(spacing: 10) {
                    wide("Turn left", "rotate.left") { c.turns = (c.turns + 3) % 4 }
                    wide("Turn right", "rotate.right") { c.turns = (c.turns + 1) % 4 }
                    wide("Mirror", "arrow.left.and.right.righttriangle.left.righttriangle.right", on: c.mirror) { c.mirror.toggle() }
                }
            case .speed:
                HStack(spacing: 8) { ForEach(VideoWork.speeds, id: \.self) { s in chip(s < 1 ? "\(s.formatted())×" : "\(Int(s))×", on: c.speed == s) { c.speed = s } } }
                hint(c.speed < 1 ? "Slow motion. Voices keep their own pitch." : c.speed > 1 ? "Sped up. Voices keep their own pitch." : "Normal speed.", c.speed < 1 ? "tortoise" : "hare")
            case .faces:
                Toggle(isOn: $c.faces) { Label("Hide every face", systemImage: "person.crop.circle.badge.xmark") }.accessibilityIdentifier("video-faces")
                Text("Found and blurred in every frame, on this phone, and kept hidden for a moment after a face turns away. Play it through before you share: a face that's tiny, side-on or covered can be missed.").font(.footnote).foregroundStyle(.white.opacity(0.65)).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            case .text:
                TextField("Add a title or caption", text: $c.words).submitLabel(.done).padding(.horizontal, 14).padding(.vertical, 10).background(.white.opacity(0.12), in: .rect(cornerRadius: 12)).accessibilityIdentifier("video-words")
                HStack(spacing: 8) { ForEach(VideoWork.Style.allCases) { s in chip(s.title, on: c.style == s) { c.style = s } }; Spacer(minLength: 0) }
                HStack(spacing: 8) { ForEach(VideoWork.Place.allCases) { p in chip(p.title, on: c.place == p) { c.place = p } }; Spacer(minLength: 0) }
            case .captions:
                if c.captions.isEmpty {
                    Button { listen() } label: { Label(hearing ? "Listening…" : "Make captions from speech", systemImage: hearing ? "waveform" : "captions.bubble").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).tint(Color.studio).foregroundStyle(.black).disabled(hearing).accessibilityIdentifier("video-captions")
                } else {
                    ScrollView { VStack(alignment: .leading, spacing: 6) { ForEach($c.captions) { $line in HStack(alignment: .firstTextBaseline, spacing: 10) { Text(Duration.seconds(line.start).formatted(.time(pattern: .minuteSecond))).font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.55)); TextField("", text: $line.text).font(.subheadline) } } } }.frame(maxHeight: 120)
                    Button("Remove captions", role: .destructive) { c.captions = [] }.font(.subheadline)
                }
                hint("Worked out on this phone. The sound is never sent anywhere. Tap a line to correct it.", "lock")
            case .sound:
                Toggle(isOn: $c.silent) { Label("Remove the sound", systemImage: "speaker.slash") }
                if !c.silent {
                    StudioSlider(title: "Volume", value: $c.volume, range: 0...1, plain: 1) {}
                    HStack(spacing: 10) { wide("Fade in", "waveform.path.ecg", on: c.fadeIn) { c.fadeIn.toggle() }; wide("Fade out", "waveform.path", on: c.fadeOut) { c.fadeOut.toggle() } }
                }
            }
        }.padding(.horizontal, 16).padding(.vertical, 10).frame(maxWidth: .infinity).dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }
    private func strip<C: View>(@ViewBuilder _ c: () -> C) -> some View { ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 8) { c() } }.scrollBounceBehavior(.basedOnSize, axes: .horizontal) }
    /// The chosen shape's frame, as a box, so dragging starts from what's shown.
    private func centered() -> CGRect {
        guard let r = c.frame.ratio, turned.width > 0 else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
        let k = turned.width / turned.height
        return k > r ? CGRect(x: (1 - r / k) / 2, y: 0, width: r / k, height: 1) : CGRect(x: 0, y: (1 - k / r) / 2, width: 1, height: k / r)
    }
    private func hint(_ t: String, _ i: String) -> some View { Label(t, systemImage: i).font(.subheadline).foregroundStyle(.white.opacity(0.75)).frame(maxWidth: .infinity, minHeight: 34, alignment: .leading) }
    private func chip(_ t: String, on: Bool, _ a: @escaping () -> Void) -> some View {
        Button { a(); Haptic.select() } label: { Text(t).font(.subheadline.weight(.medium)).padding(.horizontal, 14).frame(minHeight: 36).background(on ? Color.studio : .white.opacity(0.14), in: .capsule).foregroundStyle(on ? .black : .white) }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
    private func wide(_ t: String, _ i: String, on: Bool = false, _ a: @escaping () -> Void) -> some View {
        Button { a(); Haptic.select() } label: { Label(t, systemImage: i).font(.subheadline.weight(.medium)).labelStyle(.titleAndIcon).frame(maxWidth: .infinity, minHeight: 44).background(on ? Color.studio : .white.opacity(0.14), in: .rect(cornerRadius: 12)).foregroundStyle(on ? .black : .white) }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
    private func knob(_ i: String, _ t: String, _ v: Double, on: Bool) -> some View {
        VStack(spacing: 5) {
            ZStack {
                Circle().stroke(.white.opacity(0.2), lineWidth: 2)
                Circle().trim(from: 0, to: abs(v)).stroke(Color.studio, style: .init(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(-90)).scaleEffect(x: v < 0 ? -1 : 1)
                if on, v != 0 { Text("\(Int((v * 100).rounded()))").font(.footnote.weight(.semibold)).monospacedDigit() } else { Image(systemName: i).font(.system(size: 16)) }
            }.frame(width: 46, height: 46)
            Text(t).font(.caption2).lineLimit(1).fixedSize()
        }.foregroundStyle(on ? .white : .white.opacity(0.65)).frame(minWidth: 62).padding(.vertical, 2)
    }

    // MARK: Playing
    private func load() async {
        do {
            let p = try VaultPlayer(reader: store.files.reader(item.blobID), type: item.utType); player = p; guard let a = p.player.currentItem?.asset else { throw VaultError.unsupported }
            length = try await a.load(.duration).seconds; guard length.isFinite, length > 0 else { length = 0; throw VaultError.unsupported }; c.end = length; start = c
            p.player.currentItem?.audioTimePitchAlgorithm = .spectral; await preview()
            let g = AVAssetImageGenerator(asset: a); g.appliesPreferredTrackTransform = true; g.maximumSize = CGSize(width: 240, height: 240)
            for k in 0..<8 { if let i = try? await g.image(at: CMTime(seconds: length * (Double(k) + 0.5) / 8, preferredTimescale: 600)).image { strip.append(i) } }
            if let still = strip.count > 3 ? strip[3] : strip.first {
                looks = await Task.detached { let r = PhotoRenderer(still); return Dictionary(uniqueKeysWithValues: Look.allCases.compactMap { l in var e = PhotoEdit(); e.look = l; return r.picture(e, max: 140).map { (l, $0) } }) }.value
            }
        } catch { failure = .init(error) }
    }
    /// Plays through the same drawing the saved video will use.
    private func preview() async {
        guard let p = player, let a = p.player.currentItem?.asset else { return }
        let whole = tool == .crop; grader.set(c); grader.showWhole(whole)
        if let comp = try? await VideoWork.composition(a, grader, c, whole: whole) { p.player.currentItem?.videoComposition = comp; if whole { turned = comp.renderSize } }
    }
    /// A paused player doesn't draw again by itself, so hand it the same drawing once more.
    private func redraw() { guard !playing, let i = player?.player.currentItem, let comp = i.videoComposition?.mutableCopy() as? AVVideoComposition else { return }; i.videoComposition = comp }
    private func changed(_ old: VideoWork.Change, _ new: VideoWork.Change) {
        grader.set(new); player?.player.volume = new.silent ? 0 : Float(new.volume)
        if playing, old.speed != new.speed { player?.player.rate = Float(new.speed) }
        if old.turns != new.turns, new.box != nil { c.box = nil; return }
        if old.frame != new.frame || old.turns != new.turns || (old.box == nil) != (new.box == nil) && tool != .crop { Task { await preview(); redraw() } } else if old.start == new.start, old.end == new.end { redraw() }
    }
    private func listen() {
        hearing = true; let i = item, from = c.start, to = c.end
        listening = Task { defer { hearing = false }
            do { let lines = try await store.withCopy(of: i) { u, dir in try await Captions.make(u, in: dir, start: from, end: to) }; c.captions = lines; Haptic.unfold() }
            catch is CancellationError {} catch { failure = .init(error) } }
    }
    private func toggle() {
        guard let p = player?.player else { return }
        if playing { p.pause(); playing = false } else { if now >= c.end - 0.1 || now < c.start { seek(c.start) }; p.playImmediately(atRate: Float(c.speed)); playing = true }
        Haptic.tap()
    }
    private func seek(_ t: Double) { player?.player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero); now = t }
    /// Keeps the time shown, and plays the trimmed part round and round.
    private func tick() {
        guard let p = player?.player else { return }; let t = p.currentTime().seconds; if t.isFinite { now = t }
        if playing, now >= c.end - 0.05 { seek(c.start); p.playImmediately(atRate: Float(c.speed)) }
    }
    private func time(_ s: Double) -> String { Duration.seconds(max(0, s)).formatted(.time(pattern: .minuteSecond(padMinuteToLength: 1, fractionalSecondsLength: 1))) }
    private func show(_ s: String) { withAnimation { notice = s }; Task { try? await Task.sleep(for: .seconds(2.2)); withAnimation { if notice == s { notice = nil } } } }

    // MARK: Saving
    private func save(_ replace: Bool) {
        saving = "Making your video"; player?.player.pause(); playing = false; let c = c, base = (item.filename as NSString).deletingPathExtension
        Task {
            defer { saving = nil }
            do {
                let out = try await store.withCopy(of: item) { u, _ in let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), to = dir.appending(path: "x.mp4"); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete]); do { try await VideoWork.export(u, to: to, c) } catch { try? FileManager.default.removeItem(at: dir); throw error }; return to }
                defer { try? FileManager.default.removeItem(at: out.deletingLastPathComponent()) }
                let new = try await store.add(.init(file: out, name: replace ? "\(base).mp4" : "\(base) edited.mp4"), to: item.albumID); try store.inherit(new.id, from: item, replacing: replace); Haptic.unfold(); dismiss()
            } catch { failure = .init(error) }
        }
    }
    /// The frame on screen, with every change, as a photo. Drawn afresh, because while cropping the screen shows the parts being cut off too. It carries nothing from the video file.
    private func saveFrame() {
        guard let p = player?.player, let a = p.currentItem?.asset else { return }
        p.pause(); playing = false; saving = "Saving this frame"; let at = p.currentTime(), c = c, still = grader.twin(c), base = (item.filename as NSString).deletingPathExtension
        Task {
            defer { saving = nil }
            do {
                let g = AVAssetImageGenerator(asset: a); g.appliesPreferredTrackTransform = true; g.videoComposition = try await VideoWork.composition(a, still, c); g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
                let i = CIImage(cgImage: try await g.image(at: at).image).settingProperties([:])
                guard let d = PhotoRenderer.context.heifRepresentation(of: i, format: .RGBA8, colorSpace: PhotoRenderer.wide, options: [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.93]) else { throw VaultError.unsupported }
                let new = try await store.add(picture: d, name: "\(base) frame.heic", type: .heic, to: item.albumID); try store.inherit(new.id, from: item, replacing: false); Haptic.unfold(); show("Saved to your library")
            } catch { failure = .init(error) }
        }
    }
}

/// Shows a player's picture with nothing on top, for the editing studio.
struct PlayerSurface: UIViewRepresentable {
    let player: AVPlayer
    final class Surface: UIView { override class var layerClass: AnyClass { AVPlayerLayer.self }; var shown: AVPlayerLayer { layer as! AVPlayerLayer } }
    func makeUIView(context: Context) -> Surface { let v = Surface(); v.shown.player = player; v.shown.videoGravity = .resizeAspect; v.backgroundColor = .black; return v }
    func updateUIView(_ v: Surface, context: Context) { if v.shown.player !== player { v.shown.player = player } }
}

struct TrimBar: View {
    let strip: [CGImage], length: Double
    @Binding var start: Double
    @Binding var end: Double
    let seek: (Double) -> Void
    @State private var from: Double?
    private var least: Double { min(0.5, length) }
    var body: some View {
        GeometryReader { g in
            let w = g.size.width - 32, a = w * start / length, b = w * end / length
            ZStack(alignment: .leading) {
                HStack(spacing: 0) { ForEach(Array(strip.enumerated()), id: \.offset) { _, i in Image(decorative: i, scale: 1).resizable().scaledToFill().frame(width: w / CGFloat(max(1, strip.count)), height: g.size.height).clipped() } }.frame(width: w, height: g.size.height).background(.white.opacity(0.1)).clipShape(.rect(cornerRadius: 6)).padding(.leading, 16)
                Rectangle().fill(.black.opacity(0.65)).frame(width: max(0, a)).padding(.leading, 16); Rectangle().fill(.black.opacity(0.65)).frame(width: max(0, w - b)).offset(x: 16 + b)
                Rectangle().strokeBorder(Color.studio, lineWidth: 3).frame(width: max(0, b - a)).offset(x: 16 + a).allowsHitTesting(false)
                handle("Start", "chevron.compact.left", start).offset(x: a).gesture(DragGesture(coordinateSpace: .global).onChanged { v in let f = from ?? start; from = f; start = min(end - least, max(0, f + v.translation.width / w * length)); seek(start) }.onEnded { _ in from = nil; Haptic.tap() }).accessibilityAdjustableAction { start = min(end - least, max(0, start + ($0 == .increment ? 0.5 : -0.5))); seek(start) }
                handle("End", "chevron.compact.right", end).offset(x: 16 + b).gesture(DragGesture(coordinateSpace: .global).onChanged { v in let f = from ?? end; from = f; end = max(start + least, min(length, f + v.translation.width / w * length)); seek(end) }.onEnded { _ in from = nil; Haptic.tap() }).accessibilityAdjustableAction { end = max(start + least, min(length, end + ($0 == .increment ? 0.5 : -0.5))); seek(end) }
            }
        }
    }
    private func handle(_ t: String, _ i: String, _ v: Double) -> some View { RoundedRectangle(cornerRadius: 5).fill(Color.studio).frame(width: 16).overlay { Image(systemName: i).font(.headline).foregroundStyle(.black) }.contentShape(.rect.inset(by: -12)).accessibilityElement().accessibilityLabel(t).accessibilityValue(String(format: "%.1f seconds", v)).accessibilityIdentifier("trim-\(t)") }
}

// MARK: Smaller photos

struct ShrinkView: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let items: [VaultItem]
    @State private var side = 1600
    @State private var limit = 0
    @State private var format = UTType.jpeg
    @State private var done: Int?
    @State private var result: (Int, Int)?
    @State private var failure: Failure?
    var body: some View {
        NavigationStack {
            PaperForm {
                Section {
                    Picker("Size", selection: $limit) { Text("Any size").tag(0); Text("Under 200 KB").tag(200_000); Text("Under 500 KB").tag(500_000); Text("Under 1 MB").tag(1_000_000); Text("Under 2 MB").tag(2_000_000) }.accessibilityIdentifier("shrink-limit")
                    Picker("Longest side", selection: $side) { Text("Original").tag(100_000); Text("Large, 2400").tag(2400); Text("Medium, 1600").tag(1600); Text("Small, 1000").tag(1000) }
                    Picker("Format", selection: $format) { Text("JPEG, works everywhere").tag(UTType.jpeg); Text("HEIC, smallest").tag(UTType.heic); Text("PNG, no loss").tag(UTType.png) }.accessibilityIdentifier("shrink-format")
                } footer: { Text(limit > 0 ? "Each copy is the best quality that fits. Good for forms with a size limit." : "Makes copies and leaves your photos as they are. The copies carry no place, camera or date.") }
                if let r = result { Section { Label("\(r.0.formatted(.byteCount(style: .file))) became \(r.1.formatted(.byteCount(style: .file)))", systemImage: "checkmark") } }
                Button(result != nil ? "Done" : done.map { "\($0) of \(items.count)" } ?? .inflect("Make ^[\(items.count) smaller copy](inflect: true)")) { if result != nil { dismiss() } else { go() } }.buttonStyle(PrimaryButton()).disabled(done != nil && result == nil).listRowInsets(.init()).listRowBackground(Color.clear)
            }.paperBackground().navigationTitle("Smaller copies").navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() }.disabled(done != nil && result == nil) } }
        }.failureAlert($failure).interactiveDismissDisabled(done != nil && result == nil)
    }
    /// "Original" keeps every pixel. Only a photo of more than 80 million is made smaller, so it can't run the phone out of memory.
    nonisolated static func side(_ chosen: Int, _ s: CGSize) -> CGFloat { chosen < 100_000 ? CGFloat(chosen) : (max(s.width, s.height) * min(1, sqrt(80_000_000 / max(1, s.width * s.height)))).rounded(.down) }
    private func go() {
        done = 0; let side = side, t = format, limit = limit
        Task {
            var a = 0, b = 0
            do {
                for (n, i) in items.enumerated() {
                    let d = try await store.data(i); guard let o = await MediaTools.work({ PhotoRenderer(data: d).flatMap { $0.picture(.init(), max: Self.side(side, $0.size)) }.flatMap { limit > 0 ? ImageWork.fit($0, under: limit, type: t) : MediaTools.encode($0, type: t, quality: t == .png ? 1 : 0.8) } }) else { throw VaultError.unsupported }
                    let real = MediaTools.imageType(o) ?? .jpeg; try await store.add(picture: o, name: "\((i.filename as NSString).deletingPathExtension) \(limit > 0 || side < 100_000 ? "small" : "copy").\(real.preferredFilenameExtension ?? "jpg")", type: real, from: i); a += d.count; b += o.count; done = n + 1
                }
                result = (a, b); Haptic.unfold()
            } catch { done = nil; failure = .init(error) }
        }
    }
}

/// A crop frame over the whole picture: drag an edge or corner to resize it, or inside to move it.
struct CropFrame: View {
    @Binding var box: CGRect
    @State private var start: CGRect?
    enum Grip: String, CaseIterable { case top, bottom, left, right, topLeft, topRight, bottomLeft, bottomRight, move }
    var body: some View {
        GeometryReader { g in
            let s = g.size, r = CGRect(x: box.minX * s.width, y: box.minY * s.height, width: box.width * s.width, height: box.height * s.height)
            ZStack(alignment: .topLeading) {
                Path { p in p.addRect(CGRect(origin: .zero, size: s)); p.addRect(r) }.fill(.black.opacity(0.55), style: FillStyle(eoFill: true)).allowsHitTesting(false)
                Path { p in for k in 1...2 { let x = r.minX + r.width * CGFloat(k) / 3, y = r.minY + r.height * CGFloat(k) / 3; p.move(to: CGPoint(x: x, y: r.minY)); p.addLine(to: CGPoint(x: x, y: r.maxY)); p.move(to: CGPoint(x: r.minX, y: y)); p.addLine(to: CGPoint(x: r.maxX, y: y)) } }.stroke(.white.opacity(0.35), lineWidth: 0.5).allowsHitTesting(false)
                Rectangle().strokeBorder(Color.studio, lineWidth: 2).frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY).allowsHitTesting(false)
                ForEach(Grip.allCases, id: \.self) { grip in handle(grip, r, s) }
            }
        }
    }
    private func handle(_ grip: Grip, _ r: CGRect, _ s: CGSize) -> some View {
        let p: CGPoint = switch grip {
        case .top: CGPoint(x: r.midX, y: r.minY); case .bottom: CGPoint(x: r.midX, y: r.maxY); case .left: CGPoint(x: r.minX, y: r.midY); case .right: CGPoint(x: r.maxX, y: r.midY)
        case .topLeft: CGPoint(x: r.minX, y: r.minY); case .topRight: CGPoint(x: r.maxX, y: r.minY); case .bottomLeft: CGPoint(x: r.minX, y: r.maxY); case .bottomRight: CGPoint(x: r.maxX, y: r.maxY); case .move: CGPoint(x: r.midX, y: r.midY)
        }
        let corner = [.topLeft, .topRight, .bottomLeft, .bottomRight].contains(grip), size: CGSize = grip == .move ? CGSize(width: max(20, r.width - 60), height: max(20, r.height - 60)) : CGSize(width: 44, height: 44)
        return ZStack {
            Color.clear.contentShape(.rect)
            if corner { Circle().fill(.white).frame(width: 14, height: 14).shadow(radius: 2) } else if grip != .move { Capsule().fill(.white).frame(width: grip == .left || grip == .right ? 5 : 26, height: grip == .left || grip == .right ? 26 : 5).shadow(radius: 2) }
        }
        .frame(width: size.width, height: size.height).position(p)
        .gesture(DragGesture(minimumDistance: 1).onChanged { v in
            let b = start ?? box; if start == nil { start = box }
            box = Self.moved(b, grip, CGSize(width: v.translation.width / s.width, height: v.translation.height / s.height))
        }.onEnded { _ in start = nil; Haptic.select() })
        .accessibilityElement().accessibilityLabel(grip == .move ? "Crop frame" : "Crop \(grip.rawValue) edge").accessibilityIdentifier("crop-\(grip.rawValue)")
        .accessibilityAdjustableAction { d in let k: CGFloat = d == .increment ? 0.05 : -0.05; box = Self.moved(box, grip, CGSize(width: grip == .top || grip == .bottom ? 0 : k, height: grip == .left || grip == .right ? 0 : k)) }
    }
    /// The box after dragging one grip, kept inside the picture and at least a tenth of it on each side.
    static func moved(_ b: CGRect, _ grip: Grip, _ d: CGSize) -> CGRect {
        let least: CGFloat = 0.1
        var x0 = b.minX, y0 = b.minY, x1 = b.maxX, y1 = b.maxY
        switch grip {
        case .move: let dx = min(max(d.width, -x0), 1 - x1), dy = min(max(d.height, -y0), 1 - y1); return b.offsetBy(dx: dx, dy: dy)
        default:
            if [.top, .topLeft, .topRight].contains(grip) { y0 = min(max(0, y0 + d.height), y1 - least) }
            if [.bottom, .bottomLeft, .bottomRight].contains(grip) { y1 = max(min(1, y1 + d.height), y0 + least) }
            if [.left, .topLeft, .bottomLeft].contains(grip) { x0 = min(max(0, x0 + d.width), x1 - least) }
            if [.right, .topRight, .bottomRight].contains(grip) { x1 = max(min(1, x1 + d.width), x0 + least) }
        }
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }
}
