import AVKit
import SwiftUI
import UniformTypeIdentifiers

/// The working table for one clip: posters, opened videos, an added sound. Everything readable sits in one protected folder that goes when this does.
@MainActor @Observable final class ClipDesk {
    let items: [VaultItem]
    private(set) var pieces: [Clip.Piece] = []
    private(set) var posters: [Int: CGImage] = [:] { didSet { fresh += 1 } }
    /// Goes up whenever a poster changes, so the preview is drawn again after a trim.
    private(set) var fresh = 0
    private(set) var strips: [Int: [CGImage]] = [:]
    var sound: URL?
    var soundName = ""
    private(set) var progress: Double?
    @ObservationIgnored let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    @ObservationIgnored private var players: [Int: VaultPlayer] = [:]
    @ObservationIgnored private var opened: [Int: URL] = [:]
    @ObservationIgnored private var halt = Halt()
    @ObservationIgnored private var last: (clip: Clip, sound: URL?, url: URL)?
    init(_ i: [VaultItem]) { items = i }
    deinit { try? FileManager.default.removeItem(at: dir) }

    func load(_ store: VaultStore) async throws {
        guard pieces.isEmpty else { return }; try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete]); var out: [Clip.Piece] = []
        for (k, i) in items.enumerated() {
            guard !i.isRestricted else { throw VaultError.unsupported }
            if i.kind == .video {
                let p = try VaultPlayer(reader: store.files.reader(i.blobID), type: i.utType); players[k] = p; guard let a = p.player.currentItem?.asset else { throw VaultError.unsupported }
                let d = try await a.load(.duration).seconds; guard d.isFinite, d > 0 else { throw VaultError.unsupported }; let s = try await !a.loadTracks(withMediaType: .audio).isEmpty
                out.append(.init(item: k, film: true, whole: d, start: 0, end: d, sound: s)); try await poster(k, 0)
            } else {
                let d = try await store.data(i); guard let c = await MediaTools.work({ MediaTools.downsample(d, max: 1000) }) else { throw VaultError.unsupported }; posters[k] = c; out.append(.init(item: k))
            }
        }
        pieces = out
    }
    private func still(_ k: Int, _ t: Double, _ side: CGFloat) async throws -> CGImage {
        guard let a = players[k]?.player.currentItem?.asset else { throw VaultError.unsupported }; let g = AVAssetImageGenerator(asset: a); g.appliesPreferredTrackTransform = true; g.maximumSize = CGSize(width: side, height: side); return try await g.image(at: CMTime(seconds: t, preferredTimescale: 600)).image
    }
    func poster(_ k: Int, _ t: Double) async throws { posters[k] = try await still(k, t, 1000) }
    func strip(_ k: Int, _ whole: Double) async { guard strips[k] == nil else { return }; var s: [CGImage] = []; for n in 0..<8 { if let i = try? await still(k, whole * (Double(n) + 0.5) / 8, 120) { s.append(i) } }; strips[k] = s }
    /// Where a new sound may be written.
    func place(_ ext: String) -> URL { dir.appending(path: "\(UUID().uuidString).\(ext)") }
    func use(_ u: URL?, _ name: String = "") { if let s = sound, s != u { try? FileManager.default.removeItem(at: s) }; sound = u; soundName = name }
    func stop() { halt.now() }

    private func sources(_ store: VaultStore, _ c: Clip, _ side: CGFloat) async throws -> [ClipSource] {
        var out: [ClipSource] = []
        for (k, i) in items.enumerated() {
            if i.kind == .video {
                if opened[k] == nil { let u = place(i.utType.preferredFilenameExtension ?? "mov"); try await store.open(i, into: u); opened[k] = u }
                out.append(.film(opened[k]!))
            } else {
                let files = store.files, id = i.blobID, e = c.sheet?.frames[k].edit ?? PhotoEdit()
                out.append(.photo { (try? files.reader(id).readAll()).flatMap(PhotoRenderer.init(data:))?.picture(e, max: side) })
            }
        }
        return out
    }
    private func busy<T>(_ store: VaultStore, _ body: (Halt, @escaping @Sendable (Double) -> Void) async throws -> T) async throws -> T {
        let h = Halt(); halt = h; progress = 0; store.beginWork(); UIApplication.shared.isIdleTimerDisabled = true; defer { progress = nil; store.endWork(); UIApplication.shared.isIdleTimerDisabled = false }
        return try await body(h) { p in Task { @MainActor [weak self] in if self?.progress != nil { self?.progress = p } } }
    }
    /// A small version to watch before saving. Kept until something changes.
    func draft(_ store: VaultStore, _ c: Clip) async throws -> URL {
        if let last, last.clip == c, last.sound == sound { return last.url }; if let last { try? FileManager.default.removeItem(at: last.url) }; last = nil
        return try await busy(store) { h, p in let u = place("mp4"); try await ClipWork.film(c, sources(store, c, 900), sound: sound, to: u, short: 480, halt: h, progress: p); last = (c, sound, u); return u }
    }
    func save(_ store: VaultStore, _ c: Clip, gif: Bool) async throws -> VaultItem {
        let name = "\(c.sheet == nil ? "Clip" : "Moving collage") \(Date.now.formatted(date: .abbreviated, time: .shortened))".replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: ".")
        return try await busy(store) { h, p in
            if gif { let d = try await ClipWork.gif(c, sources(store, c, 900), halt: h, progress: p); let made = try await store.add(picture: d, name: name + ".gif", type: .gif); try store.shelter(made, for: items); return made }
            let u = place("mp4"); try await ClipWork.film(c, sources(store, c, c.sheet == nil ? 2300 : 1800), sound: sound, to: u, halt: h, progress: p); let made = try await store.add(.init(file: u, name: name + ".mp4")); try store.shelter(made, for: items); return made
        }
    }
}

/// Two ways to put things together. Both are drawn, so the choice is clear without reading.
struct ClipView: View {
    @Environment(\.dismiss) private var dismiss
    let items: [VaultItem]
    @State private var style: Int?
    private var films: Int { items.filter { $0.kind == .video }.count }
    private var canSheet: Bool { (2...10).contains(items.count) && films <= 4 }
    var body: some View {
        switch style {
        case 0: StoryView(items: items)
        case 1: CollageView(items: items, moving: true)
        default:
            NavigationStack {
                ScrollView { VStack(spacing: 18) {
                    card("Story", "One after another, with gentle changes between them.", 0) { ZStack { ForEach(0..<3) { n in FoldedSheet(fold: 12, radius: 8).fill(Color.tint(n).front).frame(width: 62, height: 88).rotationEffect(.degrees(Double(n - 1) * 9)).offset(x: Double(n - 1) * 34) }; Image(systemName: "play.fill").font(.title2).foregroundStyle(.white).shadow(radius: 3) } }
                    card("Moving collage", canSheet ? "All together on one sheet, with the videos playing in their frames." : "For 2 to 10 pictures, and no more than 4 of them videos.", 1) { HStack(spacing: 5) { RoundedRectangle(cornerRadius: 6).fill(Color.tint(0).front).frame(width: 66).overlay { Image(systemName: "play.fill").foregroundStyle(.white) }; VStack(spacing: 5) { RoundedRectangle(cornerRadius: 6).fill(Color.tint(1).front); RoundedRectangle(cornerRadius: 6).fill(Color.tint(2).front) }.frame(width: 52) }.frame(height: 92) }.disabled(!canSheet).opacity(canSheet ? 1 : 0.5)
                    Text("Made on your phone and saved in your vault, up to a minute long. Your photos and videos stay as they are.").font(.footnote).foregroundStyle(Color.inkSoft).multilineTextAlignment(.center)
                }.padding(20).frame(maxWidth: 560).frame(maxWidth: .infinity) }.foregroundStyle(Color.ink).paperBackground().navigationTitle("Make a clip").navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } } }
            }
        }
    }
    private func card<A: View>(_ t: String, _ s: String, _ n: Int, @ViewBuilder _ art: () -> A) -> some View {
        Button { withAnimation(.snappy) { style = n }; Haptic.crease() } label: { VStack(spacing: 14) { art().frame(height: 104).accessibilityHidden(true); Text(t).font(.display(.title3)); Text(s).font(.subheadline).foregroundStyle(Color.inkSoft).multilineTextAlignment(.center) }.padding(20).frame(maxWidth: .infinity).background(Color.sheet, in: FoldedSheet(fold: 26, radius: 16)).contentShape(.rect) }.buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityIdentifier("clip-style-\(n)")
    }
}

struct ClipDraft: Identifiable { let id = UUID(); let url: URL }
struct ClipPlayer: View {
    @Environment(\.dismiss) private var dismiss
    let url: URL
    @State private var player: AVPlayer?
    var body: some View {
        NavigationStack { ZStack { Color.black.ignoresSafeArea(); if let player { VideoStage(player: player) {} } }.navigationTitle("Preview").navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } } }
            .environment(\.colorScheme, .dark).tint(.studio).onAppear { let p = AVPlayer(url: url); p.allowsExternalPlayback = false; player = p; p.play() }.onDisappear { player?.pause(); player = nil }
    }
}
/// Covers the screen while a clip is made, with a way out.
struct ClipProgress: View {
    let desk: ClipDesk
    var body: some View { if let p = desk.progress { ZStack { Color.black.opacity(0.8).ignoresSafeArea(); VStack(spacing: 18) { ProgressView(value: min(1, p)).frame(width: 220).tint(.studio); Text("Making your clip").foregroundStyle(.white); Text("Keep Foldlatch open.").font(.footnote).foregroundStyle(.white.opacity(0.7)); Button("Stop") { desk.stop() }.foregroundStyle(.white).frame(minWidth: 80, minHeight: 44) } } } }
}

/// Adding a voice, or a sound the person already has.
struct ClipSound: View {
    @Environment(VaultStore.self) private var store
    @Bindable var desk: ClipDesk
    @Binding var volume: Double
    let limit: Double
    @State private var recording = false
    @State private var choosing = false
    @State private var failure: Failure?
    private var saved: [VaultItem] { store.visible.filter { !$0.isRestricted && $0.utType.conforms(to: .audio) } }
    var body: some View {
        VStack(spacing: 10) {
            if desk.sound != nil {
                HStack { Label(desk.soundName, systemImage: "waveform").lineLimit(1); Spacer(); Button("Remove", role: .destructive) { desk.use(nil) }.foregroundStyle(Color.studio).frame(minHeight: 44) }
                StudioSlider(title: "Volume", value: $volume, range: 0...1, plain: 1) {}
            } else {
                HStack(spacing: 10) {
                    Button("Record your voice", systemImage: "mic") { recording = true }.frame(maxWidth: .infinity, minHeight: 44).background(.white.opacity(0.14), in: .capsule)
                    Menu("Add a sound", systemImage: "waveform") { ForEach(saved.prefix(20)) { i in Button(i.filename) { fromVault(i) } }; Button("Choose from Files", systemImage: "folder") { choosing = true } }.frame(maxWidth: .infinity, minHeight: 44).background(.white.opacity(0.14), in: .capsule)
                }.font(.subheadline.weight(.medium))
                Text("Your videos keep their own sound unless you turn it down.").font(.caption).foregroundStyle(.white.opacity(0.7))
            }
        }.buttonStyle(.plain).failureAlert($failure)
        .sheet(isPresented: $recording) { VoiceTake(place: { desk.place("m4a") }, limit: limit) { desk.use($0, "Your voice") }.presentationDetents([.medium]) }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.audio]) { r in
            do { let u = try r.get(), ok = u.startAccessingSecurityScopedResource(); defer { if ok { u.stopAccessingSecurityScopedResource() } }; let to = desk.place(u.pathExtension.isEmpty ? "m4a" : u.pathExtension); try FileManager.default.copyItem(at: u, to: to); try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: to.path); desk.use(to, u.deletingPathExtension().lastPathComponent) } catch { failure = .init(error) }
        }
    }
    private func fromVault(_ i: VaultItem) { Task { do { let u = desk.place(i.utType.preferredFilenameExtension ?? "m4a"); try await store.open(i, into: u); desk.use(u, i.filename) } catch { failure = .init(error) } } }
}

private struct VoiceTake: View {
    @Environment(\.dismiss) private var dismiss
    let place: () -> URL, limit: Double, done: (URL) -> Void
    @State private var recorder: AVAudioRecorder?
    @State private var file: URL?
    @State private var refused = false
    @State private var level = 0.0
    @State private var time = 0.0
    var body: some View {
        VStack(spacing: 20) {
            Text(recorder != nil ? "Recording" : refused ? "The microphone is off" : "Record your voice").font(.display(.title2))
            if refused { Text("Turn it on for Foldlatch in the Settings app.").foregroundStyle(Color.inkSoft); Button("Open Settings") { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } } }
            else {
                Text("\(Int(time)) of \(Int(limit)) seconds").monospacedDigit().foregroundStyle(Color.inkSoft)
                Button { recorder == nil ? start() : finish() } label: { ZStack { Circle().fill(Color.coral.opacity(0.25)).frame(width: 96 + level * 60, height: 96 + level * 60); Circle().fill(Color.coral).frame(width: 84, height: 84); Image(systemName: recorder == nil ? "mic.fill" : "stop.fill").font(.largeTitle).foregroundStyle(.white) }.frame(width: 170, height: 170) }.buttonStyle(.plain).accessibilityLabel(recorder == nil ? "Start recording" : "Stop and use it")
                Text("It stays in the clip. No other copy is kept.").font(.footnote).foregroundStyle(Color.inkSoft)
            }
        }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity).foregroundStyle(Color.ink).paperBackground()
        .task(id: recorder != nil) { while let r = recorder, !Task.isCancelled { r.updateMeters(); withAnimation(.linear(duration: 0.08)) { level = max(0, min(1, Double(r.averagePower(forChannel: 0)) / 45 + 1)) }; time = r.currentTime; if !r.isRecording || time >= limit { finish(); return }; try? await Task.sleep(for: .milliseconds(80)) } }
        .onDisappear { if let r = recorder { r.stop(); r.deleteRecording(); quiet() } }
    }
    private func start() {
        Task {
            guard await AVAudioApplication.requestRecordPermission() else { refused = true; return }
            do { let s = AVAudioSession.sharedInstance(); try s.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker]); try s.setActive(true); let u = place(), r = try AVAudioRecorder(url: u, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 1, AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue]); r.isMeteringEnabled = true; guard r.record(forDuration: limit) else { throw VaultError.unsupported }; file = u; recorder = r; Haptic.tap() } catch { Haptic.refuse() }
        }
    }
    private func finish() { recorder?.stop(); recorder = nil; quiet(); if let file { done(file) }; Haptic.unfold(); dismiss() }
    private func quiet() { try? AVAudioSession.sharedInstance().setCategory(.playback); try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
}

/// One after another.
struct StoryView: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var desk: ClipDesk
    @State private var c = Clip()
    @State private var start: Clip?
    @State private var leaving = false
    @State private var picked: UUID?
    @State private var tab = 0
    @State private var shown: CGImage?
    @State private var draft: ClipDraft?
    @State private var made: VaultItem?
    @State private var failure: Failure?
    init(items: [VaultItem]) { _desk = State(initialValue: ClipDesk(items)) }
    private var at: Int? { c.pieces.firstIndex { $0.id == picked } }
    private struct Look: Equatable { let clip: Clip, picked: UUID?, ready: Int }
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ZStack { if let shown { Image(decorative: shown, scale: 1).resizable().scaledToFit().clipShape(.rect(cornerRadius: 10)) } else { Color.white.opacity(0.06).aspectRatio(c.shape.ratio, contentMode: .fit).clipShape(.rect(cornerRadius: 10)) }
                    Button { play() } label: { Image(systemName: "play.fill").font(.title).foregroundStyle(.white).frame(width: 68, height: 68).glassEffect(.regular.interactive(), in: .circle) }.disabled(!c.fits || c.pieces.isEmpty).accessibilityLabel("Play the clip")
                }.padding(.horizontal, 18).padding(.top, 8).frame(maxWidth: .infinity, maxHeight: .infinity)
                HStack { Text(length(c.total)).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(c.fits ? .white : Color.studio).accessibilityIdentifier("clip-length"); if !c.fits { Text("A clip can be a minute long.").font(.subheadline); Button("Fit it") { withAnimation(.snappy) { c.fit() }; Haptic.crease() }.fontWeight(.semibold).foregroundStyle(Color.studio).frame(minHeight: 44) } }.padding(.top, 8)
                line; if let k = at { piece(k) } else { panel }
            }
            .background(Color.black.ignoresSafeArea()).foregroundStyle(.white).tint(.studio).navigationTitle("Story").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { if start.map({ $0 != c }) ?? false || desk.sound != nil { leaving = true } else { dismiss() } } }; ToolbarItem(placement: .confirmationAction) { ClipSave(total: c.total) { save(gif: $0) }.disabled(c.pieces.isEmpty || !c.fits || desk.progress != nil) } }
            .overlay { if c.pieces.isEmpty { ProgressView().controlSize(.large).tint(.white) }; ClipProgress(desk: desk) }
            .confirmationDialog("Leave without saving?", isPresented: $leaving, titleVisibility: .visible) { Button("Discard changes", role: .destructive) { dismiss() }; Button("Keep editing", role: .cancel) {} }
            .fullScreenCover(item: $draft) { ClipPlayer(url: $0.url) }.navigationDestination(item: $made) { i in CollageDone(item: i, clip: true) { dismiss() } }
        }.environment(\.colorScheme, .dark).interactiveDismissDisabled().failureAlert($failure)
        .task { do { try await desk.load(store); var n = Clip(pieces: desk.pieces); n.fit(); if c.pieces.isEmpty { c = n; start = n } } catch { failure = .init(error) } }
        .task(id: Look(clip: c, picked: picked, ready: desk.fresh)) { await draw() }
    }
    private func length(_ s: Double) -> String { Duration.seconds(s).formatted(.time(pattern: .minuteSecond(padMinuteToLength: 1, fractionalSecondsLength: 1))) }
    private func draw() async {
        guard !c.pieces.isEmpty else { return }; let c = c, posters = desk.posters, t = at.map { c.starts[$0] + c.pieces[$0].span / 2 } ?? min(1, c.total / 2)
        if let i = await MediaTools.work({ () -> CGImage? in let s = c.size(540), p = ClipPainter(c, s); return p.frame(t) { k, _ in posters[c.pieces[k].item].map { CIImage(cgImage: $0) } }.flatMap { PhotoRenderer.context.createCGImage($0, from: CGRect(origin: .zero, size: s)) } }), !Task.isCancelled { shown = i }
    }
    private var line: some View {
        ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 6) { ForEach(Array(c.pieces.enumerated()), id: \.element.id) { n, p in
            Button { withAnimation(.snappy) { picked = picked == p.id ? nil : p.id }; Haptic.select() } label: {
                Color.white.opacity(0.1).overlay { if let i = desk.posters[p.item] { Image(decorative: i, scale: 1).resizable().scaledToFill() } }.frame(width: 62, height: 62).overlay(alignment: .bottomTrailing) { Text(String(format: "%.1f", p.span)).font(.caption2.weight(.semibold)).monospacedDigit().padding(.horizontal, 4).background(.black.opacity(0.65), in: .rect(cornerRadius: 4)).padding(4) }
                    .overlay(alignment: .topLeading) { if p.film { Image(systemName: "video.fill").font(.caption2).shadow(radius: 2).padding(6) } }.clipShape(.rect(cornerRadius: 8)).overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(picked == p.id ? Color.studio : .clear, lineWidth: 3) }.contentShape(.rect)
            }.buttonStyle(.plain).draggable(p.id.uuidString).dropDestination(for: String.self) { d, _ in guard let from = c.pieces.firstIndex(where: { $0.id.uuidString == d.first }) else { return false }; withAnimation(.snappy) { let x = c.pieces.remove(at: from); c.pieces.insert(x, at: min(n, c.pieces.count)) }; Haptic.crease(); return true }
            .accessibilityLabel("\(p.film ? "Video" : "Photo") \(n + 1) of \(c.pieces.count), \(String(format: "%.1f", p.span)) seconds").accessibilityAddTraits(picked == p.id ? .isSelected : []).accessibilityIdentifier("clip-piece-\(n)")
        } }.padding(.horizontal, 16) }.frame(height: 74)
    }
    private func piece(_ k: Int) -> some View {
        let p = c.pieces[k]
        return VStack(spacing: 10) {
            if p.film {
                TrimBar(strip: desk.strips[p.item] ?? [], length: p.whole, start: $c.pieces[k].start, end: $c.pieces[k].end) { _ in }.frame(height: 46).task(id: p.item) { await desk.strip(p.item, p.whole) }
                    .task(id: p.start) { try? await Task.sleep(for: .milliseconds(120)); if !Task.isCancelled { try? await desk.poster(p.item, p.start) } }
                if p.sound { StudioSlider(title: "Sound", value: $c.pieces[k].volume, range: 0...1, plain: 1) {} } else { Text("This video has no sound.").font(.caption).foregroundStyle(.white.opacity(0.7)) }
            } else { StudioSlider(title: "Seconds", value: $c.pieces[k].end, range: 0.5...10, plain: 3, shown: { String(format: "%.1f", $0) }) {} }
            HStack { Button("Earlier", systemImage: "arrow.left") { move(k, -1) }.disabled(k == 0); Spacer(); Button("Later", systemImage: "arrow.right") { move(k, 1) }.disabled(k == c.pieces.count - 1); Spacer(); Button("Leave out", systemImage: "trash") { withAnimation(.snappy) { picked = nil; _ = c.pieces.remove(at: k) } }.disabled(c.pieces.count < 2); Spacer(); Button("Done", systemImage: "checkmark") { withAnimation(.snappy) { picked = nil } } }.font(.subheadline.weight(.medium)).buttonStyle(.plain).frame(minHeight: 44)
        }.padding(16).frame(maxWidth: 640, minHeight: 172)
    }
    private func move(_ k: Int, _ by: Int) { withAnimation(.snappy) { c.pieces.swapAt(k, k + by) }; Haptic.crease() }
    private var panel: some View {
        VStack(spacing: 12) {
            Picker("Change", selection: $tab) { Text("Shape").tag(0); Text("Motion").tag(1); Text("Title").tag(2); Text("Sound").tag(3) }.pickerStyle(.segmented)
            Group {
                switch tab {
                case 0: HStack(spacing: 0) { ForEach([Collage.Shape.story, .portrait, .square, .wide]) { s in Button { c.shape = s; Haptic.select() } label: { VStack(spacing: 6) { RoundedRectangle(cornerRadius: 3).strokeBorder(c.shape == s ? Color.studio : .white, lineWidth: 2).aspectRatio(s.ratio, contentMode: .fit).frame(width: 38, height: 38); Text(s.title).font(.caption) }.frame(maxWidth: .infinity, minHeight: 64) }.accessibilityAddTraits(c.shape == s ? .isSelected : []) } }
                case 1: VStack(spacing: 6) { Picker("Between pictures", selection: $c.change) { ForEach(Clip.Change.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented); Toggle("Slow zoom on photos", isOn: $c.drift).frame(minHeight: 44) }
                case 2: TextField("A few words at the start", text: .init(get: { c.title }, set: { c.title = String($0.prefix(50)) })).padding(12).background(.white.opacity(0.12), in: .rect(cornerRadius: 12)).submitLabel(.done).accessibilityIdentifier("clip-title")
                default: ClipSound(desk: desk, volume: $c.extra, limit: min(Clip.longest, max(1, c.total)))
                }
            }.buttonStyle(.plain).frame(minHeight: 84)
            Text("Tap a picture to change it, or hold and drag to move it.").font(.caption).foregroundStyle(.white.opacity(0.65))
        }.padding(16).frame(maxWidth: 640, minHeight: 172).dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }
    private func play() { Task { do { draft = .init(url: try await desk.draft(store, c)) } catch is CancellationError {} catch { failure = .init(error) } } }
    private func save(gif: Bool) { picked = nil; Task { do { made = try await desk.save(store, c, gif: gif); Haptic.unfold() } catch is CancellationError {} catch { failure = .init(error) } } }
}

struct ClipSave: View {
    let total: Double, save: (Bool) -> Void
    var body: some View { Menu("Save") { Button("Save as video", systemImage: "film") { save(false) }; Button("Save as GIF", systemImage: "square.stack.3d.forward.dottedline") { save(true) }; Section(total > Clip.longestGIF ? "A GIF has no sound, and holds the first 6 seconds." : "A GIF has no sound and fewer colours.") {} } }
}
