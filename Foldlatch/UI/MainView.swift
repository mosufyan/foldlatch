import PhotosUI
import SwiftUI

struct MainView: View {
    @Environment(AppModel.self) private var model
    @Environment(VaultStore.self) private var store
    @State private var tab = "library"
    @State private var importer = Importer()
    @State private var notice: String?
    @State private var failure: Failure?
    @State private var attempts = false
    @State private var refusing = false
    @State private var seeing = false
    @State private var card: (url: URL, who: ContactCard)?
    @State private var stuck: (url: URL, why: String)?
    @State private var kept: Set<URL> = []
    @State private var taking = false
    @State private var center: ChatCenter?
    @State private var settings = false
    @State private var libraryPath = NavigationPath()
    @Environment(\.isSceneCaptured) private var captured
    var body: some View {
        messages(incoming(tabs.modifier(ViewerHosting()))).sheet(item: .init(get: { model.pendingCode }, set: { model.pendingCode = $0 })) { AddCodeView(setup: $0) }.sheet(item: .init(get: { model.pendingArrival }, set: { model.pendingArrival = $0 })) { ArrivingView(token: $0.id) }.modifier(CaptureCover())
    }
    private var tabs: some View {
        TabView(selection: $tab) {
            Tab("Library", systemImage: "square.grid.2x2", value: "library") { NavigationStack(path: $libraryPath) { LibraryView().navigationDestination(isPresented: $settings) { SettingsView() } } }
            Tab("Records", systemImage: "person.text.rectangle", value: "records") { NavigationStack { RecordsView() } }
            Tab("Chats", systemImage: "bubble.left.and.bubble.right", value: "chats") { if let center { ChatsView().environment(center) } }.badge(center?.unread ?? 0)
            Tab("Tools", systemImage: "checkmark.shield", value: "tools") { NavigationStack { ToolsView() } }
            Tab("Search", systemImage: "magnifyingglass", value: "search", role: .search) { NavigationStack { SearchView() } }
        }
        .tabViewStyle(.sidebarAdaptable).environment(\.openTab, { open($0) })
        .onAppear { defer { center?.start() }; if center == nil { center = try? .of(store); let c = center, on = captured; Task { await c?.screen(captured: on) }
            #if DEBUG
            if let center { TestPartner.begin(center) }
            #endif
        } }.onDisappear { center?.stop() }
        .onChange(of: captured, initial: true) { let c = center, on = captured; if on { store.note(.recorded) }; Task { await c?.screen(captured: on) } }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.userDidTakeScreenshotNotification)) { _ in store.note(.screenshot) }
        .onChange(of: model.pendingInvite, initial: true) { if model.pendingInvite != nil { tab = "chats" } }
        .environment(importer).modifier(ImportSheets(importer: importer))
        .overlay(alignment: .top) { if let p = store.progress { ProgressSheet(progress: p).transition(.move(edge: .top).combined(with: .opacity)) } else if let p = store.rekeyProgress { ProgressSheet(progress: p, doing: "Moving file").transition(.move(edge: .top).combined(with: .opacity)) } }
        .animation(.spring(duration: 0.4), value: store.progress == nil)
        .onChange(of: model.pendingAction, initial: true) { _, a in act(a) }
    }
    /// Files and cards handed over by other apps.
    private func incoming(_ content: some View) -> some View {
        content
        .onChange(of: model.pendingFiles, initial: true) { takeNext() }
        .alert("Add this person?", isPresented: .init(get: { card != nil }, set: { if !$0 { card = nil } }), presenting: card?.who) { [card] c in
            Button("Add") { do { try store.update { x in if !x.contacts.contains(where: { $0.id == c.id }) { x.contacts.append(c) } } } catch { failure = .init(error) }; if let card { done(card.url) } }; Button("Cancel", role: .cancel) { if let card { done(card.url) } }
        } message: { c in Text("This card says it belongs to “\(c.name)”. Anyone can write any name on a card. After adding it, check their code in person in Settings, Private sharing.") }
        .alert("That didn’t open", isPresented: .init(get: { stuck != nil }, set: { if !$0 { stuck = nil } }), presenting: stuck?.why) { [stuck] _ in
            Button("Keep for a day", role: .cancel) { if let stuck { kept.insert(stuck.url) }; takeNext() }; Button("Delete the file", role: .destructive) { if let stuck { done(stuck.url) } }
        } message: { Text($0) }
    }
    private func messages(_ content: some View) -> some View {
        content
        .onChange(of: model.notices, initial: true) { showNotice() }.onChange(of: notice == nil) { showNotice() }
        .onAppear {
            if store.openedFromPrevious { notice = "The newest copy of your vault’s list was damaged, so Foldlatch opened the one before it. Your last change may be missing." }
            else if model.newAttempts > 0 { attempts = true }
        }
        .task { await store.finishLeaving(); if store.index.autoBackup { await autoBackup() }; try? await store.watchBreaches(); await store.checkTrust(); await store.redate(); await store.locate() }
        .alert("Someone asked for emergency access", isPresented: .init(get: { !refusing && failure == nil && store.index.trusted.map { $0.asked != nil && $0.noticed != $0.asked } ?? false }, set: { _ in })) {
            // If it can't be refused now, that is said, and then this warning comes back.
            Button("Refuse") { refusing = true; Task { defer { refusing = false }; do { try await store.refuseTrust() } catch { failure = .init("Emergency access wasn’t refused. \(error.localizedDescription)") } } }
            Button("Allow it", role: .cancel) { try? store.update { let a = $0.trusted?.asked; $0.trusted?.noticed = a } }
        } message: { if let s = store.index.trusted, let o = s.opens { Text("\(s.name) will get your recovery key on \(o.formatted(date: .abbreviated, time: .shortened)) unless you refuse.") } }
        .alert("Foldlatch", isPresented: .init(get: { notice != nil }, set: { if !$0 { notice = nil } })) { Button("OK") {} } message: { Text(notice ?? "") }
        .alert("Someone tried to open your vault", isPresented: $attempts) { Button("See who tried") { seeing = true }; Button("Later", role: .cancel) {} } message: { Text("^[\(model.newAttempts) failed attempt](inflect: true) since you last looked.") }
        .sheet(isPresented: $seeing) { NavigationStack { BreakInView().toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { seeing = false } } } } }
        .failureAlert($failure)
    }
    /// A tab by name, or a place inside the Library as "library:camera". The Guide's Try it uses these, so each lands on the thing itself.
    private func open(_ where: String) {
        let parts = `where`.split(separator: ":").map(String.init), name = parts.first ?? "library"
        if name == "settings" { tab = "library"; libraryPath = NavigationPath(); settings = true; return }
        if name == "library" { settings = false; libraryPath = NavigationPath() }
        tab = name; guard name == "library", parts.count > 1 else { return }
        Task { try? await Task.sleep(for: .milliseconds(450)) // let the tab and any closing page settle first
            switch parts[1] {
            case "add": importer.album = nil; importer.photos = true
            case "camera": importer.album = nil; importer.openCamera()
            case "voice": importer.album = nil; importer.voice = true
            case "map": libraryPath.append(Place.map)
            case "select": libraryPath.append(Place.all)
            case "collections": importer.show = "collections"
            default: break }
        }
    }
    private func act(_ a: VaultAction?) {
        guard let a else { return }; model.pendingAction = nil
        if [.importPhotos, .camera, .scan].contains(a) { importer.album = nil }
        switch a { case .importPhotos: importer.photos = true; case .camera: importer.openCamera(); case .scan: importer.scanner = true; case .search: tab = "search"; case .chats: tab = "chats"; case .voice: settings = false; tab = "library"; importer.album = nil; importer.voice = true; default: break }
    }
    private func showNotice() {
        guard notice == nil, let i = model.notices.firstIndex(where: { $0.vault == store.session.vaultID }) else { return }
        notice = model.notices.remove(at: i).text
    }
    private func done(_ u: URL) { model.finished(u); takeNext() }
    /// One file at a time, and none is deleted until it was opened or its owner says so.
    private func takeNext() {
        guard !taking, card == nil || !model.pendingFiles.contains(card!.url), stuck == nil || kept.contains(stuck!.url) || !model.pendingFiles.contains(stuck!.url) else { return }
        if let next = model.pendingFiles.first(where: { !kept.contains($0) }) { taking = true; take(next) }
    }
    private func take(_ url: URL) {
        Task {
            do {
                if url.pathExtension == "foldcard" {
                    guard try url.fileSize() < 64_000 else { throw VaultError.unsupported }
                    let c = try ContactCard.decode(Data(contentsOf: url))
                    guard try c.id != store.index.identity.card(name: "").id else { notice = "That’s your own card."; taking = false; done(url); return }
                    taking = false; card = (url, c)
                } else {
                    let r = try await store.receive(url)
                    notice = !r.known ? "\(r.count) received from someone who isn’t in your contacts. They call themselves “\(r.sender.name)”, which Foldlatch can’t confirm."
                        : store.isVerified(r.sender) ? "\(r.count) received from \(r.sender.name)." : "\(r.count) received from “\(r.sender.name)”. You haven’t compared safety numbers, so this may not be who you think."
                    taking = false; done(url)
                }
            } catch VaultError.closed { taking = false // still waiting for the next unlock
            } catch { taking = false; stuck = (url, error.localizedDescription) }
        }
    }
    private func autoBackup() async { guard let e = try? model.manager.header().recovery else { return }; do { try await BackupService.run(store, envelope: e) } catch VaultError.closed {} catch VaultError.busy {} catch { failure = .init("Automatic backup didn’t finish. \(error.localizedDescription)") } }
}

struct ProgressSheet: View {
    let progress: ImportProgress
    var doing = "Folding away"
    var body: some View {
        let f = progress.total == 0 ? 0 : Double(progress.done) / Double(progress.total)
        HStack(spacing: 14) {
            FoldMark(size: 34)
            VStack(alignment: .leading, spacing: 5) { Text("\(doing) \(progress.done) of \(progress.total)").font(.subheadline.weight(.semibold)); ProgressView(value: f).tint(.coral) }
        }.padding(14).frame(maxWidth: 420).glassEffect(in: .rect(cornerRadius: 22)).padding().accessibilityElement(children: .combine)
    }
}

// MARK: Import

@MainActor @Observable final class Importer {
    var photos = false
    var files = false
    var camera = false
    var scanner = false
    var voice = false
    /// A part of the Library someone asked to be shown, such as Collections. The Library clears it once shown.
    var show: String?
    var album: UUID?
    var originals: [String] = []
    var livePhotos = 0
    /// Live Photos whose moving half is safely in the vault too.
    private var whole: Set<String> = []
    var offerDelete = false
    var failure: Failure?
    func openCamera() { if UIImagePickerController.isSourceTypeAvailable(.camera) { camera = true } else { failure = .init("This device has no camera available.") } }

        /// For something that exists nowhere else, such as a new photo. The vault stays open behind the lock screen until it is saved.
    func capture(_ r: Result<VaultStore.Incoming, Error>, into store: VaultStore) {
        switch r {
        case .failure(let e): failure = .init("That wasn’t saved. \(e.localizedDescription)")
        case .success(let i):
            store.beginWork(); let album = album
            Task { defer { store.endWork() }; do { try await store.add(i, to: album); Haptic.crease() } catch { AppModel.shared.tell("Your last capture wasn’t saved. \(error.localizedDescription)", about: store.session.vaultID) } }
        }
    }

    /// When Photos says a picture was taken. Asked only if Foldlatch can already see the library, so no prompt appears for it.
    /// Where Photos says it was taken, only if Foldlatch already has Photos access, so this never asks.
    static func place(_ asset: String) -> [Double]? {
        guard [.authorized, .limited].contains(PHPhotoLibrary.authorizationStatus(for: .readWrite)), let l = PHAsset.fetchAssets(withLocalIdentifiers: [asset], options: nil).firstObject?.location else { return nil }
        return [l.coordinate.latitude, l.coordinate.longitude]
    }
    static func taken(_ asset: String) -> Date? {
        guard [.authorized, .limited].contains(PHPhotoLibrary.authorizationStatus(for: .readWrite)) else { return nil }
        return PHAsset.fetchAssets(withLocalIdentifiers: [asset], options: nil).firstObject?.creationDate
    }
    func run(_ work: [(assetID: String?, load: () async throws -> VaultStore.Incoming)], into store: VaultStore) async {
        guard store.progress == nil else { failure = .init("Another import is still running."); return }
        guard Plus.shared.canAdd(work.count, to: store) else { failure = .init("The free plan keeps up to \(Plus.shared.plan.freeItems) items. Foldlatch Plus, in Settings, has no limit. Everything you already have stays yours to view and export."); return }
        // Where this import goes is settled now. Another button may change `album` while it runs.
        var p = ImportProgress(total: work.count), done: [String] = [], live = 0; let album = album; store.progress = p; whole = []
        let island = AppModel.shared.showsImport(of: work.count)
        if island { LiveStatus.start(.working(done: 0, total: work.count)) }
        for w in work {
            if store.isClosing { break }
            do { var i = try await w.load(); if let a = w.assetID { if i.takenAt == nil { i.takenAt = Self.taken(a) }; if i.place == nil { i.place = Self.place(a) } }; try await store.add(i, to: album); if i.stillOnly { live += 1 } else if let a = w.assetID { done.append(a); if i.motion != nil { whole.insert(a) } } } catch { p.failed.append(error.localizedDescription) }
            p.done += 1; store.progress = p
            if island { LiveStatus.update(.working(done: p.done, total: p.total)) }
        }
        store.progress = nil
        let saved = p.done - p.failed.count
        guard !store.isClosing, !AppModel.shared.isOther(store) else { if saved < p.total { AppModel.shared.tell("The vault locked after \(saved) of \(p.total) were imported. The rest are still where they were.", about: store.session.vaultID) }; return }
        if island { if AppModel.shared.prefs.lockDelay > 0 { LiveStatus.update(.open) } else { LiveStatus.end() } }
        if p.failed.isEmpty { UINotificationFeedbackGenerator().notificationOccurred(.success) } else { failure = .init("\(p.failed.count) of \(p.total) couldn’t be imported. Their originals were not touched. \(p.failed[0])") }
        originals = done; livePhotos = live; offerDelete = !done.isEmpty
        if done.isEmpty, live > 0, p.failed.isEmpty { failure = .init("The motion in \(live == 1 ? "that Live Photo" : "those Live Photos") couldn’t be read, so only the still was saved. The originals were left in Photos.") }
    }
    func deleteOriginals() async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else { failure = .init("Foldlatch isn’t allowed to remove photos. You can delete the originals in Photos."); return }
        let found = PHAsset.fetchAssets(withLocalIdentifiers: originals, options: nil); var assets: [PHAsset] = [], live = 0
        // Checked again here, because the picker doesn't always say that something is a Live Photo.
        found.enumerateObjects { a, _, _ in if a.mediaSubtypes.contains(.photoLive), !self.whole.contains(a.localIdentifier) { live += 1 } else { assets.append(a) } }
        if assets.isEmpty, live > 0 { failure = .init("Only the stills of those Live Photos were saved, so their originals were left in Photos."); return }
        guard assets.count > 0 else { failure = .init("Foldlatch can’t see those originals. You can delete them in Photos."); return }
        do { try await PHPhotoLibrary.shared().performChanges { PHAssetChangeRequest.deleteAssets(assets as NSArray) } } catch { failure = .init("The originals are still in Photos.") }
    }
}

extension UTType { var isLivePhoto: Bool { conforms(to: .livePhoto) || identifier.contains("live-photo") } }

/// Takes a Live Photo apart into its still and its film, in a protected folder that import empties.
enum LivePhotoFiles {
    static func write(_ p: PHLivePhoto) async throws -> VaultStore.Incoming {
        let all = PHAssetResource.assetResources(for: p)
        guard let still = all.first(where: { $0.type == .fullSizePhoto }) ?? all.first(where: { $0.type == .photo }), let film = all.first(where: { $0.type == .fullSizePairedVideo }) ?? all.first(where: { $0.type == .pairedVideo }) else { throw VaultError.unsupported }
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
        do {
            let ext = UTType(still.uniformTypeIdentifier)?.preferredFilenameExtension ?? "heic", base = ((still.originalFilename as NSString).lastPathComponent as NSString).deletingPathExtension, name = (base.isEmpty ? "Live Photo" : base) + "." + ext
            let a = dir.appending(path: "still.\(ext)"), b = dir.appending(path: "film.mov"), o = PHAssetResourceRequestOptions(); o.isNetworkAccessAllowed = true
            try await PHAssetResourceManager.default().writeData(for: still, toFile: a, options: o); try await PHAssetResourceManager.default().writeData(for: film, toFile: b, options: o)
            guard try b.fileSize() > 0 else { throw VaultError.damaged }
            return .init(url: a, name: name, type: UTType(still.uniformTypeIdentifier) ?? .heic, motion: b)
        } catch { try? FileManager.default.removeItem(at: dir); throw error }
    }
}

struct PickedFile: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { try copy($0) }
        FileRepresentation(importedContentType: .image) { try copy($0) }
    }
    private static func copy(_ f: ReceivedTransferredFile) throws -> PickedFile { .init(url: try TemporaryCopy.make(f.file)) }
}
enum TemporaryCopy {
    static func make(_ u: URL) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
        let to = dir.appending(path: u.lastPathComponent); try FileManager.default.copyItem(at: u, to: to); try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: to.path); return to
    }
    static func write(_ d: Data, _ name: String) throws -> URL {
        let to = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString)-\(name)"); try d.write(to: to, options: .completeFileProtection); return to
    }
}
extension VaultStore.Incoming {
    init(file u: URL, name: String? = nil) { self.init(url: u, name: name ?? u.lastPathComponent, type: UTType(filenameExtension: u.pathExtension) ?? .data) }
}

struct ImportSheets: ViewModifier {
    @Environment(VaultStore.self) private var store
    @Bindable var importer: Importer
    @State private var picked: [PhotosPickerItem] = []
    func body(content: Content) -> some View {
        content
            .photosPicker(isPresented: $importer.photos, selection: $picked, matching: .any(of: [.images, .videos]), preferredItemEncoding: .current, photoLibrary: .shared())
            .onChange(of: picked) { _, items in
                guard !items.isEmpty else { return }; picked = []
                Task { await importer.run(items.map { i in (i.itemIdentifier, {
                    let live = i.supportedContentTypes.contains { $0.isLivePhoto }
                    if live, let p = try? await i.loadTransferable(type: PHLivePhoto.self), let both = try? await LivePhotoFiles.write(p) { return both }
                    guard let f = try await i.loadTransferable(type: PickedFile.self) else { throw VaultError.unsupported }; var n = VaultStore.Incoming(file: f.url); n.stillOnly = live; return n
                }) }, into: store) }
            }
            .fileImporter(isPresented: $importer.files, allowedContentTypes: [.item], allowsMultipleSelection: true) { r in
                switch r {
                case .success(let urls): Task { await importer.run(urls.map { u in (nil, { let ok = u.startAccessingSecurityScopedResource(); defer { if ok { u.stopAccessingSecurityScopedResource() } }; return .init(file: try TemporaryCopy.make(u)) }) }, into: store) }
                case .failure(let e): importer.failure = .init(e)
                }
            }
            .fullScreenCover(isPresented: $importer.camera) { CameraView { r in importer.capture(r.map { .init(file: $0) }, into: store) }.ignoresSafeArea() }
            .sheet(isPresented: $importer.voice) { VoiceNoteView(album: importer.album).presentationDetents([.large]) }
            .fullScreenCover(isPresented: $importer.scanner) { ScannerView { r in importer.capture(r.map { .init(file: $0, name: "Scan \(Date.now.formatted(date: .abbreviated, time: .shortened)).pdf") }, into: store) }.ignoresSafeArea() }
            .alert("Remove the originals from Photos?", isPresented: $importer.offerDelete) { Button("Remove \(importer.originals.count)", role: .destructive) { Task { await importer.deleteOriginals() } }; Button("Keep them", role: .cancel) {} } message: { Text((importer.livePhotos > 0 ? "The motion in \(importer.livePhotos) Live Photos couldn’t be read, so those originals stay in Photos. " : "") + "Your vault’s copies were checked. Photos keeps removed items in Recently Deleted for up to 30 days.") }
            .failureAlert($importer.failure)
    }
}

/// Straight from the lens into the vault. What it takes is never in Photos.
/// The buttons at the end of the bar. On iPad, iOS hides separate ones in a menu of its own next to the tabs, so there they travel as one.
struct BarItems<C: View>: ToolbarContent {
    @ViewBuilder let buttons: C
    var body: some ToolbarContent {
        if UIDevice.current.userInterfaceIdiom == .pad { ToolbarItem(placement: .topBarTrailing) { HStack(spacing: 18) { buttons }.padding(.horizontal, 6) } }
        else { ToolbarItemGroup(placement: .topBarTrailing) { buttons } }
    }
}
struct CameraButton: View {
    @Environment(Importer.self) private var importer
    var album: UUID?
    var body: some View { Button("Take a photo or video", systemImage: "camera") { importer.album = album; importer.openCamera() } }
}
struct AddMenu: View {
    @Environment(Importer.self) private var importer
    var album: UUID?
    var body: some View {
        Menu {
            Button("Photos and videos", systemImage: "photo.on.rectangle") { importer.album = album; importer.photos = true }
            Button("Files", systemImage: "folder") { importer.album = album; importer.files = true }
            Button("Take a photo or video", systemImage: "camera") { importer.album = album; importer.openCamera() }
            if ScannerView.isAvailable { Button("Scan papers", systemImage: "doc.viewfinder") { importer.album = album; importer.scanner = true } }
            Button("Voice note", systemImage: "mic") { importer.album = album; importer.voice = true }
        } label: { Label("Add", systemImage: "plus") }
    }
}
