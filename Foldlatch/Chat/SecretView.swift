import SwiftUI

/// Shows one photo or video they sent, under the rules they chose. It lives in memory only and is gone when this closes.
struct SecretView: View {
    @Environment(ChatCenter.self) private var center
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let talk: UUID, note: UUID
    @State private var stage = Stage.closed
    @State private var data: Data?
    @State private var left = 0.0
    @State private var saved = false
    @State private var failure: Failure?
    @State private var here = false
    private enum Stage { case closed, loading(Double), photo(CGImage), film(MemoryFilm), shut(String) }
    /// Kept as it was when it opened, because the chat forgets the key at once.
    @State private var media: ChatMedia?
    private var name: String { center.talk(talk)?.name ?? "" }
    private var isOpen: Bool { switch stage { case .photo, .film: true; default: false } }
    var body: some View {
        ZStack {
            Color.night.ignoresSafeArea()
            switch stage {
            case .closed: door
            case .loading(let p): ProgressView(value: p) { Text("Opening").foregroundStyle(.white) }.tint(Color.coral).padding(50)
            case .photo(let i): SealedPicture(image: i).pinchZoom().ignoresSafeArea().accessibilityElement().accessibilityLabel("Photo from \(name)").accessibilityIdentifier("secret-photo")
            case .film(let f): SealedFilm(film: f).pinchZoom().ignoresSafeArea().accessibilityElement().accessibilityLabel("Video from \(name)").accessibilityIdentifier("secret-film")
            case .shut(let s): VStack(spacing: 18) { FoldMark(size: 84); Text(s).font(.headline).multilineTextAlignment(.center); Button("Close") { dismiss() }.buttonStyle(PrimaryButton()).frame(maxWidth: 260) }.foregroundStyle(.white).padding(30)
            }
            if center.captured, isOpen { VStack(spacing: 16) { FoldMark(size: 84); Text("Your screen is being recorded or shared").font(.display(.title2)).multilineTextAlignment(.center); Text("This stays covered until it stops. \(name) was told.").multilineTextAlignment(.center).opacity(0.8) }.foregroundStyle(.white).padding(30).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.night).ignoresSafeArea() }
        }
        .overlay(alignment: .top) { if isOpen { top } }.overlay(alignment: .bottom) { if isOpen { bottom } }.statusBarHidden().environment(\.colorScheme, .dark).failureAlert($failure)
        .onAppear { here = true; if case .media(let m)? = center.talk(talk)?.notes.first(where: { $0.id == note })?.content { media = m; if m.rule.isKept { open() } } }
        .onChange(of: center.captured) { if case .film(let f) = stage { center.captured ? f.player.pause() : f.player.play() } }
        // Taken back while it's on screen: it closes at once.
        .onChange(of: center.talk(talk)?.notes.first { $0.id == note }?.content) { _, c in if case .gone? = c { finish(); stage = .shut("\(name) took this back.") } }
        .onDisappear { here = false; finish() }
    }
    private var door: some View {
        VStack(spacing: 18) {
            if let m = media {
                Image(systemName: m.rule.icon).font(.system(size: 46, weight: .light)).foregroundStyle(Color.tint(1).front); Text(m.rule.seconds.map { "You have \($0) seconds" } ?? (m.rule.opens == 1 ? "This opens once" : m.rule.title)).font(.display(.title)).multilineTextAlignment(.center)
                Text("\(name) will see that you opened it. Don’t photograph it: what they share stays theirs.").multilineTextAlignment(.center).opacity(0.8)
                Button("Open it") { open() }.buttonStyle(PrimaryButton()).padding(.top, 8); Button("Not now") { dismiss() }.frame(minHeight: 44)
            }
        }.foregroundStyle(.white).padding(30).frame(maxWidth: 420)
    }
    private var top: some View {
        HStack { Button { dismiss() } label: { Image(systemName: "xmark").font(.headline).frame(width: 44, height: 44).glassEffect(in: .circle) }.accessibilityLabel("Close"); Spacer()
            if let s = media?.rule.seconds { ZStack { Circle().stroke(.white.opacity(0.25), lineWidth: 4); Circle().trim(from: 0, to: left / Double(s)).stroke(Color.tint(1).front, style: .init(lineWidth: 4, lineCap: .round)).rotationEffect(.degrees(-90)); Text("\(Int(left.rounded(.up)))").font(.headline).monospacedDigit() }.frame(width: 44, height: 44).accessibilityLabel("\(Int(left)) seconds left") }
        }.foregroundStyle(.white).padding(.horizontal, 18).padding(.top, 8)
    }
    @ViewBuilder private var bottom: some View {
        VStack(spacing: 12) { if let c = media?.caption, !c.isEmpty { Shield { Text(c).foregroundStyle(.white).multilineTextAlignment(.center).frame(maxWidth: .infinity, maxHeight: .infinity) }.frame(height: 60) }
            if media?.rule.save == true { Button(saved ? "In your vault" : "Save to my vault", systemImage: saved ? "checkmark" : "square.and.arrow.down") { save() }.font(.headline).padding(.horizontal, 20).frame(minHeight: 48).glassEffect(in: .capsule).disabled(saved) }
        }.foregroundStyle(.white).padding(20)
    }
    private func open() {
        stage = .loading(0); Task {
            do {
                let d = try await center.open(note, in: talk) { p in if case .loading = stage { stage = .loading(p) } }; try stillThere(); if media?.rule.save == true { data = d }
                if media?.kind == .video { try AVAudioReady.playback(); let f = MemoryFilm(d); f.loop = media?.rule.seconds == nil; stage = .film(f); if !center.captured { f.player.play() } } else { guard let i = await MediaTools.work({ MediaTools.downsample(d, max: 2400) }) else { throw VaultError.damaged }; try stillThere(); stage = .photo(i) }
                Haptic.unfold(); if let s = media?.rule.seconds { await count(Double(s)) }
            } catch is CancellationError {} catch { guard case .loading = stage else { return }; stage = .shut((error as? VaultError) == .notFound ? "This can’t be opened any more." : error.localizedDescription) }
        }
    }
    /// They may have taken it back, or this may have closed, while it was loading.
    private func stillThere() throws { guard here, case .loading = stage, case .media? = center.talk(talk)?.notes.first(where: { $0.id == note })?.content else { throw CancellationError() } }
    private func count(_ s: Double) async {
        left = s; var last = Date.now; while left > 0, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)); guard isOpen else { return }; if !center.captured { left -= Date.now.timeIntervalSince(last) }; last = .now }; dismiss()
    }
    private func finish() { if case .film(let f) = stage { f.stop() }; data = nil; if isOpen || !here { stage = .shut("") } }
    private func save() {
        guard let d = data, let m = media else { return }; saved = true
        Task { do { if m.kind == .photo { _ = try await store.add(picture: d, name: "From \(name).heic", type: MediaTools.imageType(d) ?? .heic) } else { let u = try TemporaryCopy.write(d, "From \(name.filter { $0.isLetter || $0.isNumber }).mp4"); _ = try await store.add(.init(file: u, name: "From \(name).mp4")) }; Haptic.crease() } catch { saved = false; failure = .init(error) } }
    }
}
