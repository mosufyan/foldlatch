import AVKit
import SwiftUI

enum ChatSource: Identifiable {
    case vault(VaultItem), file(URL), voice(Data, Double, [UInt8])
    var id: UUID { switch self { case .vault(let i): i.id; case .file(let u): UUID(uuidString: u.deletingLastPathComponent().lastPathComponent) ?? Self.other; case .voice: Self.other } }
    private static let other = UUID()
}

/// Where the sender decides what the other person may do.
struct SendMedia: View {
    @Environment(ChatCenter.self) private var center
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let id: UUID, sources: [ChatSource]
    var sent: () -> Void = {}
    @State private var way = Way.once
    @State private var seconds = 5
    @State private var days = 1.0
    @State private var maySave = false
    @State private var caption = ""
    @State private var part: Double?
    @State private var asking: Ask?
    @State private var failure: Failure?
    @State private var shown: CGImage?
    @State private var film: Film?
    @State private var cut = VideoWork.Change()
    enum Way: String, CaseIterable, Identifiable { case once, brief, until, keep; var id: Self { self }
        var title: String { switch self { case .once: "Once"; case .brief: "Seconds"; case .until: "Until"; case .keep: "Keep" } }
        var icon: String { switch self { case .once: "1.circle"; case .brief: "timer"; case .until: "calendar"; case .keep: "infinity" } } }
    enum Ask: Identifiable { case camera, recording; var id: Self { self } }
    struct Film { let url: URL, length: Double, strip: [CGImage], player: AVPlayer }
    private var isVoice: Bool { if case .voice? = sources.first { true } else { false } }
    /// What is being sent, for a warning that fits it.
    enum Kind: String { case photo, video, voice, mixed }
    private var kind: Kind {
        if isVoice { return .voice }
        let videos = sources.filter { switch $0 { case .vault(let i): i.kind == .video; case .file(let u): MediaTools.kind(of: .init(filenameExtension: u.pathExtension) ?? .data) == .video; case .voice: false } }.count
        return videos == 0 ? .photo : videos == sources.count ? .video : .mixed
    }
    private var warning: (title: String, words: String, line: String) {
        switch kind {
        case .photo: ("Before you send a photo", "Foldlatch blocks screenshots and screen recordings of it, and tells you if \(name) tries. But nobody can stop another phone or camera from photographing the screen. Send photos only to someone you trust.", "Another phone can still photograph \(name)’s screen.")
        case .video: ("Before you send a video", "Foldlatch blocks screenshots and screen recordings of it, and tells you if \(name) tries. But another phone or camera can still film the screen while it plays, sound included. Send videos only to someone you trust.", "Another phone can still film \(name)’s screen while it plays, sound included.")
        case .voice: ("Before you send a voice message", "Screen recordings don’t capture it, and you’re told if \(name) tries. But another phone or recorder nearby can still record the sound while it plays. Send voice messages only to someone you trust.", "Another phone nearby can still record the sound while it plays.")
        case .mixed: ("Before you send these", "Foldlatch blocks screenshots and screen recordings, and tells you if \(name) tries. But another phone or camera can still photograph or film the screen, sound included. Send private things only to someone you trust.", "Another phone can still photograph or film \(name)’s screen.")
        }
    }
    private var name: String { center.talk(id)?.name ?? "them" }
    private var rule: ViewRule { switch way { case .once: .once; case .brief: .brief(seconds); case .until: .init(until: .now.addingTimeInterval(days * 86_400)); case .keep: .init(save: maySave && !isVoice) } }
    var body: some View {
        NavigationStack {
            ScrollView { VStack(spacing: 22) { look; ways; detail; if !isVoice { TextField("Add a line", text: $caption, axis: .vertical).lineLimit(1...4).padding(14).background(Color.sheet, in: .rect(cornerRadius: 16)).accessibilityIdentifier("caption") } }.padding(20).frame(maxWidth: 560).frame(maxWidth: .infinity) }
                .safeAreaInset(edge: .bottom) { Button(part.map { "Sealing and sending, \(Int($0 * 100))%" } ?? "Send to \(name)") { check() }.buttonStyle(PrimaryButton()).disabled(part != nil || (needsFilm && film == nil)).padding(.horizontal, 20).padding(.vertical, 10).frame(maxWidth: 560).background(Color.paper) }
                .foregroundStyle(Color.ink).paperBackground().navigationTitle(sources.count > 1 ? "Send \(sources.count) items" : "Send").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() }.disabled(part != nil) } }
        }.interactiveDismissDisabled(part != nil).failureAlert($failure).task { await prepare() }.onDisappear { film?.player.pause(); clean() }
        .sheet(isPresented: .init(get: { asking == .recording }, set: { if !$0, asking == .recording { asking = nil } })) { RecordingWarning(name: name, words: "It stays covered on their screen while they record, and isn’t used up. Wait until it stops, or send this one anyway.") { go() } }
        .alert(warning.title, isPresented: .init(get: { asking == .camera }, set: { if !$0, asking == .camera { asking = nil } })) {
            Button("Cancel", role: .cancel) {}; Button("I understand") { let k = kind.rawValue; try? center.changeMe { $0.warned = true; $0.warnedKinds = Array(Set(($0.warnedKinds ?? []) + [k])) }; check() }
        } message: { Text(warning.words) }
    }
    private var needsFilm: Bool { switch sources.first { case .vault(let i)?: sources.count == 1 && i.kind == .video; case .file(let u)?: MediaTools.kind(of: .init(filenameExtension: u.pathExtension) ?? .data) == .video; default: false } }
    @ViewBuilder private var look: some View {
        if case .voice(_, let s, let w)? = sources.first { HStack(spacing: 16) { Image(systemName: "waveform").font(.title).foregroundStyle(Color.coral); WaveLine(wave: w, part: 1).frame(height: 44).foregroundStyle(Color.coral); Text("\(Int(s.rounded())) s").monospacedDigit() }.padding(20).background(Color.sheet, in: .rect(cornerRadius: 18)) }
        else if let film { VStack(spacing: 10) { VideoPlayer(player: film.player).aspectRatio(1, contentMode: .fit).clipShape(.rect(cornerRadius: 16)); TrimBar(strip: film.strip, length: film.length, start: $cut.start, end: $cut.end) { t in film.player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) }.frame(height: 52)
            Text(film.length > ChatMedia.limit ? "Videos can be up to a minute. Choose which part to send, now \(Int((cut.end - cut.start).rounded())) seconds." : "\(Int((cut.end - cut.start).rounded())) seconds").font(.footnote).foregroundStyle(Color.inkSoft).multilineTextAlignment(.center) }
            .onChange(of: cut) { old, new in if new.end - new.start > ChatMedia.limit { if new.start != old.start { cut.end = new.start + ChatMedia.limit } else { cut.start = new.end - ChatMedia.limit } } } }
        else if let shown { Image(decorative: shown, scale: 1).resizable().scaledToFit().frame(maxHeight: 280).clipShape(FoldedSheet(fold: 30, radius: 18)).overlay(alignment: .bottomTrailing) { if sources.count > 1 { Text("and \(sources.count - 1) more").font(.subheadline.bold()).padding(.horizontal, 12).padding(.vertical, 6).glassEffect().padding(10) } } } else { ProgressView().frame(height: 220) }
    }
    private var ways: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("How long may \(name) have it?").font(.display(.title3))
            HStack(spacing: 10) { ForEach(Way.allCases) { w in
                Button { withAnimation(.snappy) { way = w }; Haptic.select() } label: { VStack(spacing: 8) { Image(systemName: w.icon).font(.title2); Text(w.title).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7) }.frame(maxWidth: .infinity, minHeight: 78).foregroundStyle(way == w ? .white : Color.ink).background { FoldedSheet(fold: way == w ? 20 : 0, radius: 16).fill(way == w ? Color.coralFill : Color.sheet) }.overlay { if way == w { FoldFlap(fold: 20).fill(.black.opacity(0.3)) } } }.buttonStyle(.plain).accessibilityAddTraits(way == w ? .isSelected : []).accessibilityIdentifier("way-\(w.rawValue)")
            } }
        }
    }
    @ViewBuilder private var detail: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch way {
            case .once: Text("It opens one time and is then gone. Their phone never stores it.").foregroundStyle(Color.inkSoft)
            case .brief: Picker("Seconds", selection: $seconds) { ForEach([3, 5, 10, 30, 60], id: \.self) { Text("\($0)").tag($0) } }.pickerStyle(.segmented); Text("It closes by itself after \(seconds) seconds, and opens only once.").foregroundStyle(Color.inkSoft)
            case .until: Picker("Until", selection: $days) { Text("1 hour").tag(1.0 / 24); Text("1 day").tag(1.0); Text("7 days").tag(7.0); Text("30 days").tag(30.0) }.pickerStyle(.segmented); Text("They can open it as often as they like until then, while connected. Their phone never stores it.").foregroundStyle(Color.inkSoft)
            case .keep: Text("They have 30 days to open it. Then it stays in the chat until you take it back.").foregroundStyle(Color.inkSoft); if !isVoice { Toggle("\(name) may save a copy", isOn: $maySave); if maySave { Text("A copy they saved can’t be taken back.").font(.footnote).foregroundStyle(Color.coral) } }
            }
            Label(warning.line, systemImage: "camera.metering.unknown").font(.footnote).foregroundStyle(Color.inkSoft).accessibilityIdentifier("send-reminder")
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func prepare() async {
        do {
            switch sources.first {
            case .vault(let i)?: if needsFilm { let dir = try folder(), u = dir.appending(path: "in.\(i.utType.preferredFilenameExtension ?? "mov")"); try await store.open(i, into: u); try await roll(u) } else { let d = try await picture(i); shown = await MediaTools.work { MediaTools.downsample(d, max: 900) } }
            case .file(let u)?: if needsFilm { try await roll(u) } else { shown = await MediaTools.work { (try? Data(contentsOf: u)).flatMap { MediaTools.downsample($0, max: 900) } } }
            default: break
            }
        } catch { failure = .init(error) }
    }
    private func picture(_ i: VaultItem) async throws -> Data { if i.kind == .video, let t = i.thumbID { let f = store.files; return try await MediaTools.work { try f.reader(t).readAll() } }; return try await store.data(i) }
    private func roll(_ u: URL) async throws {
        let a = AVURLAsset(url: u), l = try await a.load(.duration).seconds; guard l.isFinite, l > 0 else { throw VaultError.unsupported }; let g = AVAssetImageGenerator(asset: a); g.appliesPreferredTrackTransform = true; g.maximumSize = .init(width: 120, height: 120); var s: [CGImage] = []
        for k in 0..<8 { if let i = try? await g.image(at: CMTime(seconds: l * (Double(k) + 0.5) / 8, preferredTimescale: 600)).image { s.append(i) } }; cut.end = min(l, ChatMedia.limit); film = .init(url: u, length: l, strip: s, player: AVPlayer(url: u))
    }
    @State private var dirs: [URL] = []
    private func folder() throws -> URL { let d = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString); try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete]); dirs.append(d); return d }
    private func clean() { for d in dirs { try? FileManager.default.removeItem(at: d) }; for case .file(let u) in sources { try? FileManager.default.removeItem(at: u) } }

    private func check() { asking = nil; if !(center.me.warnedKinds ?? []).contains(kind.rawValue) { asking = .camera } else if center.talk(id)?.recording == true { asking = .recording } else { go() } }
    /// How many of them have gone. After a dropped connection the rest are sent, never the same ones twice.
    @State private var done = 0
    private func go() {
        part = 0; film?.player.pause(); let r = rule, n = Double(sources.count), line = caption
        Task {
            defer { part = nil }
            do {
                for (k, s) in sources.enumerated().dropFirst(done) {
                    let step: @MainActor (Double) -> Void = { part = (Double(k) + $0) / n }, words = k == 0 ? line : ""
                    if case .voice(let d, let t, let w) = s { try await center.media(d, .voice, rule: r, duration: t, wave: w, in: id, step: step); done = k + 1; continue }
                    let x = try await ready(s); try await center.media(x.data, x.kind, rule: r, caption: words, size: (x.width, x.height), duration: x.duration, preview: x.preview, in: id, step: step); done = k + 1
                }
                Haptic.unfold(); dismiss(); sent()
            } catch { failure = .init(error); Haptic.refuse() }
        }
    }
    private func ready(_ s: ChatSource) async throws -> ChatWork.Ready {
        if let film { return try await ChatWork.film(film.url, cut, in: folder()) }
        switch s {
        case .vault(let i): if i.kind == .photo { return try await ChatWork.photo(store.data(i)) }; let d = try folder(), u = d.appending(path: "in.\(i.utType.preferredFilenameExtension ?? "mov")"); try await store.open(i, into: u); defer { try? FileManager.default.removeItem(at: u) }; return try await ChatWork.film(u, .init(), in: d)
        case .file(let u): return try await ChatWork.photo(Data(contentsOf: u))
        case .voice: throw VaultError.unsupported
        }
    }
}

/// Not sending is the main choice. A system alert draws both choices alike.
struct RecordingWarning: View {
    let name: String, words: String, send: () -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        // It scrolls, and the keyboard behind can’t push the heading out of sight.
        ScrollView { VStack(spacing: 16) {
            Image(systemName: "record.circle").font(.system(size: 44)).foregroundStyle(Color.coralFill).accessibilityHidden(true)
            Text("\(name)’s screen is being recorded").font(.system(.title2, design: .serif, weight: .semibold)).multilineTextAlignment(.center).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
            Text(words).multilineTextAlignment(.center).foregroundStyle(Color.inkSoft).fixedSize(horizontal: false, vertical: true)
            Button("Don’t send") { dismiss() }.buttonStyle(PrimaryButton()).padding(.top, 8)
            Button("Send anyway") { dismiss(); send() }.foregroundStyle(Color.inkSoft).frame(minHeight: 44)
        }.padding(28).padding(.top, 8).frame(maxWidth: .infinity) }.scrollBounceBehavior(.basedOnSize).ignoresSafeArea(.keyboard).background(Color.paper.ignoresSafeArea()).presentationDetents([.height(400), .large]).presentationDragIndicator(.visible)
    }
}
