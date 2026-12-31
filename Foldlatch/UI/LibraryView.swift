import SwiftUI

enum Place: Hashable {
    case all, favorites, trash, duplicates, videos, live, animated, voice, documents, recent, screenshots, panoramas, receipts, handwriting, pets, map
    var title: String { switch self { case .all: "Everything"; case .favorites: "Favourites"; case .trash: "Recently Deleted"; case .duplicates: "Duplicates"; case .videos: "Videos"; case .live: "Live Photos"; case .animated: "Animated"; case .voice: "Voice Notes"; case .documents: "Documents"; case .recent: "Recently Added"; case .screenshots: "Screenshots"; case .panoramas: "Panoramas"; case .receipts: "Receipts"; case .handwriting: "Handwriting"; case .pets: "Pets"; case .map: "Map" } }
    var icon: String { switch self { case .all: "photo.on.rectangle"; case .favorites: "heart"; case .trash: "trash"; case .duplicates: "square.on.square"; case .videos: "video"; case .live: "livephoto"; case .animated: "square.stack.3d.forward.dottedline"; case .voice: "waveform"; case .documents: "doc.text"; case .recent: "square.and.arrow.down"; case .screenshots: "camera.viewfinder"; case .panoramas: "pano"; case .receipts: "receipt"; case .handwriting: "pencil.and.scribble"; case .pets: "pawprint"; case .map: "map" } }
    /// Worked out from what each item is and what this phone saw in it. Nothing is sent anywhere to sort them.
    func holds(_ i: VaultItem) -> Bool {
        let ratio = Double(i.width ?? 0) / Double(max(1, i.height ?? 1))
        let words = Set(i.labels)
        switch self {
        case .favorites: return i.favorite
        case .map: return i.place != nil
        case .videos: return i.kind == .video
        case .live: return i.motion != nil
        case .animated: return i.utType.conforms(to: .gif)
        case .voice: return i.isVoice
        case .documents: return i.kind == .document && !i.isVoice
        case .recent: return i.addedAt > .now.addingTimeInterval(-30 * 86_400)
        case .screenshots: return i.kind == .photo && i.utType.conforms(to: .png) && (abs(1 / max(ratio, 0.01) - 2.17) < 0.08 || abs(ratio - 2.17) < 0.08 || i.filename.localizedCaseInsensitiveContains("screenshot"))
        case .panoramas: return i.kind == .photo && max(ratio, 1 / max(ratio, 0.01)) >= 2.6 && (i.width ?? 0) >= 2000
        case .receipts: return i.kind == .photo && (words.contains("receipt") || (i.text ?? "").range(of: "\\b(TOTAL|SUBTOTAL|RECEIPT|VAT)\\b", options: [.regularExpression, .caseInsensitive]) != nil)
        case .handwriting: return i.kind == .photo && words.contains("handwriting")
        case .pets: return i.kind != .document && !words.isDisjoint(with: ["dog", "cat", "canine", "feline", "puppy", "kitten"])
        default: return true
        }
    }
}

/// A folded sheet. Locked albums stay creased shut and show nothing of what's inside.
struct AlbumCard: View {
    @Environment(VaultStore.self) private var store
    let album: Album
    var body: some View {
        let t = Color.tint(album.tint), shut = album.lock != nil && !store.openedAlbums.contains(album.id), items = shut ? [] : store.items(in: album.id)
        VStack(alignment: .leading, spacing: 9) {
            ZStack {
                FoldedSheet(fold: shut ? 0 : 30).fill(LinearGradient(colors: [t.front, t.back], startPoint: .topLeading, endPoint: .bottomTrailing))
                if shut {
                    HStack(spacing: 0) { Color.white.opacity(0.13); Color.black.opacity(0.13) }.clipShape(FoldedSheet(fold: 0))
                    Keyhole().fill(Color.night.opacity(0.85)).frame(width: 26, height: 44)
                } else { CoverArt(photos: store.albumCover(album), seed: album.tint).clipShape(FoldedSheet(fold: 30)).allowsHitTesting(false); FoldFlap(fold: 30).fill(t.back) }
            }.aspectRatio(1, contentMode: .fit).shadow(color: .black.opacity(0.14), radius: 8, y: 5)
            VStack(alignment: .leading, spacing: 1) { Text(album.name).font(.headline).lineLimit(1); Text(shut ? "Locked" : .inflect("^[\(items.count) item](inflect: true)")).font(.subheadline).foregroundStyle(Color.inkSoft) }
        }.contentShape(.rect).accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
    }
}

struct Thumb: View {
    @Environment(VaultStore.self) private var store
    let item: VaultItem
    var fit = false
    @State private var image: CGImage?
    var body: some View {
        Color.ink.opacity(0.08).overlay {
            if item.isVoice { VoiceTile(item: item) }
            else if let image { if fit { Color.black.opacity(0.9).overlay { Image(decorative: image, scale: 1).resizable().scaledToFit() } } else { Image(decorative: image, scale: 1).resizable().scaledToFill() } }
            else if item.thumbID == nil { VStack(spacing: 6) { Image(systemName: item.kind == .video ? "video" : "doc.text").font(.title2); Text(item.filename).font(.caption2).lineLimit(2).multilineTextAlignment(.center) }.foregroundStyle(Color.inkSoft).padding(6) }
        }.clipped().task(id: item.thumbID) { image = await store.thumbnail(item) }
    }
}

/// Shows the viewer for a grid that has no ViewerHosting above it. Grids in the app use the host, so this is the fallback.
struct Opener: View, Equatable {
    struct Opening: Identifiable { let id: UUID, items: [VaultItem], space: Namespace.ID }
    @Binding var opened: Opening?
    let space: Namespace.ID
    var body: some View { Color.clear.fullScreenCover(item: $opened) { o in ViewerView(items: o.items, start: o.id).navigationTransition(.zoom(sourceID: o.id, in: space)) } }
    static func == (a: Self, b: Self) -> Bool { a.space == b.space }
}

struct ItemGrid: View {
    let items: [VaultItem]
    let selecting: Bool
    @Binding var selection: Set<UUID>
    @Namespace private var space
    @State private var width: CGFloat = 390
    @State private var opened: Opener.Opening?
    @Environment(ViewerHost.self) private var host: ViewerHost?
    @State private var sweep: (start: Int, before: Set<UUID>, adding: Bool)?
    /// How far in the grid is zoomed: pinching moves between these, as in Photos.
    @AppStorage("grid.level") private var level = 1
    /// Photos' aspect-ratio grid: each picture whole, on a dark square.
    @AppStorage("grid.fit") private var fit = false
    @State private var pinch: CGFloat = 1
    @State private var anchor: UnitPoint = .center
    static let levels = [2, 3, 5, 7, 13]
    private var gap: CGFloat { columns >= 7 ? 1 : 1.5 }
    private var columns: Int { let base = Self.levels[min(max(level, 0), Self.levels.count - 1)]; return width > 700 ? base * 2 : base }
    private var side: CGFloat { max(1, (width - gap * CGFloat(columns - 1)) / CGFloat(columns)) }
    var body: some View {
        let grid = Array(repeating: GridItem(.fixed(side), spacing: gap), count: columns)
        LazyVGrid(columns: grid, spacing: gap) { ForEach(items) { tile($0).id($0.id) } }.scrollTargetLayout()
        .scaleEffect(pinch, anchor: anchor)
        .frame(maxWidth: .infinity).onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .simultaneousGesture(drag, isEnabled: selecting).scrollDisabled(sweep != nil)
        .simultaneousGesture(zoom)
        .accessibilityZoomAction { a in step(a.direction == .zoomIn ? -1 : 1) }
        .background { Opener(opened: $opened, space: space).equatable() }
    }
    private func tile(_ i: VaultItem) -> some View {
        Button { if selecting { toggle(i.id) } else { let o = Opener.Opening(id: i.id, items: items, space: space); if let host { host.opened = o } else { opened = o } } } label: { cell(i) }.buttonStyle(.plain).matchedTransitionSource(id: i.id, in: space)
            .accessibilityLabel(label(i)).accessibilityAddTraits(selection.contains(i.id) ? .isSelected : [])
    }
    /// Spreading two fingers shows fewer, bigger tiles; pinching shows more. The grid follows the fingers, then settles on the nearest size.
    private var zoom: some Gesture {
        MagnifyGesture(minimumScaleDelta: 0.02)
            .onChanged { v in if pinch == 1 { anchor = v.startAnchor }; pinch = min(1.5, max(0.67, v.magnification)) }
            .onEnded { v in
                let m = v.magnification
                withAnimation(.snappy(duration: 0.32)) { pinch = 1; if m > 1.12 { step(-1, haptic: false) } else if m < 0.89 { step(1, haptic: false) } }
            }
    }
    private func step(_ by: Int, haptic: Bool = true) {
        let next = min(Self.levels.count - 1, max(0, level + by)); guard next != level else { return }
        if haptic { withAnimation(.snappy(duration: 0.32)) { level = next } } else { level = next }
        Haptic.select()
    }
    private func cell(_ i: VaultItem) -> some View {
        let on = selection.contains(i.id)
        return Thumb(item: i, fit: fit).frame(width: side, height: side)
            .overlay(alignment: .bottom) { if side > 44 { badges(i) } }
            .overlay { if on { Color.coral.opacity(0.25) } }
            .overlay(alignment: .topTrailing) { if selecting { Image(systemName: on ? "checkmark.circle.fill" : "circle").symbolRenderingMode(.palette).foregroundStyle(.white, on ? Color.coralFill : .white).font(.title3).shadow(radius: 2).padding(6) } }
            .clipped().scaleEffect(on ? 0.93 : 1).animation(.spring(duration: 0.25), value: on).contentShape(.rect)
    }
    /// As in Photos: a heart bottom left, a video's length bottom right, on a soft shade so they read on any picture.
    private func badges(_ i: VaultItem) -> some View {
        let length = i.duration.flatMap { $0.isFinite && $0 >= 0 && $0 < 1_000_000 ? Duration.seconds($0).formatted(.time(pattern: .minuteSecond)) : nil }
        return HStack(spacing: 3) {
            if i.favorite { Image(systemName: "heart.fill") }
            if i.motion != nil { Image(systemName: "livephoto") }
            if i.expiresAt != nil { Image(systemName: "hourglass") }
            Spacer(minLength: 0)
            if let length { Text(length).monospacedDigit() }
        }
        .font(.system(size: columns >= 5 ? 9 : 11, weight: .semibold)).foregroundStyle(.white).padding(.horizontal, 5).padding(.bottom, 4).padding(.top, 10)
        .background(LinearGradient(colors: [.clear, .black.opacity(i.favorite || i.duration != nil || i.motion != nil || i.expiresAt != nil ? 0.35 : 0)], startPoint: .top, endPoint: .bottom))
    }
    private func label(_ i: VaultItem) -> String { "\(i.kind == .document ? i.filename : i.motion != nil ? "Live Photo" : i.kind.rawValue.capitalized), \(i.createdAt.formatted(date: .abbreviated, time: .omitted))\(i.favorite ? ", favourite" : "")" }
    private func toggle(_ id: UUID) { if selection.remove(id) == nil { selection.insert(id) }; Haptic.select() }
    private func index(_ p: CGPoint) -> Int { min(items.count - 1, max(0, Int(p.y / (side + gap)) * columns + min(columns - 1, max(0, Int(p.x / (side + gap)))))) }
    /// Dragging sideways selects a run of items; dragging up or down still scrolls.
    private var drag: some Gesture {
        DragGesture(minimumDistance: 14).onChanged { v in
            guard !items.isEmpty else { return }
            if sweep == nil {
                guard abs(v.translation.width) > abs(v.translation.height) else { return }
                let s = index(v.startLocation); sweep = (s, selection, !selection.contains(items[s].id))
            }
            guard let s = sweep else { return }
            let e = index(v.location), run = Set(items[min(s.start, e)...max(s.start, e)].map(\.id)), next = s.adding ? s.before.union(run) : s.before.subtracting(run)
            if next != selection { selection = next; Haptic.select() }
        }.onEnded { _ in sweep = nil }
    }
}

/// Actions for selected items, shared by every collection.
struct SelectionBar: View {
    @Environment(VaultStore.self) private var store
    let items: [VaultItem]; let inTrash: Bool
    @Binding var selection: Set<UUID>
    @Binding var failure: Failure?
    let finish: () -> Void
    @State private var moving = false
    @State private var exporting = false
    @State private var sending = false
    @State private var linking = false
    @State private var expiring = false
    @State private var erase = false
    @State private var making = false
    @State private var clipping = false
    @State private var busy = false
    private var canClip: Bool { (2...20).contains(chosen.count) && chosen.allSatisfy { $0.kind != .document && !$0.isRestricted } }
    private var canMake: Bool { (2...10).contains(chosen.count) && chosen.allSatisfy { $0.kind == .photo && !$0.isRestricted } }
    private var chosen: [VaultItem] { items.filter { selection.contains($0.id) } }
    var body: some View {
        HStack {
            if inTrash {
                Button("Put back", systemImage: "arrow.uturn.backward") { run { try store.restore(selection) } }; Spacer(); Button("Delete forever", systemImage: "trash.slash", role: .destructive) { erase = true }
            } else {
                Button("Export a plain copy", systemImage: "square.and.arrow.up.trianglebadge.exclamationmark") { Task { if await Reauth.ask("Export copies that aren’t encrypted") { exporting = true } } }; Spacer()
                Menu("Share", systemImage: "paperplane") { Button("Send privately", systemImage: "lock.shield") { sending = true }; Button("Share by link", systemImage: "link") { linking = true } }; Spacer()
                Button("Move", systemImage: "folder") { moving = true }; Spacer()
                Menu("More", systemImage: "ellipsis.circle") { Button("Make a collage", systemImage: "rectangle.3.group") { making = true }.disabled(!canMake); Button("Make a clip", systemImage: "movieclapper") { clipping = true }.disabled(!canClip); Button("Favourite", systemImage: "heart") { run { try store.setFavorite(selection, true) } }; Button("Remove favourite", systemImage: "heart.slash") { run { try store.setFavorite(selection, false) } }; Button("Delete on a date", systemImage: "hourglass") { expiring = true } }; Spacer()
                Button("Trash", systemImage: "trash", role: .destructive) { run { try store.moveToTrash(selection) } }
            }
        }
        .labelStyle(.iconOnly).font(.title3).buttonStyle(.borderless).disabled(selection.isEmpty || busy).padding(.horizontal, 24).frame(maxWidth: 520, minHeight: 58).glassEffect(in: .capsule).padding(.horizontal).padding(.bottom, 6)
        .confirmationDialog("Move to", isPresented: $moving, titleVisibility: .visible) { ForEach(store.index.albums) { a in Button(a.name) { move(to: a.id) } }; Button("No album") { move(to: nil) } }
        .confirmationDialog(String.inflect("Delete ^[\(selection.count) item](inflect: true) forever?"), isPresented: $erase, titleVisibility: .visible) { Button("Delete forever", role: .destructive) { run { try store.deleteForever(selection) } } } message: { Text("This can’t be undone.") }
        .fullScreenCover(isPresented: $making, onDismiss: finish) { CollageView(items: chosen) }
        .fullScreenCover(isPresented: $clipping, onDismiss: finish) { ClipView(items: chosen) }
        .sheet(isPresented: $exporting, onDismiss: finish) { ExportView(items: chosen) }
        .sheet(isPresented: $sending, onDismiss: finish) { NavigationStack { SendView(items: chosen) } }
        .sheet(isPresented: $linking, onDismiss: finish) { NavigationStack { InPlus(perk: .links) { LinkView(items: chosen.filter { !$0.isRestricted }, records: []) } } }
        .sheet(isPresented: $expiring) { ExpiryView(ids: selection, done: finish) }
    }
    private func run(_ a: () throws -> Void) { do { try withAnimation { try a() }; Haptic.crease(); finish() } catch { failure = .init(error) } }
    /// Into or out of a PIN album, every file changes key, which can take a while, so that is done off the main thread.
    private func move(to album: UUID?) {
        let ids = selection
        guard store.changesKeys(ids, to: album) else { run { try store.move(ids, to: album) }; return }
        busy = true; Task { defer { busy = false }; do { try await store.relocate(ids, to: album); Haptic.crease(); finish() } catch { failure = .init(error) } }
    }
}

struct ExpiryView: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let ids: Set<UUID>; let done: () -> Void
    @State private var date = Date.now.addingTimeInterval(7 * 86_400)
    @State private var failure: Failure?
    var body: some View {
        NavigationStack {
            PaperForm {
                Section { DatePicker("Delete after", selection: $date, in: Date.now...) } footer: { Text("Deleted for good, without going to the trash, the next time you open the vault after this date.") }
                Button("Keep forever") { set(nil) }
            }.paperBackground().navigationTitle("Delete on a date").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }; ToolbarItem(placement: .confirmationAction) { Button("Set") { set(date) } } }.failureAlert($failure)
        }.presentationDetents([.medium])
    }
    private func set(_ d: Date?) { do { try store.setExpiry(ids, d); dismiss(); done() } catch { failure = .init(error) } }
}

struct CollectionView: View {
    @Environment(VaultStore.self) private var store
    let place: Place
    @State private var selecting = false
    @State private var selection: Set<UUID> = []
    @State private var failure: Failure?
    private var items: [VaultItem] { place == .trash ? store.trash : Array(store.visible.filter(place.holds).reversed()) }
    var body: some View {
        ScrollView {
            if items.isEmpty { EmptyFold(title: place == .trash ? "The trash is empty" : place == .favorites ? "No favourites yet" : "Nothing here yet", message: place == .trash ? "Things you delete wait here for 30 days." : "Tap the heart on anything you love.").padding(.top, 60) }
            else { if place == .trash { Text("Items are deleted for good after 30 days.").font(.subheadline).foregroundStyle(Color.inkSoft).padding() }; ItemGrid(items: items, selecting: selecting, selection: $selection) }
        }.defaultScrollAnchor(place == .trash || items.count < 40 ? .top : .bottom, for: .initialOffset).defaultScrollAnchor(.top, for: .alignment).paperBackground().navigationTitle(place.title).navigationBarTitleDisplayMode(.inline)
        .modifier(Selecting(items: items, inTrash: place == .trash, selecting: $selecting, selection: $selection, failure: $failure))
        .onAppear { if place == .all { selecting = true } }
    }
}

struct Selecting: ViewModifier {
    let items: [VaultItem]; var inTrash = false; var more: AnyView?
    @Binding var selecting: Bool; @Binding var selection: Set<UUID>; @Binding var failure: Failure?
    func body(content: Content) -> some View {
        content.toolbar {
            if selecting { ToolbarItem(placement: .topBarTrailing) { Button(selection.count == items.count ? "None" : "All") { selection = selection.count == items.count ? [] : Set(items.map(\.id)) } } }
            BarItems { if !items.isEmpty { Button(selecting ? "Done" : "Select") { withAnimation { selecting.toggle(); selection = [] } } }; if !selecting, let more { more } }
        }
        .toolbar(selecting ? .hidden : .automatic, for: .tabBar)
        .safeAreaInset(edge: .bottom) { if selecting { SelectionBar(items: items, inTrash: inTrash, selection: $selection, failure: $failure) { withAnimation { selecting = false; selection = [] } }.transition(.move(edge: .bottom).combined(with: .opacity)) } }
        .failureAlert($failure)
    }
}

struct AlbumView: View {
    @Environment(VaultStore.self) private var store
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    @State private var selecting = false
    @State private var selection: Set<UUID> = []
    @State private var failure: Failure?
    @State private var editing = false
    @State private var deleting = false
    @State private var show = false
    @State private var pinning = false
    @State private var pin = ""
    /// Why the recovery key is being asked for: before a first PIN, or before an older album's contents are locked with its PIN.
    enum Proving: Int, Identifiable { case pin, upgrade; var id: Int { rawValue } }
    @State private var proving: Proving?
    @State private var proved: Proving?
    @State private var notice: String?
    @State private var removing = false
    private static let prove = "This album’s photos and files will be locked with its PIN. If the PIN is ever forgotten, your recovery key is the only other way in. Type it once now, so we know you have it."
    var body: some View {
        if let a = store.album(id) {
            let shut = a.lock != nil && !store.openedAlbums.contains(id), items = shut ? [] : store.items(in: id)
            Group {
                if shut { AlbumGate(album: a).toolbarColorScheme(.dark, for: .navigationBar) } else {
                    ScrollView { if items.isEmpty { EmptyFold(title: "An empty sheet", message: "Add something, or move things here from your library.").padding(.top, 60) } else { ItemGrid(items: items.reversed(), selecting: selecting, selection: $selection) } }.defaultScrollAnchor(items.count < 40 ? .top : .bottom, for: .initialOffset).defaultScrollAnchor(.top, for: .alignment)
                        .modifier(Selecting(items: items, more: AnyView(Group { CameraButton(album: id); AddMenu(album: id); menu(a, items) }), selecting: $selecting, selection: $selection, failure: $failure))
                }
            }.disabled(removing).paperBackground().navigationTitle(a.name).navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $editing) { AlbumEditor(album: a) }.fullScreenCover(isPresented: $show) { SlideshowView(items: items) }
            .alert("Album PIN", isPresented: $pinning) { SecureField("6 to 12 digits", text: $pin).keyboardType(.numberPad); Button("Set") { let p = pin; pin = ""; guard (6...12).contains(p.count), p.allSatisfy(\.isNumber) else { failure = .init("Use 6 to 12 digits."); return }; guard !WeakPIN.isWeak(p) else { failure = .init(WeakPIN.refusal); return }; Task { do { try await store.lockAlbum(id, pin: p); Haptic.crease() } catch VaultError.needsRecoveryKey { proving = .pin } catch { failure = .init(error) } } }; Button("Cancel", role: .cancel) { pin = "" } } message: { Text("Use 6 to 12 digits, different from your vault PIN. This album’s photos and files are locked with this PIN, even while your vault is open. If you forget it, only your recovery key can undo it.") }
            .sheet(item: $proving, onDismiss: { guard let p = proved else { return }; proved = nil; if p == .pin { pinning = true } else { finishUpgrade() } }) { why in RecoveryKeySheet(title: "Recovery key first", explanation: Self.prove, button: "Continue", made: { proved = why }) { r in try store.setUpTravel(r, manager: model.manager); proved = why; Haptic.unfold() } }
            .alert("One more step", isPresented: .init(get: { notice != nil }, set: { if !$0 { notice = nil } })) { Button("OK") {} } message: { Text(notice ?? "") }
            .confirmationDialog("Delete this album?", isPresented: $deleting, titleVisibility: .visible) { Button("Delete album", role: .destructive) { remove() } } message: { Text("What’s inside goes to the trash for 30 days.") }
        }
    }
    private func menu(_ a: Album, _ items: [VaultItem]) -> some View {
        Menu("Album options", systemImage: "ellipsis") {
            Button("Play slideshow", systemImage: "play.rectangle") { show = true }.disabled(!items.contains { $0.kind == .photo })
            Button("Edit album", systemImage: "pencil") { editing = true }
            if a.lock == nil { Button("Set a PIN", systemImage: "lock") { if store.index.travelKey == nil { proving = .pin } else { pinning = true } } } else {
                Button("Close album", systemImage: "lock") { store.closeAlbum(id) }
                if store.albumNeedsUpgrade(a) { Button("Lock contents with the PIN", systemImage: "lock.shield") { if store.index.travelKey == nil { proving = .upgrade } else { finishUpgrade() } } }
                Button("Remove PIN", systemImage: "lock.open") { Task { do { try await store.unlockAlbum(id); Haptic.crease() } catch { failure = .init(error) } } }
            }
            Button("Delete album", systemImage: "trash", role: .destructive) { deleting = true }
        }
    }
    private func remove() { removing = true; Task { defer { removing = false }; do { try await store.removeAlbum(id); dismiss() } catch { failure = .init(error) } } }
    /// An album from an older version locks its contents the next time its PIN is entered, so it is closed and the PIN asked for again.
    private func finishUpgrade() { store.closeAlbum(id); notice = "Enter the album PIN once more to finish." }
}

struct AlbumGate: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    let album: Album
    @State private var pin = ""
    @State private var busy = false
    @State private var wrong = false
    @State private var said = "That PIN didn’t match."
    @State private var forgot = false
    @State private var erasing = false
    @State private var failure: Failure?
    private var warning: String {
        "This deletes “\(album.name)” and everything in it without opening it. Nothing goes to the trash, and nobody can bring it back, not even with the PIN or your recovery key." + (store.index.backupBookmark == nil ? "" : " Copies in your backup folder are deleted the next time you back up.")
    }
    var body: some View {
        ZStack { Color.night.ignoresSafeArea(); GeometryReader { g in ScrollView { VStack(spacing: 24) { if !type.isAccessibilitySize { AlbumPaper(tint: album.tint, size: 84, locked: true) }; Text(wrong ? said : "This album has its own PIN").multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).font(.display(.title3)).foregroundStyle(.white); PINPad(pin: $pin, busy: busy) { go() }
            Button("Forgot the PIN?") { forgot = true }.font(.subheadline).foregroundStyle(.white).frame(minHeight: 44).contentShape(.rect).disabled(busy).accessibilityIdentifier("album-forgot")
        }.padding().frame(maxWidth: .infinity, minHeight: g.size.height) }.scrollBounceBehavior(.basedOnSize) } }
        // Kept in a menu, away from the PIN pad: it's only for an album nobody can open any more, and it never opens one.
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Menu("Locked album options", systemImage: "ellipsis") { Button("Delete without opening", systemImage: "trash", role: .destructive) { erasing = true }.accessibilityIdentifier("album-erase") }.disabled(busy).accessibilityIdentifier("album-gate-menu") } }
        .alert("Delete this album forever?", isPresented: $erasing) { Button("Delete forever", role: .destructive) { erase() }; Button("Cancel", role: .cancel) {} } message: { Text(warning) }
        .failureAlert($failure)
        .sheet(isPresented: $forgot) { RecoveryKeySheet(title: "Open with your recovery key", explanation: "This removes the album’s PIN and opens it. You can set a new PIN afterwards.", button: "Remove PIN and open") { r in try await store.rescueAlbum(album.id, with: r); Haptic.unfold() } }
    }
    private func erase() {
        busy = true
        Task { defer { busy = false }; guard await Reauth.ask("Delete a locked album forever") else { return }; do { try await store.destroyAlbum(album.id); Haptic.crease(); dismiss() } catch { failure = .init(error) } }
    }
    private func go() {
        busy = true; let p = pin
        // The pause makes guessing by hand slow even though the vault is already open.
        Task { defer { busy = false; pin = "" }; do { try await store.openAlbum(album.id, pin: p); Haptic.unfold() } catch { said = (error as? VaultError) == .wrongPIN ? "That PIN didn’t match." : error.localizedDescription; wrong = true; Haptic.refuse(); AccessibilityNotification.Announcement(said).post(); try? await Task.sleep(for: .seconds(1.5)) } }
    }
}

struct AlbumEditor: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let album: Album?
    @State private var name = ""
    @State private var tint = 0
    @State private var cover: UUID?
    @State private var failure: Failure?
    var body: some View {
        NavigationStack {
            PaperForm {
                Section("Name") { TextField("Album name", text: $name) }
                Section("Paper") { HStack { ForEach(Color.tints.indices, id: \.self) { i in Button { tint = i; Haptic.select() } label: { AlbumPaper(tint: i, size: 40).padding(5).overlay { if tint == i { RoundedRectangle(cornerRadius: 12).stroke(Color.ink, lineWidth: 2) } }.frame(maxWidth: .infinity, minHeight: 56) }.buttonStyle(.plain).accessibilityLabel(Color.tint(i).name).accessibilityAddTraits(tint == i ? .isSelected : []) } } }
                if let album, !store.items(in: album.id).isEmpty { Section("Cover") { ScrollView(.horizontal) { HStack { ForEach(store.items(in: album.id)) { i in Button { cover = i.id } label: { Thumb(item: i).frame(width: 72, height: 72).clipShape(.rect(cornerRadius: 8)).overlay { if cover == i.id { RoundedRectangle(cornerRadius: 8).stroke(Color.coral, lineWidth: 3) } } }.buttonStyle(.plain).accessibilityLabel(i.filename) } } } } }
            }.paperBackground().navigationTitle(album == nil ? "New album" : "Edit album").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }; ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty) } }.failureAlert($failure)
        }.onAppear { if let album { name = album.name; tint = album.tint; cover = album.coverID } }
    }
    private func save() { do { if let album { let picked = cover != album.coverID; try store.editAlbum(album.id) { $0.name = name; $0.tint = tint; $0.coverID = cover }; if picked, let cover { try store.setCover(VaultStore.coverKey(album), .photos([cover])) } } else { try store.createAlbum(name.trimmingCharacters(in: .whitespaces), tint: tint) }; Haptic.crease(); dismiss() } catch { failure = .init(error) } }
}

struct DuplicatesView: View {
    @Environment(VaultStore.self) private var store
    @State private var groups: [[VaultItem]]?
    @State private var failure: Failure?
    var body: some View {
        ScrollView {
            if let groups {
                if groups.isEmpty { EmptyFold(title: "No duplicates", message: "Every photo here is one of a kind.").padding(.top, 60) }
                LazyVStack(spacing: 16) { ForEach(groups, id: \.first!.id) { g in SheetCard { VStack(alignment: .leading, spacing: 12) {
                    ScrollView(.horizontal) { HStack { ForEach(g) { i in VStack { Thumb(item: i).frame(width: 110, height: 110).clipShape(.rect(cornerRadius: 10)); Text(i.id == best(g).id ? "Keep" : i.byteCount.formatted(.byteCount(style: .file))).font(.caption.weight(.medium)) }.accessibilityElement(children: .ignore).accessibilityAddTraits(.isImage).accessibilityLabel(label(i, in: g)) } } }
                    Button(String.inflect("Trash ^[\(g.count - 1) extra copy](inflect: true)")) { do { try store.moveToTrash(Set(g.map(\.id)).subtracting([best(g).id])); withAnimation { self.groups?.removeAll { $0 == g } }; Haptic.crease() } catch { failure = .init(error) } }.frame(minHeight: 44)
                } } } }.padding()
            } else { ProgressView().padding(80) }
        }.paperBackground().navigationTitle("Duplicates").task { let all = store.visible, found = await Task.detached(priority: .userInitiated) { VaultStore.duplicates(in: all) }.value; if !Task.isCancelled { groups = found } }.failureAlert($failure)
    }
    /// What a listener needs to tell the copies apart: what it shows, when, how large, and which one stays.
    private func label(_ i: VaultItem, in g: [VaultItem]) -> String {
        let what = i.labels.isEmpty ? i.filename : i.labels.prefix(3).joined(separator: ", ")
        return [i.id == best(g).id ? "Keep" : "Extra copy", what, i.createdAt.formatted(date: .abbreviated, time: .shortened), i.byteCount.formatted(.byteCount(style: .file))].joined(separator: ", ")
    }
    private func best(_ g: [VaultItem]) -> VaultItem { g.max { ($0.originalBlobID != nil ? 1 : 0, $0.favorite ? 1 : 0, $0.byteCount) < ($1.originalBlobID != nil ? 1 : 0, $1.favorite ? 1 : 0, $1.byteCount) }! }
}

struct SearchView: View {
    @Environment(VaultStore.self) private var store
    @State private var query = ""
    @State private var results: [VaultItem] = []
    @State private var records: [PrivateRecord] = []
    var body: some View {
        ScrollView {
            if query.isEmpty { EmptyFold(title: "Search inside your vault", message: "Try “beach”, “receipt”, a month, or words that appear in a photo. It all happens on this device.").padding(.top, 60) }
            else if results.isEmpty, records.isEmpty { ContentUnavailableView.search(text: query).padding(.top, 60) } else { LazyVStack(spacing: 14) { ForEach(records) { r in NavigationLink { RecordView(id: r.id) } label: { RecordRow(record: r) }.buttonStyle(.plain) } }.padding(.horizontal).foregroundStyle(Color.ink); ItemGrid(items: results, selecting: false, selection: .constant([])) }
        }.paperBackground().navigationTitle("Search").searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Things, words, places, months")
        .task(id: query) { try? await Task.sleep(for: .milliseconds(180)); if !Task.isCancelled { results = store.search(query); let w = query.lowercased().split(separator: " "); records = w.isEmpty ? [] : store.records.filter { $0.archived != true && $0.matches(w) } } }
    }
}

/// Where a tapped photo is handed to be shown. It sits above the tabs and lists, so nothing that redraws them can disturb the viewer.
@Observable final class ViewerHost { var opened: Opener.Opening? }
/// Shows the viewer for every grid inside it. Put it at the top of the app, and at the top of any sheet that holds a grid.
struct ViewerHosting: ViewModifier {
    @State private var host = ViewerHost()
    func body(content: Content) -> some View {
        content.environment(host).fullScreenCover(item: Bindable(host).opened) { o in ViewerView(items: o.items, start: o.id).navigationTransition(.zoom(sourceID: o.id, in: o.space)) }
    }
}
