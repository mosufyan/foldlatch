import SwiftUI

struct LibraryView: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.openTab) private var openTab
    @State private var naming = false
    @State private var failure: Failure?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                HStack { Text("Albums").font(.display(.title2)); Spacer(); Button("New album", systemImage: "plus") { naming = true }.font(.subheadline.weight(.medium)).frame(minHeight: 44) }
                if store.index.albums.isEmpty {
                    Button { naming = true } label: { SheetCard { HStack(spacing: 16) { AlbumPaper(tint: 1); VStack(alignment: .leading, spacing: 3) { Text("Make your first album").font(.headline); Text("Give it a cover, or a PIN of its own.").font(.subheadline).foregroundStyle(Color.inkSoft) } } } }.buttonStyle(.plain)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 16)], spacing: 20) { ForEach(store.index.albums) { a in NavigationLink(value: a.id) { AlbumCard(album: a) }.buttonStyle(.plain) } }
                }
                HStack { Text("Everything").font(.display(.title2)); Spacer(); NavigationLink("Select", value: Place.all).font(.subheadline.weight(.medium)).frame(minHeight: 44).opacity(store.visible.isEmpty ? 0 : 1) }
            }.padding(.horizontal, 18)
            if store.visible.isEmpty { EmptyFold(title: "Nothing folded away yet", message: "Tap + to bring in photos, videos or papers. They’re encrypted as they arrive.") }
            else { ItemGrid(items: store.visible, selecting: false, selection: .constant([])) }
        }
        .foregroundStyle(Color.ink).paperBackground().navigationTitle("Library")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { Button("Lock", systemImage: "lock") { AppModel.shared.lock() } }
            ToolbarItem(placement: .topBarLeading) { Button("Settings", systemImage: "gearshape") { openTab("settings") } }
            BarItems { Menu("More", systemImage: "ellipsis") {
                NavigationLink(value: Place.favorites) { Label("Favourites", systemImage: "heart") }
                NavigationLink(value: Place.duplicates) { Label("Find duplicates", systemImage: "square.on.square") }
                NavigationLink(value: Place.trash) { Label("Trash", systemImage: "trash") }
            }; CameraButton(); AddMenu() }
        }
        .navigationDestination(for: UUID.self) { AlbumView(id: $0) }
        .navigationDestination(for: Place.self) { p in switch p { case .all: CollectionView(place: .all); case .favorites: CollectionView(place: .favorites); case .trash: CollectionView(place: .trash); case .duplicates: DuplicatesView() } }
        .sheet(isPresented: $naming) { AlbumEditor(album: nil) }.failureAlert($failure)
    }
}
enum Place: Hashable { case all, favorites, trash, duplicates }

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
                } else if let c = store.cover(of: album) { Thumb(item: c).clipShape(FoldedSheet(fold: 30)).allowsHitTesting(false); FoldFlap(fold: 30).fill(t.back) } else { FoldFlap(fold: 30).fill(.white.opacity(0.4)) }
            }.aspectRatio(1, contentMode: .fit).shadow(color: .black.opacity(0.14), radius: 8, y: 5)
            VStack(alignment: .leading, spacing: 1) { Text(album.name).font(.headline).lineLimit(1); Text(shut ? "Locked" : .inflect("^[\(items.count) item](inflect: true)")).font(.subheadline).foregroundStyle(Color.inkSoft) }
        }.contentShape(.rect).accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
    }
}

struct Thumb: View {
    @Environment(VaultStore.self) private var store
    let item: VaultItem
    @State private var image: CGImage?
    var body: some View {
        Color.ink.opacity(0.08).overlay {
            if let image { Image(decorative: image, scale: 1).resizable().scaledToFill() }
            else if item.thumbID == nil { VStack(spacing: 6) { Image(systemName: item.kind == .video ? "video" : "doc.text").font(.title2); Text(item.filename).font(.caption2).lineLimit(2).multilineTextAlignment(.center) }.foregroundStyle(Color.inkSoft).padding(6) }
        }.clipped().task(id: item.thumbID) { image = await store.thumbnail(item) }
    }
}

struct ItemGrid: View {
    let items: [VaultItem]
    let selecting: Bool
    @Binding var selection: Set<UUID>
    @Namespace private var space
    @State private var width: CGFloat = 390
    @State private var opened: VaultItem?
    @State private var sweep: (start: Int, before: Set<UUID>, adding: Bool)?
    private let gap: CGFloat = 3
    private var columns: Int { max(3, Int(width / 128)) }
    private var side: CGFloat { max(1, (width - gap * CGFloat(columns - 1)) / CGFloat(columns)) }
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(side), spacing: gap), count: columns), spacing: gap) {
            ForEach(items) { i in
                Button { if selecting { toggle(i.id) } else { opened = i } } label: { cell(i) }.buttonStyle(.plain).matchedTransitionSource(id: i.id, in: space)
                    .accessibilityLabel(label(i)).accessibilityAddTraits(selection.contains(i.id) ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity).onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .simultaneousGesture(drag, isEnabled: selecting).scrollDisabled(sweep != nil)
        .fullScreenCover(item: $opened) { i in ViewerView(items: items, start: i.id).navigationTransition(.zoom(sourceID: i.id, in: space)) }
    }
    private func cell(_ i: VaultItem) -> some View {
        let on = selection.contains(i.id)
        return Thumb(item: i).frame(width: side, height: side)
            .overlay(alignment: .bottomTrailing) { if let d = i.duration, d.isFinite, d >= 0, d < 1_000_000 { Text(Duration.seconds(d).formatted(.time(pattern: .minuteSecond))).font(.caption2.weight(.semibold)).monospacedDigit().foregroundStyle(.white).padding(.horizontal, 5).padding(.vertical, 2).background(.black.opacity(0.6), in: .capsule).padding(5) } }
            .overlay(alignment: .bottomLeading) { HStack(spacing: 4) { if i.motion != nil { Image(systemName: "livephoto") }; if i.favorite { Image(systemName: "heart.fill") }; if i.expiresAt != nil { Image(systemName: "hourglass") } }.font(.caption2).foregroundStyle(.white).shadow(radius: 2).padding(6) }
            .overlay { if on { Color.coral.opacity(0.25) } }
            .overlay(alignment: .topTrailing) { if selecting { Image(systemName: on ? "checkmark.circle.fill" : "circle").symbolRenderingMode(.palette).foregroundStyle(.white, on ? Color.coralFill : .white).font(.title3).shadow(radius: 2).padding(6) } }
            .clipShape(FoldedSheet(fold: on ? 0 : 12, radius: 6)).scaleEffect(on ? 0.93 : 1).animation(.spring(duration: 0.25), value: on).contentShape(.rect)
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
        .labelStyle(.iconOnly).font(.title3).buttonStyle(.borderless).disabled(selection.isEmpty).padding(.horizontal, 24).frame(maxWidth: 520, minHeight: 58).glassEffect(in: .capsule).padding(.horizontal).padding(.bottom, 6)
        .confirmationDialog("Move to", isPresented: $moving, titleVisibility: .visible) { ForEach(store.index.albums) { a in Button(a.name) { run { try store.move(selection, to: a.id) } } }; Button("No album") { run { try store.move(selection, to: nil) } } }
        .confirmationDialog(String.inflect("Delete ^[\(selection.count) item](inflect: true) forever?"), isPresented: $erase, titleVisibility: .visible) { Button("Delete forever", role: .destructive) { run { try store.deleteForever(selection) } } } message: { Text("This can’t be undone.") }
        .fullScreenCover(isPresented: $making, onDismiss: finish) { CollageView(items: chosen) }
        .fullScreenCover(isPresented: $clipping, onDismiss: finish) { ClipView(items: chosen) }
        .sheet(isPresented: $exporting, onDismiss: finish) { ExportView(items: chosen) }
        .sheet(isPresented: $sending, onDismiss: finish) { NavigationStack { SendView(items: chosen) } }
        .sheet(isPresented: $linking, onDismiss: finish) { NavigationStack { InPlus(perk: .links) { LinkView(items: chosen.filter { !$0.isRestricted }, records: []) } } }
        .sheet(isPresented: $expiring) { ExpiryView(ids: selection, done: finish) }
    }
    private func run(_ a: () throws -> Void) { do { try withAnimation { try a() }; Haptic.crease(); finish() } catch { failure = .init(error) } }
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
    private var items: [VaultItem] { switch place { case .favorites: store.visible.filter(\.favorite); case .trash: store.trash; default: store.visible } }
    var body: some View {
        ScrollView {
            if items.isEmpty { EmptyFold(title: place == .trash ? "The trash is empty" : place == .favorites ? "No favourites yet" : "Nothing here yet", message: place == .trash ? "Things you delete wait here for 30 days." : "Tap the heart on anything you love.").padding(.top, 60) }
            else { if place == .trash { Text("Items are deleted for good after 30 days.").font(.subheadline).foregroundStyle(Color.inkSoft).padding() }; ItemGrid(items: items, selecting: selecting, selection: $selection) }
        }.paperBackground().navigationTitle(place == .trash ? "Trash" : place == .favorites ? "Favourites" : "Everything").navigationBarTitleDisplayMode(.inline)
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
    var body: some View {
        if let a = store.album(id) {
            let shut = a.lock != nil && !store.openedAlbums.contains(id), items = shut ? [] : store.items(in: id)
            Group {
                if shut { AlbumGate(album: a).toolbarColorScheme(.dark, for: .navigationBar) } else {
                    ScrollView { if items.isEmpty { EmptyFold(title: "An empty sheet", message: "Add something, or move things here from your library.").padding(.top, 60) } else { ItemGrid(items: items, selecting: selecting, selection: $selection) } }
                        .modifier(Selecting(items: items, more: AnyView(Group { CameraButton(album: id); AddMenu(album: id); menu(a, items) }), selecting: $selecting, selection: $selection, failure: $failure))
                }
            }.paperBackground().navigationTitle(a.name).navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $editing) { AlbumEditor(album: a) }.fullScreenCover(isPresented: $show) { SlideshowView(items: items) }
            .alert("Album PIN", isPresented: $pinning) { SecureField("6 to 12 digits", text: $pin).keyboardType(.numberPad); Button("Set") { let p = pin; pin = ""; guard (6...12).contains(p.count), p.allSatisfy(\.isNumber) else { failure = .init("Use 6 to 12 digits."); return }; Task { do { try await store.lockAlbum(id, pin: p); Haptic.crease() } catch { failure = .init(error) } } }; Button("Cancel", role: .cancel) { pin = "" } } message: { Text("Use 6 to 12 digits, different from your vault PIN. It keeps the album shut while your vault is open. If you forget it, only restoring a backup made before the PIN was set brings the album back.") }
            .confirmationDialog("Delete this album?", isPresented: $deleting, titleVisibility: .visible) { Button("Delete album", role: .destructive) { do { try store.deleteAlbum(id); dismiss() } catch { failure = .init(error) } } } message: { Text("What’s inside goes to the trash for 30 days.") }
        }
    }
    private func menu(_ a: Album, _ items: [VaultItem]) -> some View {
        Menu("Album options", systemImage: "ellipsis") {
            Button("Play slideshow", systemImage: "play.rectangle") { show = true }.disabled(!items.contains { $0.kind == .photo })
            Button("Edit album", systemImage: "pencil") { editing = true }
            if a.lock == nil { Button("Set a PIN", systemImage: "lock") { pinning = true } } else { Button("Close album", systemImage: "lock") { store.openedAlbums.remove(id) }; Button("Remove PIN", systemImage: "lock.open") { do { try store.unlockAlbum(id) } catch { failure = .init(error) } } }
            Button("Delete album", systemImage: "trash", role: .destructive) { deleting = true }
        }
    }
}

struct AlbumGate: View {
    @Environment(VaultStore.self) private var store
    let album: Album
    @State private var pin = ""
    @State private var busy = false
    @State private var wrong = false
    var body: some View {
        ZStack { Color.night.ignoresSafeArea(); VStack(spacing: 24) { AlbumPaper(tint: album.tint, size: 84, locked: true); Text(wrong ? "That PIN didn’t match." : "This album has its own PIN").font(.display(.title3)).foregroundStyle(.white); PINPad(pin: $pin, busy: busy) { go() } }.padding() }
    }
    private func go() {
        busy = true; let p = pin
        // The pause makes guessing by hand slow even though the vault is already open.
        Task { defer { busy = false; pin = "" }; do { try await store.openAlbum(album.id, pin: p); Haptic.unfold() } catch { wrong = true; Haptic.refuse(); try? await Task.sleep(for: .seconds(1.5)) } }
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
    private func save() { do { if let album { try store.editAlbum(album.id) { $0.name = name; $0.tint = tint; $0.coverID = cover } } else { try store.createAlbum(name.trimmingCharacters(in: .whitespaces), tint: tint) }; Haptic.crease(); dismiss() } catch { failure = .init(error) } }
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
                    ScrollView(.horizontal) { HStack { ForEach(g) { i in VStack { Thumb(item: i).frame(width: 110, height: 110).clipShape(.rect(cornerRadius: 10)); Text(i.id == best(g).id ? "Keep" : i.byteCount.formatted(.byteCount(style: .file))).font(.caption.weight(.medium)) } } } }
                    Button(String.inflect("Trash ^[\(g.count - 1) extra copy](inflect: true)")) { do { try store.moveToTrash(Set(g.map(\.id)).subtracting([best(g).id])); withAnimation { self.groups?.removeAll { $0 == g } }; Haptic.crease() } catch { failure = .init(error) } }.frame(minHeight: 44)
                } } } }.padding()
            } else { ProgressView().padding(80) }
        }.paperBackground().navigationTitle("Duplicates").task { groups = store.duplicates() }.failureAlert($failure)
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
        .task(id: query) { try? await Task.sleep(for: .milliseconds(180)); if !Task.isCancelled { results = store.search(query); let w = query.lowercased().split(separator: " "); records = w.isEmpty ? [] : store.index.records.filter { $0.archived != true && $0.matches(w) } } }
    }
}
