import SwiftUI

/// The Library tab, laid out like Photos: the library itself, and Collections, side by side.
struct LibraryView: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.openTab) private var openTab
    @Environment(Importer.self) private var importer
    enum Mode: String, CaseIterable { case library = "Library", collections = "Collections" }
    enum Span: String, CaseIterable { case years = "Years", months = "Months", all = "All", collections = "Collections" }
    @State private var span = Span.all
    private var mode: Mode { span == .collections ? .collections : .library }
    @AppStorage("library.sort") private var byAdded = false
    @AppStorage("library.filter") private var filter = "all"
    @State private var naming = false
    @State private var position = ScrollPosition(idType: UUID.self)
    @State private var landed = false
    @State private var showing: [UUID] = []
    @State private var failure: Failure?

    /// Oldest first, so the newest is at the bottom, under your thumb.
    private var photos: [VaultItem] {
        let shown = store.visible.filter { i in switch filter { case "favorites": i.favorite; case "photos": i.kind == .photo; case "videos": i.kind == .video; case "voice": i.isVoice; case "documents": i.kind == .document && !i.isVoice; default: true } }
        return byAdded ? shown.sorted { $0.addedAt < $1.addedAt } : shown.reversed()
    }
    private var date: (String, String)? {
        let all = photos; guard !all.isEmpty else { return nil }
        let on = Set(showing), seen = all.filter { on.contains($0.id) }.map { byAdded ? $0.addedAt : $0.createdAt }
        let a = seen.min() ?? (byAdded ? all.last!.addedAt : all.last!.createdAt), b = seen.max() ?? a
        let span = Calendar.current.isDate(a, inSameDayAs: b) ? a.formatted(.dateTime.month(.abbreviated).day().year()) : (a..<b).formatted(.interval.month(.abbreviated).day().year())
        return (span, String.inflect("^[\(all.count) item](inflect: true)"))
    }

    var body: some View {
        Group {
            switch span {
            case .collections: CollectionsPage(naming: $naming)
            case .all: grid
            case .years, .months: PeriodsView(span: span, items: photos) { open($0) }
            }
        }
        .foregroundStyle(Color.ink).paperBackground()
        .navigationTitle(mode.rawValue).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { Button("Lock", systemImage: "lock") { AppModel.shared.lock() } }
            ToolbarItem(placement: .topBarLeading) { Button("Settings", systemImage: "gearshape") { openTab("settings") } }
            BarItems {
                if mode == .library && !store.visible.isEmpty { NavigationLink("Select", value: Place.all); sortMenu }
                CameraButton(); AddMenu()
            }
        }
        .safeAreaInset(edge: .bottom) { if !store.visible.isEmpty || span == .collections { VStack(spacing: 8) { if BackupReminder.due(store.index) { BackupReminder(failure: $failure) }; spans } } }
        .navigationDestination(for: UUID.self) { AlbumView(id: $0) }
        .onChange(of: importer.show, initial: true) { _, s in if s == "collections" { span = .collections; importer.show = nil } }
        .navigationDestination(for: Place.self) { p in switch p { case .duplicates: DuplicatesView(); case .map: PhotoMapView(); default: CollectionView(place: p) } }
        .sheet(isPresented: $naming) { AlbumEditor(album: nil) }.failureAlert($failure)
    }

    private var grid: some View {
        ScrollView {
            if store.visible.isEmpty { EmptyFold(title: "Nothing folded away yet", message: "Tap + to bring in photos, videos or papers. They’re encrypted as they arrive.").padding(.top, 60) }
            else if photos.isEmpty { ContentUnavailableView("Nothing matches", systemImage: "line.3.horizontal.decrease.circle", description: Text("Change the filter to see more.")).padding(.top, 60) }
            else { ItemGrid(items: photos, selecting: false, selection: .constant([])).padding(.top, 54).padding(.bottom, 60) }
        }
        .scrollPosition($position, anchor: .bottom)
        .defaultScrollAnchor(.bottom, for: .initialOffset).defaultScrollAnchor(.top, for: .alignment)
        .onScrollTargetVisibilityChange(idType: UUID.self, threshold: 0.6) { ids in showing = ids }
        .overlay(alignment: .top) { if let date { header(date) } }
        .onAppear { if !landed, let last = photos.last { landed = true; position.scrollTo(id: last.id, anchor: .bottom) } }
    }
    /// The date of what's on screen, over a soft shade, as in Photos.
    private func header(_ d: (String, String)) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(d.0).font(.display(.title2)).lineLimit(1).minimumScaleFactor(0.6).contentTransition(.numericText())
            Text(d.1).font(.subheadline).lineLimit(1).foregroundStyle(Color.inkSoft)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18).padding(.top, 4).padding(.bottom, 14)
        .background(LinearGradient(stops: [.init(color: Color.paper, location: 0), .init(color: Color.paper.opacity(0.85), location: 0.6), .init(color: Color.paper.opacity(0), location: 1)], startPoint: .top, endPoint: .bottom))
        .dynamicTypeSize(...DynamicTypeSize.accessibility2).allowsHitTesting(false).accessibilityElement(children: .combine)
    }
    private var spans: some View {
        Picker("Period", selection: $span.animation(.snappy)) { ForEach(Span.allCases, id: \.self) { Text($0.rawValue) } }
            .pickerStyle(.segmented).frame(maxWidth: 360).padding(5).glassEffect(.regular.tint(Color.paper.opacity(0.55)), in: .capsule).shadow(color: .black.opacity(0.12), radius: 10, y: 3).padding(.bottom, 8)
            .accessibilityIdentifier("library-span")
    }
    private var sortMenu: some View {
        Menu("Sort and filter", systemImage: filter == "all" ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill") {
            Picker("Sort", selection: $byAdded) { Label("Date taken", systemImage: "calendar").tag(false); Label("Recently added", systemImage: "square.and.arrow.down").tag(true) }
            Picker("Show", selection: $filter) {
                Label("All items", systemImage: "photo.on.rectangle").tag("all")
                Label("Favourites", systemImage: "heart").tag("favorites")
                Label("Photos", systemImage: "photo").tag("photos")
                Label("Videos", systemImage: "video").tag("videos")
                Label("Voice notes", systemImage: "waveform").tag("voice")
                Label("Documents", systemImage: "doc.text").tag("documents")
            }
            Section { Toggle("Show whole pictures", systemImage: "aspectratio", isOn: .init(get: { UserDefaults.standard.bool(forKey: "grid.fit") }, set: { UserDefaults.standard.set($0, forKey: "grid.fit") })) }
        }
    }
    /// From Years or Months, back to everything, at the first thing from then.
    private func open(_ i: VaultItem) { withAnimation(.snappy) { span = .all }; Task { @MainActor in try? await Task.sleep(for: .milliseconds(80)); position.scrollTo(id: i.id, anchor: .top) } }
}

/// Years and Months: one picture for each, the newest last, as in Photos.
private struct PeriodsView: View {
    @Environment(VaultStore.self) private var store
    @State private var choosing: CoverChoice?
    let span: LibraryView.Span
    let items: [VaultItem]
    let open: (VaultItem) -> Void
    private var groups: [(String, String, [VaultItem])] {
        var out: [(String, String, [VaultItem])] = []
        for i in items {
            let key = span == .years ? i.createdAt.formatted(.dateTime.year()) : i.createdAt.formatted(.dateTime.month(.wide).year())
            if let n = out.firstIndex(where: { $0.0 == key }) { out[n].2.append(i) } else { out.append((key, span == .years ? key : i.createdAt.formatted(.dateTime.month(.wide)), [i])) }
        }
        return out
    }
    var body: some View {
        ScrollView {
            LazyVStack(spacing: 14) {
                ForEach(groups, id: \.0) { g in
                    let id = coverKey(g.2[0]), shown = store.coverPhotos(id, in: g.2)
                    Button { open(g.2[0]) } label: {
                        CoverArt(photos: shown, seed: seed(g.2[0])).frame(height: span == .years ? 260 : 200).frame(maxWidth: .infinity).clipShape(.rect(cornerRadius: 22))
                            .overlay { LinearGradient(stops: [.init(color: .black.opacity(0.55), location: 0), .init(color: .black.opacity(0.2), location: 0.45), .init(color: .clear, location: 0.7)], startPoint: .top, endPoint: .bottom).clipShape(.rect(cornerRadius: 22)).allowsHitTesting(false) }
                            .overlay(alignment: .topLeading) {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                                        Text(g.1).font(.system(size: span == .years ? 38 : 28, weight: .bold, design: .rounded))
                                        if span == .months { Text(g.0.replacingOccurrences(of: g.1, with: "").trimmingCharacters(in: .whitespaces)).font(.system(size: 20, weight: .semibold, design: .rounded)).opacity(0.9) }
                                    }
                                    Text(String.inflect("^[\(g.2.count) item](inflect: true)")).font(.subheadline.weight(.semibold)).opacity(0.9)
                                }.foregroundStyle(.white).shadow(color: .black.opacity(0.3), radius: 3, y: 1).padding(20)
                            }
                    }.buttonStyle(.plain).accessibilityLabel("\(g.0), \(g.2.count) items").accessibilityIdentifier("period-\(g.0)")
                    .contextMenu { CoverMenu(key: id) { choosing = .init(key: id, title: g.0, items: g.2, many: $0) } }
                }
            }.padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 70)
        }.defaultScrollAnchor(.bottom, for: .initialOffset).defaultScrollAnchor(.top, for: .alignment)
        .sheet(item: $choosing) { CoverPicker(choice: $0) }
    }
    /// The same year or month whatever language the phone is in.
    private func seed(_ i: VaultItem) -> Int { let c = Calendar.current.dateComponents([.year, .month], from: i.createdAt); return span == .years ? (c.year ?? 0) : (c.year ?? 0) * 12 + (c.month ?? 0) }
    private func coverKey(_ i: VaultItem) -> String { let c = Calendar.current.dateComponents([.year, .month], from: i.createdAt); return span == .years ? "year:\(c.year ?? 0)" : "month:\(c.year ?? 0)-\(c.month ?? 0)" }
}

/// What a cover is being chosen for, and whether one photo or a few.
struct CoverChoice: Identifiable { let key: String, title: String, items: [VaultItem]; var many = false; var id: String { key + "\(many)" } }

/// Touch and hold a year, month or collection: colour, an automatic photo, or photos you choose.
struct CoverMenu: View {
    @Environment(VaultStore.self) private var store
    let key: String, choose: (Bool) -> Void
    var body: some View {
        let style = store.coverStyle(key)
        Section("Cover") {
            Button { try? store.setCover(key, .colour) } label: { Label("Colour", systemImage: style == .colour ? "checkmark" : "paintpalette") }
            Button { try? store.setCover(key, .automatic) } label: { Label("Automatic photo", systemImage: style == .automatic ? "checkmark" : "wand.and.stars") }
            Button { choose(false) } label: { Label("Choose a photo…", systemImage: { if case .photos(let p) = style, p.count == 1 { return "checkmark" }; return "photo" }()) }
            Button { choose(true) } label: { Label("Choose a few photos…", systemImage: { if case .photos(let p) = style, p.count > 1 { return "checkmark" }; return "square.grid.2x2" }()) }
        }
    }
}

/// A card's front. Colour is painted here, from the app's own palette, so no photo shows until you choose one.
struct CoverArt: View {
    let photos: [VaultItem], seed: Int
    var body: some View {
        switch photos.count {
        case 0: Painted(seed: seed)
        case 1: Thumb(item: photos[0])
        default:
            GeometryReader { g in
                let big = photos.count == 3
                HStack(spacing: 2) {
                    Thumb(item: photos[0]).frame(width: big ? g.size.width * 0.6 : (g.size.width - 2) / 2).clipped()
                    VStack(spacing: 2) { ForEach(photos.dropFirst().prefix(3)) { Thumb(item: $0).frame(maxWidth: .infinity, maxHeight: .infinity).clipped() } }
                }
            }
        }
    }
}

/// Soft painted hills under a sun, in one of the app's paper colours.
struct Painted: View {
    let seed: Int
    var body: some View {
        let t = Color.tint(seed), u = Color.tint(seed + 3)
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack {
                LinearGradient(colors: [t.front.opacity(0.55), t.front], startPoint: .top, endPoint: .bottom)
                Circle().fill(.white.opacity(0.85)).frame(width: h * 0.24).position(x: w * (seed % 2 == 0 ? 0.82 : 0.7), y: h * 0.32) // right of the words
                Ellipse().fill(u.back.opacity(0.55)).frame(width: w * 1.3, height: h * 0.62).position(x: w * (seed % 2 == 0 ? 0.3 : 0.7), y: h * 0.92)
                Ellipse().fill(t.back).frame(width: w * 1.5, height: h * 0.5).position(x: w * (seed % 2 == 0 ? 0.75 : 0.25), y: h * 1.02)
            }
        }.accessibilityHidden(true)
    }
}

/// Pick the photo, or up to four, for a card's front.
struct CoverPicker: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let choice: CoverChoice
    @State private var picked: [UUID] = []
    @State private var failure: Failure?
    private var photos: [VaultItem] { choice.items.filter { $0.kind != .document && !$0.isRestricted } }
    var body: some View {
        NavigationStack {
            ScrollView {
                Text(choice.many ? "Choose up to four photos for the front of \(choice.title)." : "Tap the photo you’d like on the front of \(choice.title).").font(.subheadline).foregroundStyle(Color.inkSoft).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18).padding(.vertical, 12)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 2)], spacing: 2) {
                    ForEach(photos) { i in
                        let n = picked.firstIndex(of: i.id)
                        Button { tap(i.id) } label: {
                            Thumb(item: i).aspectRatio(1, contentMode: .fill).clipped().contentShape(.rect).overlay(alignment: .bottomTrailing) {
                                if let n { Text(choice.many ? "\(n + 1)" : "").font(.caption.weight(.bold)).foregroundStyle(.white).frame(width: 26, height: 26).background(Color.coralFill, in: .circle).overlay { if !choice.many { Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(.white) } }.overlay { Circle().strokeBorder(.white, lineWidth: 2) }.padding(6) }
                            }
                        }.buttonStyle(.plain).accessibilityLabel("Photo from \(i.createdAt.formatted(date: .abbreviated, time: .omitted))").accessibilityAddTraits(n != nil ? .isSelected : []).accessibilityIdentifier("cover-choice")
                    }
                }
            }
            .foregroundStyle(Color.ink).paperBackground().navigationTitle(choice.many ? "Cover photos" : "Cover photo").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
                if choice.many { ToolbarItem(placement: .confirmationAction) { Button("Use \(picked.count)") { save(picked) }.disabled(picked.count < 2) } }
            }
            .onAppear { if case .photos(let p) = store.coverStyle(choice.key) { picked = Array(p.filter { id in photos.contains { $0.id == id } }.prefix(choice.many ? 4 : 1)) } }
            .failureAlert($failure)
        }
    }
    private func tap(_ id: UUID) {
        Haptic.select()
        if !choice.many { save([id]); return }
        if let n = picked.firstIndex(of: id) { picked.remove(at: n) } else if picked.count < 4 { picked.append(id) }
    }
    private func save(_ ids: [UUID]) { do { try store.setCover(choice.key, .photos(ids)); dismiss() } catch { failure = .init(error) } }
}

/// Collections, as in Photos: pinned things, albums, media types and utilities, each one folding away.
private struct CollectionsPage: View {
    @Environment(VaultStore.self) private var store
    @State private var choosing: CoverChoice?
    @Binding var naming: Bool
    @AppStorage("collections.folded") private var foldedRaw = ""
    private var folded: Set<String> { Set(foldedRaw.split(separator: ",").map(String.init)) }
    private func toggle(_ s: String) { var f = folded; if f.remove(s) == nil { f.insert(s) }; foldedRaw = f.sorted().joined(separator: ",") }

    var body: some View {
        let has = { (p: Place) in store.visible.contains(where: p.holds) }
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                let pinned = [Place.favorites, .map, .recent, .videos, .screenshots].filter(has)
                if !pinned.isEmpty {
                    section("Pinned") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 12) { ForEach(pinned, id: \.self) { tile($0) } }.padding(.horizontal, 18)
                        }
                    }
                }
                section("Albums", action: AnyView(Button("New album", systemImage: "plus") { naming = true }.labelStyle(.iconOnly).font(.title3).frame(minWidth: 44, minHeight: 44))) {
                    if store.index.albums.isEmpty {
                        Button { naming = true } label: { SheetCard { HStack(spacing: 16) { AlbumPaper(tint: 1); VStack(alignment: .leading, spacing: 3) { Text("Make your first album").font(.headline); Text("Give it a cover, and lock it if you like.").font(.subheadline).foregroundStyle(Color.inkSoft) }; Spacer() } } }.buttonStyle(.plain).padding(.horizontal, 18)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(alignment: .top, spacing: 14) { ForEach(store.index.albums) { a in albumLink(a) } }.padding(.horizontal, 18)
                        }
                    }
                }
                if has(.pets) { section("Pets") { ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 12) { tile(.pets) }.padding(.horizontal, 18) } } }
                let kinds = [Place.videos, .live, .screenshots, .panoramas, .animated, .voice, .documents].filter(has)
                if !kinds.isEmpty { section("Media Types") { list(kinds) } }
                section("Utilities") { list([Place.recent, .receipts, .handwriting].filter(has) + [.duplicates, .trash]) }
            }.padding(.top, 6).padding(.bottom, 110)
        }.sheet(item: $choosing) { CoverPicker(choice: $0) }
    }
    /// An album's card. Touch and hold chooses its cover, unless it is locked shut.
    @ViewBuilder private func albumLink(_ a: Album) -> some View {
        let key = VaultStore.coverKey(a), link = NavigationLink(value: a.id) { AlbumCard(album: a).frame(width: 150) }.buttonStyle(.plain).accessibilityIdentifier("album-\(a.name)")
        if a.lock == nil || store.openedAlbums.contains(a.id) { link.contextMenu { CoverMenu(key: key) { choosing = .init(key: key, title: a.name, items: store.items(in: a.id), many: $0) } } } else { link }
    }
    private func section(_ title: String, action: AnyView? = nil, @ViewBuilder content: () -> some View) -> some View {
        let open = !folded.contains(title)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button { withAnimation(.snappy) { toggle(title) } } label: {
                    HStack(spacing: 6) { Text(title).font(.display(.title3)); Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(Color.coral).rotationEffect(.degrees(open ? 90 : 0)) }.contentShape(.rect)
                }.buttonStyle(.plain).accessibilityAddTraits(.isHeader).accessibilityValue(open ? "Shown" : "Folded away")
                Spacer(); if open, let action { action }
            }.padding(.horizontal, 18).frame(minHeight: 44)
            if open { content().transition(.opacity) }
        }.padding(.top, 10)
    }
    /// A pinned collection: its newest picture, and its name under it.
    private func tile(_ p: Place) -> some View {
        let inside = store.visible.filter(p.holds), key = "place:\(p)", shown = store.coverPhotos(key, in: inside)
        return NavigationLink(value: p) {
            VStack(alignment: .leading, spacing: 6) {
                Group { if p == .map { MiniMap(places: inside.compactMap(\.place)) } else { CoverArt(photos: shown, seed: p.title.unicodeScalars.reduce(0) { $0 + Int($1.value) }) } }
                    .frame(width: 150, height: 150).clipShape(.rect(cornerRadius: 16))
                    .overlay(alignment: .bottomLeading) { Image(systemName: p.icon).font(.footnote.weight(.semibold)).foregroundStyle(.white).shadow(radius: 3).padding(10) }
                Text(p.title).font(.subheadline.weight(.semibold)).lineLimit(2).minimumScaleFactor(0.8).frame(width: 150, alignment: .leading); Text(inside.count.formatted()).font(.caption).foregroundStyle(Color.inkSoft)
            }
        }.buttonStyle(.plain).accessibilityIdentifier("pinned-\(p.title)")
        .contextMenu { if p != .map { CoverMenu(key: key) { choosing = .init(key: key, title: p.title, items: inside, many: $0) } } }
    }
    private func list(_ places: [Place]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(places.enumerated()), id: \.offset) { n, p in
                if n > 0 { Divider().padding(.leading, 54) }
                NavigationLink(value: p) {
                    HStack(spacing: 14) {
                        Image(systemName: p.icon).font(.body.weight(.medium)).foregroundStyle(Color.coral).frame(minWidth: 26)
                        Text(p.title); Spacer()
                        if p != .duplicates { Text((p == .trash ? store.trash.count : store.visible.filter(p.holds).count).formatted()).foregroundStyle(Color.inkSoft) }
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.inkSoft)
                    }.padding(.horizontal, 14).frame(minHeight: 50).contentShape(.rect)
                }.buttonStyle(.plain).accessibilityIdentifier("place-\(p.title)")
            }
        }.background(Color.sheet, in: .rect(cornerRadius: 16)).padding(.horizontal, 18)
    }
}
