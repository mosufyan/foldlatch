import SwiftUI

/// The Library tab, laid out like Photos: the library itself, and Collections, side by side.
struct LibraryView: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.openTab) private var openTab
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
        let shown = store.visible.filter { i in switch filter { case "favorites": i.favorite; case "photos": i.kind == .photo; case "videos": i.kind == .video; case "documents": i.kind == .document; default: true } }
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
        .safeAreaInset(edge: .bottom) { if !store.visible.isEmpty || span == .collections { spans } }
        .navigationDestination(for: UUID.self) { AlbumView(id: $0) }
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
            Text(d.0).font(.display(.title2)).contentTransition(.numericText())
            Text(d.1).font(.subheadline).foregroundStyle(Color.inkSoft)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18).padding(.top, 4).padding(.bottom, 14)
        .background(LinearGradient(stops: [.init(color: Color.paper, location: 0), .init(color: Color.paper.opacity(0.85), location: 0.6), .init(color: Color.paper.opacity(0), location: 1)], startPoint: .top, endPoint: .bottom))
        .allowsHitTesting(false).accessibilityElement(children: .combine)
    }
    private var spans: some View {
        Picker("Period", selection: $span.animation(.snappy)) { ForEach(Span.allCases, id: \.self) { Text($0.rawValue) } }
            .pickerStyle(.segmented).frame(maxWidth: 360).padding(5).glassEffect(.regular, in: .capsule).padding(.bottom, 8)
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
                    let key = g.2.first { $0.favorite } ?? g.2.first { $0.kind == .photo } ?? g.2[0]
                    Button { open(g.2[0]) } label: {
                        Thumb(item: key).frame(height: span == .years ? 260 : 200).frame(maxWidth: .infinity).clipShape(.rect(cornerRadius: 22))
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
                }
            }.padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 70)
        }.defaultScrollAnchor(.bottom, for: .initialOffset).defaultScrollAnchor(.top, for: .alignment)
    }
}

/// Collections, as in Photos: pinned things, albums, media types and utilities, each one folding away.
private struct CollectionsPage: View {
    @Environment(VaultStore.self) private var store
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
                            LazyHStack(alignment: .top, spacing: 14) { ForEach(store.index.albums) { a in NavigationLink(value: a.id) { AlbumCard(album: a).frame(width: 150) }.buttonStyle(.plain) } }.padding(.horizontal, 18)
                        }
                    }
                }
                if has(.pets) { section("Pets") { ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 12) { tile(.pets) }.padding(.horizontal, 18) } } }
                let kinds = [Place.videos, .live, .screenshots, .panoramas, .animated, .documents].filter(has)
                if !kinds.isEmpty { section("Media Types") { list(kinds) } }
                section("Utilities") { list([Place.recent, .receipts, .handwriting].filter(has) + [.duplicates, .trash]) }
            }.padding(.top, 6).padding(.bottom, 110)
        }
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
        let inside = store.visible.filter(p.holds)
        return NavigationLink(value: p) {
            VStack(alignment: .leading, spacing: 6) {
                Group { if p == .map { MiniMap(places: inside.compactMap(\.place)) } else if let c = inside.first(where: { $0.kind == .photo }) ?? inside.first(where: { $0.kind != .document }) ?? inside.first { Thumb(item: c) } else { Color.ink.opacity(0.08).overlay { Image(systemName: p.icon).font(.title) } } }
                    .frame(width: 150, height: 150).clipShape(.rect(cornerRadius: 16))
                    .overlay(alignment: .bottomLeading) { Image(systemName: p.icon).font(.footnote.weight(.semibold)).foregroundStyle(.white).shadow(radius: 3).padding(10) }
                Text(p.title).font(.subheadline.weight(.semibold)); Text(inside.count.formatted()).font(.caption).foregroundStyle(Color.inkSoft)
            }
        }.buttonStyle(.plain).accessibilityIdentifier("pinned-\(p.title)")
    }
    private func list(_ places: [Place]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(places.enumerated()), id: \.offset) { n, p in
                if n > 0 { Divider().padding(.leading, 54) }
                NavigationLink(value: p) {
                    HStack(spacing: 14) {
                        Image(systemName: p.icon).font(.body.weight(.medium)).foregroundStyle(Color.coral).frame(width: 26)
                        Text(p.title); Spacer()
                        if p != .duplicates { Text((p == .trash ? store.trash.count : store.visible.filter(p.holds).count).formatted()).foregroundStyle(Color.inkSoft) }
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.inkSoft)
                    }.padding(.horizontal, 14).frame(minHeight: 50).contentShape(.rect)
                }.buttonStyle(.plain).accessibilityIdentifier("place-\(p.title)")
            }
        }.background(Color.sheet, in: .rect(cornerRadius: 16)).padding(.horizontal, 18)
    }
}
