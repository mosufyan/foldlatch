import AVKit
import PDFKit
import Photos
import SwiftUI
import UniformTypeIdentifiers

struct ViewerView: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var ids: [UUID]
    @State private var current: UUID?
    @State private var chrome = true
    @State private var pulled: CGFloat = 0
    @State private var failure: Failure?
    @State private var info = false
    @State private var exporting = false
    @State private var sending = false
    @State private var linking = false
    @State private var moving = false
    @State private var editing: VaultItem?
    @State private var studio: VaultItem?
    @State private var words: VaultItem?
    @State private var page: PageShown?
    init(items: [VaultItem], start: UUID) { _ids = State(initialValue: items.map(\.id)); _current = State(initialValue: start) }
    private var item: VaultItem? { current.flatMap(store.item) }
    var body: some View {
        NavigationStack {
            TabView(selection: $current) {
                ForEach(ids, id: \.self) { id in
                    Group { if let i = store.item(id) { Page(item: i, active: id == current) { withAnimation(.easeInOut(duration: 0.2)) { chrome.toggle() } } } else { Color.clear } }
                        .frame(maxWidth: .infinity, maxHeight: .infinity).ignoresSafeArea().tag(UUID?.some(id))
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never)).background(Color.black.opacity(1 - min(0.85, pulled / 320))).ignoresSafeArea()
            .environment(\.pageShown) { page = $0 }
            .environment(\.pullToClose) { amount, done in if done { Haptic.select(); dismiss() } else { pulled = amount } }
            .toolbar(chrome && pulled < 8 ? .visible : .hidden, for: .navigationBar, .bottomBar).statusBarHidden(!chrome || pulled > 8)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Close", systemImage: "xmark") { dismiss() } }
                if let i = item {
                    ToolbarItem(placement: .principal) { VStack(spacing: 0) { Text(i.createdAt.formatted(date: .abbreviated, time: .omitted)).font(.subheadline.weight(.semibold)); if let s = i.sharedBy { Text("From \(s)").font(.caption2) } } }
                    ToolbarItemGroup(placement: .bottomBar) {
                        if i.trashedAt == nil {
                            // Private ways first. A plain copy is last and says what it is, so nobody sends one thinking it's protected.
                            Menu("Share", systemImage: "square.and.arrow.up") {
                                Section("Stays encrypted") {
                                    Button("Share by link", systemImage: "link") { linking = true }
                                    Button("Send privately", systemImage: "lock.shield") { sending = true }
                                }
                                Section("Not encrypted") { Button("Export a plain copy", systemImage: "square.and.arrow.up.trianglebadge.exclamationmark") { Task { if await Reauth.ask("Export a copy that isn’t encrypted") { exporting = true } } } }
                            }.disabled(i.isRestricted).accessibilityIdentifier("viewer-share")
                            Spacer(); Button(i.favorite ? "Remove favourite" : "Favourite", systemImage: i.favorite ? "heart.fill" : "heart") { act { try store.setFavorite([i.id], !i.favorite) }; Haptic.tap() }.contentTransition(.symbolEffect(.replace))
                            Spacer(); if i.kind != .document || i.utType.conforms(to: .pdf) { Button("Edit", systemImage: "slider.horizontal.3") { if i.kind == .photo { editing = i } else { studio = i } }.disabled(i.isRestricted) } else { Button("Details", systemImage: "info.circle") { info = true } }
                            Spacer(); Menu("More", systemImage: "ellipsis") { if i.kind != .document || i.utType.conforms(to: .pdf) { Button("Details", systemImage: "info.circle") { info = true } }; if reads(i) { Button("Copy the words", systemImage: "text.viewfinder") { words = i }.disabled(i.isRestricted) }; Button("Move to album", systemImage: "folder") { moving = true }; Button("Send privately", systemImage: "paperplane") { sending = true }.disabled(i.isRestricted) }
                            Spacer(); Button("Trash", systemImage: "trash", role: .destructive) { leave { try store.moveToTrash([i.id]) } }
                        } else { Button("Put back") { leave { try store.restore([i.id]) } }; Spacer() }
                    }
                }
            }
            .confirmationDialog("Move to", isPresented: $moving, titleVisibility: .visible) { ForEach(store.index.albums) { a in Button(a.name) { move(to: a.id) } }; Button("No album") { move(to: nil) } }
            .sheet(item: $words) { i in WordsView(item: i, page: page?.item == i.id ? page : nil) }
            .sheet(isPresented: $info) { if let i = item { DetailsView(item: i) } }
            .fullScreenCover(item: $studio) { i in if i.kind == .video { InPlus(perk: .video, alone: true) { VideoStudio(item: i) } } else { InPlus(perk: .pdf, alone: true) { PDFStudio(items: [i]) } } }
            .fullScreenCover(item: $editing) { i in EditorView(item: i) { new, replaced in if replaced { ids = ids.map { $0 == i.id ? new.id : $0 } } else if let k = ids.firstIndex(of: i.id) { ids.insert(new.id, at: k) }; current = new.id } }
            .sheet(isPresented: $exporting) { if let i = item { ExportView(items: [i]) } }
            .sheet(isPresented: $sending) { if let i = item { NavigationStack { SendView(items: [i]) } } }
            .sheet(isPresented: $linking) { if let i = item { NavigationStack { InPlus(perk: .links) { LinkView(items: [i], records: []) } } } }
            .failureAlert($failure)
        }.environment(\.colorScheme, .dark).presentationBackground(.clear)
    }
    private func act(_ a: () throws -> Void) { do { try a() } catch { failure = .init(error) } }
    /// Pictures always, and documents once a page of one is open.
    private func reads(_ i: VaultItem) -> Bool { i.kind == .photo || (i.kind == .document && page?.item == i.id) }
    private func move(to album: UUID?) { guard let i = item else { return }; Task { do { try await store.relocate([i.id], to: album) } catch { failure = .init(error) } } }
    private func leave(_ a: () throws -> Void) { do { try a(); Haptic.crease(); dismiss() } catch { failure = .init(error) } }
}

private struct Page: View {
    @Environment(VaultStore.self) private var store
    let item: VaultItem; let active: Bool; let tap: () -> Void
    @State private var image: UIImage?
    @State private var data: Data?
    @State private var moving: Data?
    @Environment(\.accessibilityPlayAnimatedImages) private var plays
    @State private var player: VaultPlayer?
    @State private var live: VaultPlayer?
    @State private var playing = false
    @State private var failed: String?
    var body: some View {
        ZStack {
            if let failed { ContentUnavailableView("Can’t open this", systemImage: "exclamationmark.triangle", description: Text(failed)) }
            else if let image { ZoomView(image: image, moving: plays ? moving : nil, film: playing ? live?.player : nil, hold: item.motion == nil ? nil : { $0 ? play() : stop() }, tap: tap).accessibilityElement().accessibilityIdentifier("photo-\(item.filename)").accessibilityLabel(item.labels.isEmpty ? "Photo" : "Photo: \(item.labels.prefix(4).joined(separator: ", "))").accessibilityAddTraits(.isImage)
                if item.motion != nil {
                    VStack { HStack { Button(playing ? "Stop" : "Live", systemImage: playing ? "stop.fill" : "livephoto.play") { playing ? stop() : play() }.font(.subheadline.weight(.semibold)).buttonStyle(.glass).accessibilityHint("Plays the moment around this photo. You can also hold the photo.").accessibilityIdentifier("live"); Spacer() }; Spacer() }.padding(.horizontal, 18).padding(.top, 118)
                }
            }
            else if let player, item.utType.conforms(to: .audio) { AudioStage(player: player.player, item: item).padding(.top, 110).padding(.bottom, 100) }
            else if let player { VideoStage(player: player.player, tap: tap).padding(.top, 90).padding(.bottom, 80) }
            else if let data { DocumentPage(item: item, data: data, active: active).padding(.top, 120).padding(.bottom, 100) } else { ProgressView().tint(.white) }
        }
        .task(id: item.blobID) {
            do {
                switch item.kind {
                case .video: player = try VaultPlayer(reader: store.files.reader(item.blobID), type: item.utType)
                case .photo: let d = try await store.data(item); guard let c = await MediaTools.work({ MediaTools.downsample(d, max: 4096) }) else { throw VaultError.unsupported }; if item.utType.conforms(to: .gif), let s = CGImageSourceCreateWithData(d as CFData, nil), CGImageSourceGetCount(s) > 1 { moving = d }; image = UIImage(cgImage: c)
                case .document where item.utType.conforms(to: .audio): player = try VaultPlayer(reader: store.files.reader(item.blobID), type: item.utType)
                case .document: data = try await store.data(item)
                }
            } catch { failed = error.localizedDescription }
        }
        .onChange(of: active) { if !active { player?.player.pause(); stop() } }.onDisappear { player?.player.pause(); stop() }
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification)) { n in if let i = live?.player.currentItem, n.object as? AVPlayerItem === i { stop() } }
    }
    private func play() {
        guard active, let m = item.motion else { return }
        if live == nil { live = try? VaultPlayer(reader: store.files.reader(m.id), type: .quickTimeMovie) }
        guard let live else { return }; Haptic.tap(); live.player.seek(to: .zero); live.player.play(); withAnimation(.easeInOut(duration: 0.2)) { playing = true }
    }
    private func stop() { guard playing else { return }; live?.player.pause(); withAnimation(.easeInOut(duration: 0.25)) { playing = false } }
}

struct FilmLayer: UIViewRepresentable { let player: AVPlayer
    final class V: UIView { override class var layerClass: AnyClass { AVPlayerLayer.self } }
    func makeUIView(context: Context) -> V { let v = V(); (v.layer as? AVPlayerLayer)?.player = player; (v.layer as? AVPlayerLayer)?.videoGravity = .resizeAspect; return v }
    func updateUIView(_ v: V, context: Context) {}
}

private struct DocumentPage: View {
    let item: VaultItem; let data: Data; let active: Bool
    @State private var unlocked: PDFDocument?
    var body: some View {
        if item.utType.conforms(to: .pdf), let d = PDFDocument(data: data) { if let u = unlocked { PDFPage(doc: u, item: item.id, active: active) } else if d.isLocked { LockedPDF(doc: d) { unlocked = d } } else { PDFPage(doc: d, item: item.id, active: active) } }
        else if PDFWork.isOffice(item.utType), !item.isRestricted { OfficePage(item: item, data: data, active: active) }
        else if item.utType.conforms(to: .text), let s = String(data: data, encoding: .utf8) { ScrollView { Text(s).font(.system(.body, design: .monospaced)).foregroundStyle(Color.ink).accessibilityIdentifier("document-text").frame(maxWidth: .infinity, alignment: .leading).padding() }.background(Color.paper) }
        else { ContentUnavailableView(item.filename, systemImage: "doc", description: Text("Foldlatch keeps this file safe but can’t preview it. Export it to open it elsewhere.")) }
    }
}
/// Word, Excel and PowerPoint files, laid out as pages by the phone itself. The readable copy that takes is deleted straight after.
private struct OfficePage: View {
    @Environment(VaultStore.self) private var store
    let item: VaultItem; let data: Data; let active: Bool
    @State private var doc: PDFDocument?
    @State private var failed: String?
    var body: some View {
        Group {
            if let doc { PDFPage(doc: doc, item: item.id, active: active).accessibilityIdentifier("office-page") }
            else if let failed { ContentUnavailableView("Can’t show this", systemImage: "doc.badge.ellipsis", description: Text(failed)).accessibilityIdentifier("office-failed") }
            else { ProgressView("Opening…").tint(.white) }
        }.task(id: item.blobID) {
            let d = data
            do {
                try await MediaTools.work { try OfficeCheck.check(d) }
                let pdf = try await store.withCopy(of: item) { u, _ in try await OfficePrinter.pdf(u) }
                guard let made = PDFDocument(data: pdf) else { throw OfficeCheck.Problem.damaged }; doc = made
            } catch let e as OfficeCheck.Problem { failed = e.localizedDescription } catch is CancellationError {} catch { failed = OfficeCheck.Problem.damaged.localizedDescription }
        }
    }
}
/// The page on screen, told to the viewer so its words can be copied.
extension EnvironmentValues { @Entry var pageShown: (PageShown) -> Void = { _ in } }
private struct PDFPage: UIViewRepresentable { let doc: PDFDocument, item: UUID, active: Bool
    @Environment(\.pageShown) private var shown
    func makeCoordinator() -> C { C() }
    func makeUIView(context: Context) -> PDFView {
        let v = PDFView(); v.document = doc; v.autoScales = true; v.backgroundColor = .black; let c = context.coordinator
        c.watch = NotificationCenter.default.addObserver(forName: .PDFViewPageChanged, object: v, queue: .main) { [weak c] _ in MainActor.assumeIsolated { c?.tell?() } }
        return v
    }
    func updateUIView(_ v: PDFView, context: Context) {
        let c = context.coordinator, was = c.active; c.active = active
        c.tell = active ? { [weak v, doc, item, shown] in guard let v else { return }; shown(.init(item: item, doc: doc, number: v.currentPage.map(doc.index(for:)) ?? 0)) } : nil
        if active, !was { DispatchQueue.main.async { c.tell?() } }
    }
    static func dismantleUIView(_ v: PDFView, coordinator c: C) { c.watch.map(NotificationCenter.default.removeObserver) }
    final class C { var watch: NSObjectProtocol?, tell: (() -> Void)?, active = false }
}

/// Swiping a picture down closes it, as in Photos. The viewer sets it; a picture reports how far it's pulled.
extension EnvironmentValues { @Entry var pullToClose: ((CGFloat, Bool) -> Void)? = nil }

struct ZoomView: UIViewRepresentable {
    let image: UIImage; var moving: Data?; var film: AVPlayer? = nil; var hold: ((Bool) -> Void)?; let tap: () -> Void
    @Environment(\.pullToClose) private var pull
    func makeCoordinator() -> C { C(tap, hold) }
    func makeUIView(context: Context) -> Zoom {
        let v = Zoom(image: image); if let moving { v.play(moving) }; v.delegate = context.coordinator
        let two = UITapGestureRecognizer(target: context.coordinator, action: #selector(C.double)); two.numberOfTapsRequired = 2
        let one = UITapGestureRecognizer(target: context.coordinator, action: #selector(C.single)); one.require(toFail: two)
        v.addGestureRecognizer(two); v.addGestureRecognizer(one)
        if hold != nil { let h = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(C.held)); h.minimumPressDuration = 0.25; v.addGestureRecognizer(h) }
        return v
    }
    func updateUIView(_ v: Zoom, context: Context) { v.show(film); context.coordinator.pull = pull; v.alwaysBounceVertical = pull != nil }
    final class Zoom: UIScrollView {
        let picture: UIImageView; private var laid = CGSize.zero, moving: AVPlayerLayer?
        /// A Live Photo's moment plays inside the zoomed picture, so it stays zoomed with it.
        func show(_ p: AVPlayer?) {
            if let p { if moving?.player !== p { moving?.removeFromSuperlayer(); let l = AVPlayerLayer(player: p); l.videoGravity = .resizeAspect; l.frame = picture.bounds; picture.layer.addSublayer(l); moving = l } }
            else if let m = moving { moving = nil; CATransaction.begin(); CATransaction.setCompletionBlock { m.removeFromSuperlayer() }; m.opacity = 0; CATransaction.commit() }
        }
        init(image: UIImage) { picture = UIImageView(image: image); super.init(frame: .zero); picture.contentMode = .scaleAspectFit; addSubview(picture); maximumZoomScale = 6; showsVerticalScrollIndicator = false; showsHorizontalScrollIndicator = false; contentInsetAdjustmentBehavior = .never }
        required init?(coder: NSCoder) { fatalError() }
        /// Plays a GIF until the view goes away.
        func play(_ d: Data) { _ = CGAnimateImageDataWithBlock(d as CFData, nil) { [weak self] _, i, stop in if let self { self.picture.image = UIImage(cgImage: i) } else { stop.pointee = true } } }
        override func layoutSubviews() { super.layoutSubviews(); if bounds.size != laid { laid = bounds.size; zoomScale = 1; picture.frame = CGRect(origin: .zero, size: laid); contentSize = laid; moving?.frame = picture.bounds } }
    }
    final class C: NSObject, UIScrollViewDelegate {
        let tap: () -> Void, hold: ((Bool) -> Void)?; init(_ t: @escaping () -> Void, _ h: ((Bool) -> Void)?) { tap = t; hold = h }
        var pull: ((CGFloat, Bool) -> Void)?
        private func whole(_ s: UIScrollView) -> Bool { s.zoomScale <= s.minimumZoomScale + 0.01 }
        func scrollViewDidScroll(_ s: UIScrollView) { if s.isDragging, whole(s) { pull?(max(0, -s.contentOffset.y), false) } }
        func scrollViewWillEndDragging(_ s: UIScrollView, withVelocity v: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>) {
            guard whole(s) else { return }
            let down = -s.contentOffset.y
            if down > 110 || (down > 30 && v.y < -1.1) { pull?(down, true) } else { pull?(0, false) }
        }
        @objc func held(_ g: UILongPressGestureRecognizer) { switch g.state { case .began: hold?(true); case .ended, .cancelled, .failed: hold?(false); default: break } }
        func viewForZooming(in s: UIScrollView) -> UIView? { (s as? Zoom)?.picture }
        @objc func single() { tap() }
        @objc func double(_ g: UITapGestureRecognizer) { guard let v = g.view as? Zoom else { return }; if v.zoomScale > 1 { v.setZoomScale(1, animated: true) } else { let p = g.location(in: v.picture), s = CGSize(width: v.bounds.width / 3, height: v.bounds.height / 3); v.zoom(to: CGRect(x: p.x - s.width / 2, y: p.y - s.height / 2, width: s.width, height: s.height), animated: true) } }
    }
}

/// Feeds the player decrypted ranges straight from memory, so no playable copy is ever written.
final class VaultPlayer: NSObject, AVAssetResourceLoaderDelegate {
    let player: AVPlayer
    private let reader: BlobReader, type: UTType, queue = DispatchQueue(label: "vault.video")
    private var cancelled = Set<ObjectIdentifier>()
    init(reader: BlobReader, type: UTType) {
        self.reader = reader; self.type = type
        let asset = AVURLAsset(url: URL(string: "foldlatch-media://item/\(UUID().uuidString)")!); player = AVPlayer(playerItem: AVPlayerItem(asset: asset)); player.allowsExternalPlayback = false
        super.init(); asset.resourceLoader.setDelegate(self, queue: queue)
    }
    func resourceLoader(_ l: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource r: AVAssetResourceLoadingRequest) -> Bool {
        if let i = r.contentInformationRequest { i.contentType = type.identifier; i.contentLength = Int64(reader.length); i.isByteRangeAccessSupported = true }
        guard let d = r.dataRequest else { r.finishLoading(); return true }
        step(r, d, Int(d.requestedOffset), d.requestsAllDataToEndOfResource ? reader.length : min(reader.length, Int(d.requestedOffset) + d.requestedLength)); return true
    }
    private func step(_ r: AVAssetResourceLoadingRequest, _ d: AVAssetResourceLoadingDataRequest, _ at: Int, _ end: Int) {
        queue.async { [weak self] in
            guard let self, !r.isCancelled else { return }
            guard at < end else { r.finishLoading(); return }
            do { let part = try self.reader.read(offset: at, count: min(1 << 19, end - at)); d.respond(with: part); self.step(r, d, at + part.count, end) } catch { r.finishLoading(with: error) }
        }
    }
}

struct DetailsView: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let item: VaultItem
    @State private var name = ""
    @State private var note = ""
    @State private var failure: Failure?
    @State private var busy = false
    var body: some View {
        NavigationStack {
            PaperForm {
                Section("Name") { TextField("Name", text: $name) }
                Section("Note") { TextField("Only you can read this", text: $note, axis: .vertical).lineLimit(3...8) }
                Section("Details") {
                    LabeledContent("Taken", value: item.createdAt.formatted()); LabeledContent("Added", value: item.addedAt.formatted()); LabeledContent("Size", value: item.byteCount.formatted(.byteCount(style: .file)))
                    if let w = item.width, let h = item.height { LabeledContent("Dimensions", value: "\(w) × \(h)") }
                    if let e = item.expiresAt { LabeledContent("Deletes after", value: e.formatted()) }
                    if !item.labels.isEmpty { LabeledContent("Looks like", value: item.labels.prefix(5).joined(separator: ", ")) }
                }
                if let m = item.motion { Section { LabeledContent("Motion", value: m.size.formatted(.byteCount(style: .file))); Button("Keep only the still", role: .destructive) { do { try store.dropMotion(item.id); dismiss() } catch { failure = .init(error) } } } header: { Text("Live Photo") } footer: { Text("The motion can hold sound and things outside the picture. It isn’t included when you send the photo privately or by link.") } }
                if item.originalBlobID != nil { Section { Button(busy ? "Fetching…" : "Bring back the original") { busy = true; Task { defer { busy = false }; do { try await BackupService.bringBack(item, in: store); dismiss() } catch { failure = .init(error) } } }.disabled(busy) } footer: { Text("A smaller copy is on this phone. The original is in your backup folder.") } }
            }.paperBackground().navigationTitle("Details").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }; ToolbarItem(placement: .confirmationAction) { Button("Save") { do { try store.rename(item.id, name.isEmpty ? item.filename : name); try store.setNote(item.id, note); dismiss() } catch { failure = .init(error) } } } }.failureAlert($failure)
        }.onAppear { name = item.filename; note = item.note ?? "" }
    }
}

struct SlideshowView: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var still
    let items: [VaultItem]
    @State private var image: UIImage?
    @State private var n = 0
    @State private var drift = false
    @State private var paused = false
    var body: some View {
        ZStack { Color.black.ignoresSafeArea()
            if let image { Image(uiImage: image).resizable().scaledToFit().scaleEffect(drift && !still ? 1.07 : 1).id(n).transition(.opacity).accessibilityLabel("Photo \(n + 1)") }
            VStack { HStack { Button("Close", systemImage: "xmark") { dismiss() }; Spacer(); Button(paused ? "Play" : "Pause", systemImage: paused ? "play.fill" : "pause.fill") { paused.toggle() } }.labelStyle(.iconOnly).buttonStyle(.glass).padding(); Spacer() }
        }.onAppear { UIApplication.shared.isIdleTimerDisabled = true }.onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .task(id: paused) {
            let photos = items.filter { $0.kind == .photo }; guard !paused, !photos.isEmpty else { return }
            while !Task.isCancelled {
                if let d = try? await store.data(photos[n % photos.count]), let c = await MediaTools.work({ MediaTools.downsample(d, max: 2400) }) { drift = false; withAnimation(.easeInOut(duration: 0.8)) { image = UIImage(cgImage: c) }; withAnimation(.linear(duration: 4.5)) { drift = true } }
                try? await Task.sleep(for: .seconds(4)); if Task.isCancelled { return }; n = (n + 1) % photos.count
            }
        }
    }
}

struct ExportView: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let items: [VaultItem]
    @State private var done: Int?
    @State private var picking = false
    @State private var sharing: [URL]?
    @State private var failure: Failure?
    @State private var finished: String?
    @State private var smaller = 0
    private var allowed: [VaultItem] { items.filter { !$0.isRestricted } }
    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                FoldMark(size: 80)
                Text(finished ?? (done.map { "\($0) of \(allowed.count)" } ?? .inflect("Export ^[\(allowed.count) item](inflect: true)"))).font(.display(.title2)).contentTransition(.numericText())
                Text(allowed.count < items.count ? "Items shared with you for a limited time can’t be exported." : "These copies leave Foldlatch unencrypted: anyone who gets them can open them. To share privately, use Share by link or Send privately instead.").font(.subheadline).foregroundStyle(Color.inkSoft).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                if smaller > 0 { Label("\(smaller) went out as smaller copies, because Foldlatch couldn’t reach the full-size originals in your backup folder.", systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(Color.coral) }
                if finished != nil { Button("Done") { dismiss() }.buttonStyle(PrimaryButton()) } else {
                    VStack(spacing: 10) {
                        Button("Save to a folder") { picking = true }.buttonStyle(PrimaryButton())
                        if allowed.allSatisfy({ $0.kind != .document }) { Button("Save to Photos") { photos() }.frame(minHeight: 44) }
                        if allowed.count <= 100 { Button("Send a plain copy…") { share() }.frame(minHeight: 44) }
                    }.disabled(done != nil || allowed.isEmpty)
                }
            }.padding(24).frame(maxWidth: 480, maxHeight: .infinity).frame(maxWidth: .infinity).background(Color.paper).foregroundStyle(Color.ink)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() }.disabled(done != nil && finished == nil) } }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { if case .success(let u) = $0 { folder(u) } }
            .sheet(isPresented: .init(get: { sharing != nil }, set: { if !$0 { clean() } })) { ShareSheet(urls: sharing ?? []) { clean(); if smaller == 0 { dismiss() } } }.failureAlert($failure)
        }.presentationDetents([.medium, .large]).interactiveDismissDisabled(done != nil && finished == nil)
    }
    private func clean() { sharing?.first.map { try? FileManager.default.removeItem(at: $0.deletingLastPathComponent()) }; sharing = nil; done = nil }
    private func temp() throws -> URL { let d = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString); try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true); return d }
    private func folder(_ u: URL) { done = 0; Task { let ok = u.startAccessingSecurityScopedResource(); defer { if ok { u.stopAccessingSecurityScopedResource() } }; do { let r = try await store.export(allowed, to: u, moving: true) { done = $0 }; finished = "Saved \(r.urls.count)"; smaller = r.smaller; Haptic.unfold() } catch { done = nil; failure = .init(error) } } }
    private func share() { done = 0; Task { do { let r = try await store.export(allowed, to: temp()) { done = $0 }; smaller = r.smaller; sharing = r.urls } catch { done = nil; failure = .init(error) } } }
    private func photos() {
        done = 0; smaller = 0
        Task {
            let d = try? temp(); defer { d.map { try? FileManager.default.removeItem(at: $0) } }
            do {
                guard let d else { throw VaultError.unsupported }
                guard await PHPhotoLibrary.requestAuthorization(for: .addOnly) == .authorized else { throw PhotosDenied() }
                // One line in the activity record for them all, even if it stops part way.
                var sent = 0; store.beginWork(); defer { if sent > 0 { store.note(.exported, .inflect("^[\(sent) file](inflect: true)")) }; store.endWork() }
                for (n, i) in allowed.enumerated() { // one at a time, so big exports stay small on disk
                    let r = try await store.export([i], to: d, moving: true, noted: false); guard let u = r.urls.first else { continue }; sent += 1; let film = r.films.first; let small = r.smaller > 0; smaller += r.smaller
                    do { try await PHPhotoLibrary.shared().performChanges(Self.adding(i, u, small ? u.lastPathComponent : i.filename, film: film)) }
                    catch { guard let film else { throw error }; // Photos wouldn't join the two halves, so both go in side by side and nothing is lost.
                        try await PHPhotoLibrary.shared().performChanges { Self.adding(i, u, i.filename, film: nil)(); let v = PHAssetCreationRequest.forAsset(); v.addResource(with: .video, fileURL: film, options: nil); v.creationDate = i.createdAt } }
                    film.map { try? FileManager.default.removeItem(at: $0) }
                    try? FileManager.default.removeItem(at: u); done = n + 1
                }
                finished = "Saved to Photos"; Haptic.unfold()
            } catch { done = nil; failure = .init(error) }
        }
    }
    private static func adding(_ i: VaultItem, _ u: URL, _ name: String, film: URL?) -> @Sendable () -> Void {
        { let r = PHAssetCreationRequest.forAsset(), o = PHAssetResourceCreationOptions(); o.originalFilename = name; r.addResource(with: i.kind == .video ? .video : .photo, fileURL: u, options: o); if let film { r.addResource(with: .pairedVideo, fileURL: film, options: nil) }; r.creationDate = i.createdAt }
    }
    private struct PhotosDenied: LocalizedError { var errorDescription: String? { "Allow Foldlatch to add photos in Settings, Privacy, Photos." } }
}
