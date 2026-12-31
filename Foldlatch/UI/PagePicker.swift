import ImageIO
import SwiftUI

/// Shows the photos and videos on a page as pictures, so people choose what they see, not file names.
/// Everything is fetched through the private browser's own connection into a protected folder, and
/// whatever isn't saved to the vault is deleted when this closes.
struct PagePicker: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let b: Browser
    let found: [Browser.Found]
    /// A few minutes of HD video. Checked before a download starts, so nothing larger is fetched.
    static let videoLimit = Browser.most
    static let photoLimit: Int64 = 40_000_000
    @State private var thumbs: [URL: CGImage] = [:]
    @State private var files: [URL: (URL, String)] = [:]
    @State private var gone: Set<URL> = []
    @State private var loaded: Set<URL> = []
    @State private var chosen: Set<URL> = []
    @State private var saving: (done: Int, of: Int)?
    @State private var note: String?
    @State private var job: Task<Void, Never>?
    @State private var album: UUID?
    @State private var naming = false
    @State private var newName = ""
    @State private var kind = Kind.all
    @State private var pixels: [URL: CGSize] = [:]
    enum Kind: Hashable { case all, photos, videos }
    /// Everything that can still be saved, videos first, since a page usually has only a few.
    private var all: [Browser.Found] { found.filter { !gone.contains($0.url) }.sorted { $0.video && !$1.video } }
    private var shown: [Browser.Found] { all.filter { kind == .all || $0.video == (kind == .videos) } }
    private var videos: Int { all.filter(\.video).count }
    private var everyShown: Bool { !shown.isEmpty && Set(shown.map(\.url)).isSubset(of: chosen) }
    private var title: String {
        let photos = all.count - videos
        if videos == 0 { return .inflect("^[\(photos) photo](inflect: true)") }
        if photos == 0 { return .inflect("^[\(videos) video](inflect: true)") }
        return .inflect("^[\(photos) photo](inflect: true), ^[\(videos) video](inflect: true)")
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                if videos > 0, videos < all.count {
                    Picker("Show", selection: $kind.animation(.snappy)) { Text("All").tag(Kind.all); Text("Photos (\(all.count - videos))").tag(Kind.photos); Text("Videos (\(videos))").tag(Kind.videos) }.pickerStyle(.segmented).padding(.horizontal).padding(.top, 6).accessibilityIdentifier("page-kind")
                }
                Text("Tap to choose. Only what you save is kept.").font(.subheadline).foregroundStyle(Color.inkSoft).frame(maxWidth: .infinity).padding(.top, 4)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 6)], spacing: 6) { ForEach(shown) { cell($0) } }.padding(.horizontal, 6).padding(.bottom, 16)
                if shown.isEmpty { EmptyFold(title: "Nothing here could be saved", message: "Some sites only stream their videos or protect their photos.").padding(.top, 40) }
            }.foregroundStyle(Color.ink).paperBackground().navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() }.disabled(saving != nil) }
                ToolbarItem(placement: .topBarTrailing) { Button(everyShown ? "Choose none" : "Choose all") { withAnimation(.snappy) { let v = Set(shown.map(\.url)); if everyShown { chosen.subtract(v) } else { chosen.formUnion(v) } }; Haptic.tap() }.disabled(shown.isEmpty || saving != nil) }
            }
            .safeAreaInset(edge: .bottom) { footer }
            .alert("Some weren’t saved", isPresented: .init(get: { note != nil }, set: { if !$0 { note = nil; dismiss() } })) { Button("OK") {} } message: { Text(note ?? "") }
            .alert("New album", isPresented: $naming) { TextField("Name", text: $newName); Button("Make") { let n = newName.trimmingCharacters(in: .whitespaces); if !n.isEmpty, let a = try? store.createAlbum(n) { album = a.id } }; Button("Cancel", role: .cancel) {} }
        }
        .interactiveDismissDisabled(saving != nil)
        .task { album = store.index.webAlbum.flatMap { store.album($0) != nil ? $0 : nil }; await load() }
        .onDisappear { job?.cancel(); for (u, _) in files.values { try? FileManager.default.removeItem(at: u.deletingLastPathComponent()) } }
    }
    private var footer: some View {
        VStack(spacing: 10) {
            Menu {
                Picker("Save to", selection: $album) {
                    Text("From the web").tag(UUID?.none)
                    ForEach(store.index.albums.filter { $0.id != store.index.webAlbum }) { a in Label(a.name, systemImage: a.lock != nil ? "lock.fill" : "rectangle.stack").tag(UUID?.some(a.id)) }
                }
                Button("New album…", systemImage: "plus") { newName = ""; naming = true }
            } label: {
                HStack(spacing: 6) { Image(systemName: "tray.and.arrow.down"); Text("Save to"); Text(album.flatMap { store.album($0)?.name } ?? "From the web").fontWeight(.semibold); Image(systemName: "chevron.up.chevron.down").font(.caption) }
                    .font(.subheadline).foregroundStyle(Color.ink).frame(minHeight: 32)
            }.disabled(saving != nil).accessibilityIdentifier("page-album")
            Button(saving.map { "Saving \($0.done + 1) of \($0.of)" } ?? (chosen.isEmpty ? "Choose photos or videos" : .inflect("Save ^[\(chosen.count) item](inflect: true)"))) { save() }
                .buttonStyle(PrimaryButton()).disabled(chosen.isEmpty || saving != nil).accessibilityIdentifier("page-save")
        }.padding(.horizontal).padding(.vertical, 10).background(.bar)
    }
    private func cell(_ f: Browser.Found) -> some View {
        let on = chosen.contains(f.url)
        return Button { withAnimation(.snappy(duration: 0.2)) { if on { chosen.remove(f.url) } else { chosen.insert(f.url) } }; Haptic.tap() } label: {
            Color.sheet.aspectRatio(1, contentMode: .fit)
                .overlay { if let t = thumbs[f.url] { Image(decorative: t, scale: 1).resizable().scaledToFill().transition(.opacity) } else if loaded.contains(f.url) { Image(systemName: "film").font(.largeTitle).foregroundStyle(Color.inkSoft) } else { ProgressView() } }
                .clipShape(.rect(cornerRadius: 12))
                .overlay { if f.video { Image(systemName: "play.fill").font(.title3).foregroundStyle(.white).frame(width: 40, height: 40).background(.black.opacity(0.5), in: .circle).overlay { Circle().strokeBorder(.white.opacity(0.8), lineWidth: 1.5) } } }
                .overlay(alignment: .bottom) {
                    if f.video {
                        HStack(spacing: 4) { Image(systemName: "video.fill"); Text(f.seconds > 0 ? Duration.seconds(f.seconds).formatted(.time(pattern: .minuteSecond)) : "Video"); Spacer(minLength: 0); if f.height >= 144 { Text("\(f.height)p").fontWeight(.bold) } }
                            .font(.caption2.weight(.semibold)).foregroundStyle(.white).padding(.horizontal, 8).padding(.vertical, 5).background(LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom))
                    } else if let p = pixels[f.url] {
                        Text("\(Int(p.width)) × \(Int(p.height))").font(.caption2.weight(.semibold)).monospacedDigit().foregroundStyle(.white).padding(.horizontal, 6).padding(.vertical, 3).background(.black.opacity(0.55), in: .capsule).frame(maxWidth: .infinity, alignment: .leading).padding(6)
                    }
                }.clipShape(.rect(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.coral, lineWidth: on ? 3 : 0) }
                .overlay(alignment: .topTrailing) { Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title2).symbolRenderingMode(.palette).foregroundStyle(.white, on ? Color.coral : .black.opacity(0.3)).shadow(radius: 2).padding(8) }
                .scaleEffect(on ? 0.93 : 1)
                .contentShape(.rect) // a tall picture is only cropped to look at: without this it also takes taps meant for the ones above and below
        }.buttonStyle(.plain).accessibilityLabel(f.video ? (f.seconds > 0 ? "Video, \(Duration.seconds(f.seconds).formatted(.time(pattern: .minuteSecond)))" : "Video") : pixels[f.url].map { "Photo, \(Int($0.width)) by \(Int($0.height))" } ?? "Photo").accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier("page-item")
    }
    /// Four at a time, so a page full of pictures doesn't flood the connection.
    private func load() async {
        var queue = found[...]
        await withTaskGroup(of: Void.self) { g in
            for _ in 0..<4 { if let f = queue.popFirst() { g.addTask { await fetch(f) } } }
            while await g.next() != nil { if !Task.isCancelled, let f = queue.popFirst() { g.addTask { await fetch(f) } } }
        }
    }
    private func fetch(_ f: Browser.Found) async {
        defer { loaded.insert(f.url) }
        guard !Task.isCancelled else { return }
        if f.video {
            guard let p = f.poster, let got = await b.grab(p, limit: 8_000_000) else { return }
            let u = got.0, t = await MediaTools.work { Self.thumb(u) }; try? FileManager.default.removeItem(at: u.deletingLastPathComponent()); if let t { withAnimation { thumbs[f.url] = t } }
        } else {
            // The largest copy first. A "full size" link can turn out to be a page about the photo, so the next copy is tried.
            for candidate in [f.url] + f.others {
                guard let got = await b.grab(candidate, limit: Self.photoLimit) else { continue }
                let u = got.0
                guard let t = await MediaTools.work({ Self.thumb(u) }) else { try? FileManager.default.removeItem(at: u.deletingLastPathComponent()); continue }
                let size = await MediaTools.work { Self.size(u) }
                // Closed meanwhile: nobody is left to delete this one later.
                if Task.isCancelled { try? FileManager.default.removeItem(at: u.deletingLastPathComponent()); return }
                files[f.url] = got; withAnimation { thumbs[f.url] = t; pixels[f.url] = size }; return
            }
            withAnimation { gone.insert(f.url); chosen.remove(f.url) }
        }
    }
    /// The photo's real size, turned the way it is shown.
    nonisolated private static func size(_ u: URL) -> CGSize? {
        guard let s = CGImageSourceCreateWithURL(u as CFURL, nil), let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any], let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (p[kCGImagePropertyOrientation] as? Int ?? 1) >= 5 ? CGSize(width: h, height: w) : CGSize(width: w, height: h)
    }
    nonisolated private static func thumb(_ u: URL) -> CGImage? {
        guard let s = CGImageSourceCreateWithURL(u as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 360, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary)
    }
    private func save() {
        let picks = shown.filter { chosen.contains($0.url) }; saving = (0, picks.count)
        job = Task {
            var kept = 0, large = 0, failed = 0
            let to: UUID? = { if let album { try? store.setWebAlbum(album); return album }; return try? store.webAlbum() }()
            for (n, f) in picks.enumerated() {
                if Task.isCancelled { break }
                saving = (n, picks.count)
                var got = files[f.url]; if got == nil, f.video { got = await b.grab(f.url, limit: Self.videoLimit); if got == nil { large += 1; continue } }
                guard let (u, name) = got else { failed += 1; continue }
                do { _ = try await store.add(.init(file: u, name: name), to: to); kept += 1 } catch { failed += 1 }
                try? FileManager.default.removeItem(at: u.deletingLastPathComponent()); files[f.url] = nil
            }
            saving = nil; if Task.isCancelled { return }; if kept > 0 { b.saved += kept; Haptic.crease() }
            var why: [String] = []
            if large > 0 { why.append(.inflect("^[\(large) video](inflect: true) couldn’t be saved. Videos over 300 MB aren’t downloaded, and some sites don’t allow downloads.")) }
            if failed > 0 { why.append(.inflect("^[\(failed) item](inflect: true) didn’t download. The site may have refused.")) }
            if why.isEmpty { dismiss() } else { note = why.joined(separator: " ") }
        }
    }
}
