import AVFoundation
import SwiftUI
import Translation
import WebKit

/// The browser's own video player: plain files play here directly, everything else stays in the page beneath.
@MainActor @Observable final class BrowserPlayer {
    private(set) var now: Double
    private(set) var length: Double
    private(set) var playing: Bool
    private(set) var muted: Bool
    private(set) var rate: Double
    private(set) var loading = true
    private(set) var player: AVPlayer?
    let talk = BrowserTalk()
    @ObservationIgnored let page: PageVideo
    @ObservationIgnored private var film: BrowserFilm?
    @ObservationIgnored private var clock: Task<Void, Never>?
    @ObservationIgnored private var closed = false
    @ObservationIgnored private var held = 0.0
    @ObservationIgnored private var low = false
    var inPage: Bool { player == nil && !loading }
    static let speeds = [0.5, 0.75, 1, 1.25, 1.5, 2]

    init(_ page: PageVideo, _ s: PageVideo.State) {
        self.page = page; now = s.now; length = s.length; playing = s.playing; muted = s.muted; rate = s.rate
        talk.page = page; talk.hint = s.lang
        talk.now = { [weak self] in self?.now ?? 0 }
        talk.lower = { [weak self] on in self?.lower(on) }
    }

    func open(in web: WKWebView) async {
        UIApplication.shared.isIdleTimerDisabled = true
        defer { if !closed { loading = false; run() } }
        guard let s = page.state else { return }
        #if DEBUG
        if let local = TestSupport.browserFilm { begin(AVURLAsset(url: local), s); talk.film = { AVURLAsset(url: local) }; return }
        #endif
        if let u = BrowserFilm.usable(s.src) {
            let cookies = await web.configuration.websiteDataStore.httpCookieStore.allCookies()
            guard !closed else { return }
            if let f = BrowserFilm(u, page: web.url, agent: s.agent.isEmpty ? nil : s.agent, cookies: cookies) {
                film = f
                if await f.ready(), !closed {
                    await page.call("pause")
                    guard !closed else { return }
                    begin(f.asset(), s); talk.film = { f.asset() }
                    return
                }
                f.close(); film = nil
            }
        }
        guard !closed else { return }
        await page.call("open")
    }
    private func begin(_ a: AVAsset, _ s: PageVideo.State) {
        let p = AVPlayer(playerItem: AVPlayerItem(asset: a))
        p.allowsExternalPlayback = false; p.preventsDisplaySleepDuringVideoPlayback = true; p.isMuted = muted; p.defaultRate = Float(rate)
        player = p
        try? AVAudioReady.playback()
        p.seek(to: CMTime(seconds: s.now, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        p.play(); playing = true
    }
    private func run() {
        clock = Task { [weak self] in
            while !Task.isCancelled {
                self?.step(); try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }
    private func step() {
        guard !closed else { return }
        if let p = player {
            if p.currentItem?.status == .failed { fallBack(); return }
            let t = p.currentTime().seconds, d = p.currentItem?.duration.seconds ?? 0
            if d.isFinite, d > 0 { length = d }
            if Date.timeIntervalSinceReferenceDate > held {
                if t.isFinite { now = t }
                playing = p.timeControlStatus != .paused
            }
        } else if let s = page.state, Date.timeIntervalSinceReferenceDate > held {
            now = s.now; length = s.length; playing = s.playing; rate = s.rate
        }
        talk.tick(now, playing: playing, rate: rate)
    }
    /// The file couldn't be played here after all, so the page carries on.
    private func fallBack() {
        talk.stop(); talk.film = nil; talk.choice = TalkChoice(); low = false
        player?.pause(); player = nil; film?.close(); film = nil
        page.send("open"); page.send("seek", now); page.send("play")
    }
    private func hold(_ s: Double = 0.6) { held = Date.timeIntervalSinceReferenceDate + s }

    func toggle() { playing ? pause() : play() }
    func play() {
        hold(); playing = true
        if length > 0, now >= length - 0.3 { seek(0) }
        if let p = player { p.playImmediately(atRate: Float(rate)) } else { page.send("play") }
    }
    func pause() {
        hold(); playing = false
        if let p = player { p.pause() } else { page.send("pause") }
        talk.tick(now, playing: false, rate: rate)
    }
    func seek(_ t: Double) {
        let t = min(max(0, t), length > 0 ? length : max(0, t)); hold(0.8); now = t
        if let p = player { p.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) } else { page.send("seek", t) }
        talk.jumped()
    }
    func skip(_ by: Double) { seek(now + by) }
    func mute() {
        muted.toggle(); talk.hush = muted
        if let p = player { p.isMuted = muted } else { page.send("mute", muted ? 1 : 0) }
    }
    func speed(_ r: Double) {
        hold(); rate = r
        if let p = player { p.defaultRate = Float(r); if playing { p.rate = Float(r) } } else { page.send("rate", r) }
    }
    private func lower(_ on: Bool) {
        guard on != low, !closed else { return }; low = on
        if let p = player { p.volume = on ? 0.15 : 1 } else {
            page.send("level", on ? 0.15 : 1)
            if on { try? AVAudioSession.sharedInstance().setCategory(.playback, options: [.mixWithOthers]); try? AVAudioSession.sharedInstance().setActive(true) }
        }
    }

    /// Stops all sound at once. The page gets its video back at the same moment, paused.
    func close() {
        guard !closed else { return }
        talk.stop(); talk.choice = TalkChoice()
        closed = true; clock?.cancel()
        UIApplication.shared.isIdleTimerDisabled = false
        film?.close(); film = nil
        if let p = player { p.pause(); p.replaceCurrentItem(with: nil); player = nil; page.send("seek", now) }
        else { page.send("pause"); page.send("close") }
    }
    static func time(_ s: Double) -> String {
        let n = Int(max(0, s.isFinite ? s : 0).rounded(.down)); return String(format: "%d:%02d:%02d", n / 3600, n / 60 % 60, n % 60)
    }
}

struct BrowserPlayerView: View {
    let p: BrowserPlayer
    let close: () -> Void
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var shown = true
    @State private var touched = 0
    @State private var scrub: Double?
    @State private var choosing = false
    @State private var turned = false

    var body: some View {
        GeometryReader { g in
            let wide = g.size.width > g.size.height
            ZStack {
                if let player = p.player { Color.black.ignoresSafeArea(); FilmLayer(player: player).ignoresSafeArea().accessibilityHidden(true) }
                else if p.loading {
                    Color.black.ignoresSafeArea(); ProgressView().tint(.white).controlSize(.large)
                    closer.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                if !p.loading {
                    Color.clear.contentShape(.rect).ignoresSafeArea().onTapGesture { withAnimation(still ? nil : .easeInOut(duration: 0.2)) { shown.toggle() }; touched += 1 }.accessibilityHidden(true)
                    if shown {
                        LinearGradient(colors: [.black.opacity(0.55), .clear, .clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom).ignoresSafeArea().allowsHitTesting(false)
                        controls(wide).transition(.opacity)
                    }
                    words(wide)
                }
                if choosing { TalkPicker(talk: p.talk, wide: wide) { choosing = false; touched += 1 }.transition(.opacity) }
            }
            .frame(width: g.size.width, height: g.size.height)
        }
        .environment(\.colorScheme, .dark)
        .animation(still ? nil : .easeInOut(duration: 0.2), value: choosing)
        .translationTask(p.talk.asking) { s in
            do { try await s.prepareTranslation(); await p.talk.downloaded(true) } catch { await p.talk.downloaded(false) }
        }
        .task(id: touched) {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, p.playing, scrub == nil, !choosing, !voiceOver else { return }
            #if DEBUG
            if TestSupport.browserFilm != nil { return }
            #endif
            withAnimation(still ? nil : .easeOut(duration: 0.25)) { shown = false }
        }
        .onAppear { touched += 1 }
        .onDisappear { if turned { Self.turn(nil) } }
    }

    private func act(_ f: @escaping () -> Void) -> () -> Void { { f(); touched += 1; Haptic.tap() } }
    private func round(_ label: String, _ icon: String, _ id: String, size: CGFloat = 44, _ f: @escaping () -> Void) -> some View {
        Button(action: act(f)) { Image(systemName: icon).font(.system(size: size * 0.4, weight: .semibold)).foregroundStyle(.white).frame(width: size, height: size) }
            .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .circle).accessibilityLabel(label).accessibilityIdentifier(id)
    }
    private var closer: some View { round("Close video", "xmark", "player-close", close) }
    private var sound: some View { round(p.muted ? "Sound on" : "Sound off", p.muted ? "speaker.slash.fill" : "speaker.wave.2.fill", "player-mute", p.mute) }
    private var rotates: Bool { UIDevice.current.userInterfaceIdiom == .phone }
    private func rotate(_ wide: Bool) -> some View { round(wide ? "Turn upright" : "Turn sideways", "rectangle.portrait.rotate", "player-rotate") { turned = true; Self.turn(wide ? .portrait : .landscapeRight) } }
    static func turn(_ o: UIInterfaceOrientationMask?) {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        if let o { scene.requestGeometryUpdate(.iOS(interfaceOrientations: o)) }
        else if scene.effectiveGeometry.interfaceOrientation.isLandscape, !UIDevice.current.orientation.isLandscape { scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait)) }
    }
    private var speed: some View {
        Menu {
            Picker("Speed", selection: .init(get: { p.rate }, set: { p.speed($0); touched += 1 })) { ForEach(BrowserPlayer.speeds, id: \.self) { Text(Self.x($0)).tag($0) } }
        } label: {
            Group { if p.rate == 1 { Image(systemName: "gauge.with.dots.needle.67percent").font(.system(size: 18, weight: .semibold)) } else { Text(Self.x(p.rate)).font(.caption.weight(.bold)) } }
                .foregroundStyle(.white).frame(width: 44, height: 44)
        }
        .glassEffect(.regular.interactive(), in: .circle).accessibilityLabel("Speed").accessibilityValue(Self.x(p.rate)).accessibilityIdentifier("player-speed")
    }
    static func x(_ r: Double) -> String { r.formatted(.number.precision(.fractionLength(0...2))) + "×" }
    private var languages: some View {
        let c = p.talk.choice
        return Button(action: act { choosing = true }) {
            HStack(spacing: 7) {
                Image(systemName: "captions.bubble.fill")
                Text(c.on ? "Audio & Subtitles · \((c.audio ?? c.subtitles!).short)" : "Audio & Subtitles").lineLimit(1).minimumScaleFactor(0.8)
            }.font(.footnote.weight(.semibold)).foregroundStyle(.white).padding(.horizontal, 14).frame(height: 44)
        }
        .buttonStyle(.plain).glassEffect(c.on ? .regular.tint(Color.coralFill).interactive() : .regular.interactive(), in: .capsule)
        .accessibilityIdentifier("player-talk")
    }
    private func controls(_ wide: Bool) -> some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                closer; Spacer(minLength: 0)
                if wide { languages; speed; if rotates { rotate(wide) } }
                sound
            }
            Spacer(minLength: 0)
            HStack(spacing: wide ? 44 : 30) {
                round("Back 10 seconds", "gobackward.10", "player-back", size: 58) { p.skip(-10) }
                round(p.playing ? "Pause" : "Play", p.playing ? "pause.fill" : "play.fill", "player-play", size: 84, p.toggle)
                round("Forward 10 seconds", "goforward.10", "player-forward", size: 58) { p.skip(10) }
            }
            Spacer(minLength: 0)
            if !wide { HStack(spacing: 10) { languages; Spacer(minLength: 0); speed; if rotates { rotate(wide) } } }
            bar
        }
        .padding(.horizontal, wide ? 24 : 16).padding(.vertical, wide ? 10 : 12)
    }
    private var bar: some View {
        let at = scrub ?? p.now
        return HStack(spacing: 12) {
            Text(BrowserPlayer.time(at)).accessibilityLabel("Played \(BrowserPlayer.time(at))")
            Slider(value: .init(get: { min(scrub ?? p.now, max(p.length, 0.1)) }, set: { scrub = $0; touched += 1 }), in: 0...max(p.length, 0.1)) { Text("Position") } onEditingChanged: { on in
                if !on, let s = scrub { p.seek(s); scrub = nil }
            }.disabled(p.length <= 0).accessibilityIdentifier("player-position")
            Text("−" + BrowserPlayer.time(max(0, p.length - at))).foregroundStyle(.white.opacity(0.7)).accessibilityLabel("Left \(BrowserPlayer.time(max(0, p.length - at)))")
        }
        .font(.footnote.weight(.medium)).monospacedDigit().foregroundStyle(.white).tint(.white)
        .padding(.horizontal, 16).frame(height: 44).glassEffect(.regular, in: .capsule)
    }
    private func words(_ wide: Bool) -> some View {
        VStack(spacing: 8) {
            Spacer()
            if let s = p.talk.status {
                Text(s).font(.footnote.weight(.medium)).foregroundStyle(.white).multilineTextAlignment(.center).padding(.horizontal, 14).padding(.vertical, 8).glassEffect(.regular, in: .capsule).accessibilityIdentifier("player-talk-status")
            }
            if let t = p.talk.subtitle {
                Text(t).font(.system(size: wide ? 20 : 18, weight: .semibold)).foregroundStyle(.white).multilineTextAlignment(.center).lineLimit(3)
                    .padding(.horizontal, 12).padding(.vertical, 6).background(.black.opacity(0.7), in: .rect(cornerRadius: 8)).accessibilityIdentifier("player-subtitle")
            }
        }
        .padding(.horizontal, wide ? 80 : 20).padding(.bottom, shown ? (wide ? 70 : 128) : 32).allowsHitTesting(false)
        .animation(still ? nil : .easeInOut(duration: 0.2), value: shown)
    }
}

/// Audio on one side, subtitles on the other, each chosen on its own.
struct TalkPicker: View {
    let talk: BrowserTalk
    let wide: Bool
    let done: () -> Void
    var body: some View {
        ZStack(alignment: wide ? .bottomTrailing : .bottom) {
            Color.black.opacity(0.88).ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Text("LIVE TRANSLATION · ON THIS IPHONE").font(.caption.weight(.bold)).tracking(1).foregroundStyle(Color.coral)
                    if wide { HStack(alignment: .top, spacing: 48) { audio; subtitles; spoken } }
                    else { audio; subtitles; spoken }
                    Text("A voice reads the translation. Background sound is turned down while it speaks.").font(.footnote).foregroundStyle(.white.opacity(0.6))
                }.padding(.horizontal, wide ? 40 : 24).padding(.top, wide ? 24 : 36).padding(.bottom, 90)
            }
            Button(action: done) { Image(systemName: "xmark").font(.system(size: 18, weight: .semibold)).foregroundStyle(.white).frame(width: 48, height: 48) }
                .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .circle).padding(20).accessibilityLabel("Done").accessibilityIdentifier("talk-done")
        }
    }
    private var audio: some View { column("Audio", "audio", "Original", talk.choice.audio) { talk.choice.audio = $0 } }
    private var subtitles: some View { column("Subtitles", "subtitles", "Off", talk.choice.subtitles) { talk.choice.subtitles = $0 } }
    private var spoken: some View { column("Video language", "spoken", "Automatic", talk.choice.spoken) { talk.choice.spoken = $0 } }
    private func column(_ title: String, _ id: String, _ none: String, _ pick: TalkLanguage?, _ set: @escaping (TalkLanguage?) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.title3.weight(.bold)).foregroundStyle(.white).padding(.bottom, 6).accessibilityAddTraits(.isHeader)
            row(none, pick == nil, "\(id)-off") { set(nil) }
            ForEach(TalkLanguage.allCases) { l in row(l.name, pick == l, "\(id)-\(l.rawValue)") { set(l) } }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func row(_ t: String, _ on: Bool, _ id: String, _ f: @escaping () -> Void) -> some View {
        Button { f(); Haptic.tap() } label: {
            HStack(spacing: 10) {
                Image(systemName: "checkmark").font(.subheadline.weight(.bold)).foregroundStyle(Color.coral).opacity(on ? 1 : 0)
                Text(t).font(.body.weight(on ? .semibold : .regular)).foregroundStyle(.white.opacity(on ? 1 : 0.72))
                Spacer(minLength: 0)
            }.frame(minHeight: 44).contentShape(.rect)
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier(id)
    }
}
