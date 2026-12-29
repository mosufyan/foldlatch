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
    private(set) var buffering = false
    @ObservationIgnored private var stalled = 0.0
    let talk: BrowserTalk
    @ObservationIgnored let preview = FilmPreview()
    /// Opened from the site's full-screen button, which pauses the page's video on the way.
    @ObservationIgnored var autoplay = false
    @ObservationIgnored let page: PageVideo
    @ObservationIgnored private var film: BrowserFilm?
    @ObservationIgnored private var clock: Task<Void, Never>?
    @ObservationIgnored private var closed = false
    @ObservationIgnored private var held = 0.0
    @ObservationIgnored private var low = false
    @ObservationIgnored private let tap = VoiceTap()
    @ObservationIgnored private var fitted = false
    var inPage: Bool { player == nil && !loading }
    static let speeds = [0.5, 0.75, 1, 1.25, 1.5, 2]

    init(_ page: PageVideo, _ s: PageVideo.State, parts: TalkParts? = nil) {
        self.page = page; now = s.now; length = s.length; playing = s.playing; muted = s.muted; rate = s.rate
        #if DEBUG
        talk = BrowserTalk(parts ?? (TestSupport.wantsBrowserFilm ? TestSupport.browserTalk : TalkParts()))
        #else
        talk = BrowserTalk(parts ?? TalkParts())
        #endif
        talk.hush = s.muted
        preview.page = page; preview.agent = s.agent
        talk.page = page; talk.hint = s.lang
        talk.now = { [weak self] in self?.now ?? 0 }
        talk.loud = { [weak self] in if let self, self.muted { self.mute() } }
        talk.lower = { [weak self] on in self?.lower(on) }
    }

    func open(in web: WKWebView) async {
        guard !closed else { return }
        UIApplication.shared.isIdleTimerDisabled = true
        defer { if !closed { loading = false; run() } }
        guard var s = page.state else { return }
        if let fresh = (await page.call("look") as? [String: Any]).flatMap(PageVideo.State.init) { s = fresh; now = s.now; length = s.length; playing = s.playing; rate = s.rate }
        #if DEBUG
        if let local = TestSupport.browserFilm, !TestSupport.browserInPage { begin(AVURLAsset(url: local), s); talk.film = { AVURLAsset(url: local) }; return }
        #endif
        if let u = BrowserFilm.usable(s.src) {
            let cookies = await web.configuration.websiteDataStore.httpCookieStore.allCookies()
            guard !closed else { return }
            if let f = BrowserFilm(u, page: web.url, agent: s.agent.isEmpty ? nil : s.agent, cookies: cookies) {
                film = f
                if await f.ready() {
                    guard !closed else { f.close(); return }
                    await page.call("own")
                    guard !closed else { f.close(); return }
                    begin(f.asset(), s); talk.film = { f.asset() }
                    return
                }
                f.close(); film = nil
            }
        }
        guard !closed else { return }
        page.send("open"); page.send("mute", muted ? 1 : 0)
        if playing || autoplay { page.send("play") }
        await page.settled()
    }
    private func begin(_ a: AVAsset, _ s: PageVideo.State) {
        let p = AVPlayer(playerItem: AVPlayerItem(asset: a))
        p.allowsExternalPlayback = false; p.preventsDisplaySleepDuringVideoPlayback = true; p.isMuted = muted; p.defaultRate = Float(rate)
        player = p; preview.use(a)
        try? AVAudioReady.playback()
        p.seek(to: CMTime(seconds: s.now, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        // Opened on a paused video, or paused while it was getting ready, it waits for a tap.
        if playing || autoplay { p.play(); playing = true }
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
            let waiting = playing && p.timeControlStatus == .waitingToPlayAtSpecifiedRate
            stalled = waiting || p.currentItem?.status == .unknown ? stalled + 0.1 : 0
            if buffering != (stalled > 0.8) { buffering = stalled > 0.8 }
            if stalled > (p.currentItem?.status == .readyToPlay ? 15 : 8) { fallBack(); return }
            if low { let v: Float = tap.works.load(ordering: .relaxed) ? 1 : 0.15; if p.volume != v { p.volume = v } }
            let t = p.currentTime().seconds, d = p.currentItem?.duration.seconds ?? 0
            if d.isFinite, d > 0 { length = min(d, 1_000_000) }
            if Date.timeIntervalSinceReferenceDate > held {
                if t.isFinite { now = t }
                let going = p.timeControlStatus != .paused
                if going != playing { playing = going }
            }
        } else if let s = page.state, Date.timeIntervalSinceReferenceDate > held {
            if now != s.now { now = s.now }; if length != s.length { length = s.length }; if playing != s.playing { playing = s.playing }; if rate != s.rate { rate = s.rate }
        }
        if UIApplication.shared.isIdleTimerDisabled != playing { UIApplication.shared.isIdleTimerDisabled = playing }
        talk.tick(now, playing: playing, rate: rate)
    }
    /// The file couldn't be played here after all, so the page carries on.
    private func fallBack() {
        let kept = talk.choice
        talk.choice = TalkChoice(); talk.film = nil; low = false; buffering = false; preview.forget()
        player?.pause(); player?.replaceCurrentItem(with: nil); player = nil; film?.close(); film = nil
        hold()
        page.send("open"); page.send("seek", now); page.send("mute", muted ? 1 : 0); page.send("rate", rate); if playing { page.send("play") }
        talk.choice = kept
    }
    private func hold(_ s: Double = 0.6) { held = Date.timeIntervalSinceReferenceDate + s }

    func toggle() { playing ? pause() : play() }
    func play() {
        hold(); playing = true
        if length > 0, now >= length - 0.3 { seek(0) }
        guard !closed else { return }
        if let p = player { p.playImmediately(atRate: Float(rate)) } else { page.send("play") }
    }
    func pause() {
        hold(); playing = false; autoplay = false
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
        if let p = player {
            tap.on.store(on, ordering: .relaxed); p.volume = on && !tap.works.load(ordering: .relaxed) ? 0.15 : 1
            guard on, !fitted, let i = p.currentItem else { return }; fitted = true
            // Only the voices are taken out. Where they can't be, the whole sound is turned down instead.
            Task { [tap] in if let m = await VoiceTap.fit(tap, to: i.asset), !closed, player?.currentItem === i { i.audioMix = m } }
        } else {
            page.send("level", on ? 0.15 : 1)
        }
    }

    /// Stops all sound at once. The page gets its video back at the same moment, paused.
    func close() {
        guard !closed else { return }
        let native = player != nil
        talk.choice = TalkChoice(); talk.stop(); talk.dismiss(); preview.close()
        closed = true; clock?.cancel()
        UIApplication.shared.isIdleTimerDisabled = false
        film?.close(); film = nil
        if native, let p = player { p.pause(); p.replaceCurrentItem(with: nil); player = nil; page.send("seek", now); page.send("rate", rate); page.send("pause"); page.send("close") }
        else { page.send("pause"); page.send("close") }
        page.silence()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
    static func time(_ s: Double) -> String {
        let n = Int(min(max(0, s.isFinite ? s : 0), 1_000_000).rounded(.down)); return String(format: "%d:%02d:%02d", n / 3600, n / 60 % 60, n % 60)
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
                    Color.clear.contentShape(.rect).ignoresSafeArea().onTapGesture { withAnimation(still ? nil : .easeInOut(duration: 0.2)) { shown.toggle() }; touched += 1 }
                        .accessibilityElement().accessibilityLabel("Show controls").accessibilityAddTraits(.isButton).accessibilityHidden(shown)
                    if p.buffering && !shown { ProgressView().tint(.white).controlSize(.large).accessibilityLabel("Loading video") }
                    if shown && !choosing {
                        LinearGradient(colors: [.black.opacity(0.55), .clear, .clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom).ignoresSafeArea().allowsHitTesting(false)
                        controls(wide).transition(.opacity)
                    }
                    if !choosing { words(wide) }
                }
                if choosing { TalkPicker(talk: p.talk, wide: wide) { choosing = false; touched += 1 }.transition(.opacity) }
            }
            .frame(width: g.size.width, height: g.size.height)
        }
        .environment(\.colorScheme, .dark)
        .animation(still ? nil : .easeInOut(duration: 0.2), value: choosing)
        .translationTask(p.talk.asking) { s in
            do { try await s.prepareTranslation(); await p.talk.downloaded(true) } catch { if !Task.isCancelled { await p.talk.downloaded(false) } }
        }
        .task(id: touched) {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, p.playing, scrub == nil, !choosing, !voiceOver, !UIAccessibility.isSwitchControlRunning else { return }
            #if DEBUG
            if TestSupport.wantsBrowserFilm { return }
            #endif
            withAnimation(still ? nil : .easeOut(duration: 0.25)) { shown = false }
        }
        .onAppear {
            touched += 1
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-holdscrub") { Task { try? await Task.sleep(for: .seconds(2)); scrub = p.length * 0.6 } }
            #endif
        }
        .onChange(of: scrub == nil) { touched += 1 }
        .onChange(of: p.playing) { _, on in if !on { shown = true } else { touched += 1 } }
        .onDisappear { if turned { Self.turn(nil) } }
    }

    private func act(_ f: @escaping () -> Void) -> () -> Void { { f(); touched += 1; Haptic.tap() } }
    private func round(_ label: String, _ icon: String, _ id: String, size: CGFloat = 44, _ f: @escaping () -> Void) -> some View {
        Button(action: act(f)) { Image(systemName: icon).font(.system(size: size * 0.4, weight: .semibold)).foregroundStyle(.white).frame(width: size, height: size) }
            .buttonStyle(.plain).glassEffect(Self.shade.interactive(), in: .circle).accessibilityLabel(label).accessibilityIdentifier(id)
    }
    /// Darkened, so white controls stay clear over a bright picture.
    static let shade = Glass.regular.tint(.black.opacity(0.45))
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
        .glassEffect(Self.shade.interactive(), in: .circle).accessibilityLabel("Speed").accessibilityValue(Self.x(p.rate)).accessibilityIdentifier("player-speed")
    }
    static func x(_ r: Double) -> String { r.formatted(.number.precision(.fractionLength(0...2))) + "×" }
    private var languages: some View {
        let c = p.talk.choice
        return Button(action: act { choosing = true }) {
            HStack(spacing: 7) {
                Image(systemName: "captions.bubble.fill")
                Text((c.audio ?? c.subtitles).map { "Audio & Subtitles · \($0.short)" } ?? "Audio & Subtitles").lineLimit(1).minimumScaleFactor(0.8)
            }.font(.footnote.weight(.semibold)).foregroundStyle(.white).padding(.horizontal, 14).frame(height: 44)
        }
        .buttonStyle(.plain).glassEffect(c.on ? .regular.tint(Color.coralFill).interactive() : Self.shade.interactive(), in: .capsule)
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
                round(p.playing ? "Pause" : "Play", p.playing ? "pause.fill" : "play.fill", "player-play", size: wide ? 72 : 84, p.toggle)
                    .overlay { if p.buffering { ProgressView().tint(.white).controlSize(.small).offset(y: wide ? -48 : -56).accessibilityLabel("Loading video") } }
                round("Forward 10 seconds", "goforward.10", "player-forward", size: 58) { p.skip(10) }
            }
            Spacer(minLength: 0)
            if !wide { HStack(spacing: 10) { languages; Spacer(minLength: 0); speed; if rotates { rotate(wide) } } }
            bar
        }
        .padding(.horizontal, wide ? 24 : 16).padding(.vertical, wide ? 10 : 12)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
    private var bar: some View {
        let at = scrub ?? p.now
        return HStack(spacing: 12) {
            Text(BrowserPlayer.time(at)).accessibilityLabel("Played \(BrowserPlayer.time(at))")
            if p.length > 0 {
                Scrubber(p: p, scrub: $scrub)
                Text("−" + BrowserPlayer.time(max(0, p.length - at))).foregroundStyle(.white.opacity(0.7)).accessibilityLabel("Left \(BrowserPlayer.time(max(0, p.length - at)))")
            } else {
                Spacer(); Text("LIVE").font(.caption.weight(.bold)).padding(.horizontal, 8).padding(.vertical, 3).background(Color.coralFill, in: .capsule).accessibilityLabel("Live video")
            }
        }
        .font(.footnote.weight(.medium)).monospacedDigit().foregroundStyle(.white).tint(.white)
        .padding(.horizontal, 16).frame(height: 44).glassEffect(Self.shade, in: .capsule)
    }
    private func words(_ wide: Bool) -> some View {
        VStack(spacing: 8) {
            Spacer()
            if p.talk.problem != nil { TalkProblem(talk: p.talk).frame(maxWidth: 520) }
            if let s = p.talk.status { TalkStatus(text: s).allowsHitTesting(false) }
            if let t = p.talk.subtitle {
                Text(t).font(wide ? .title3.weight(.semibold) : .headline).foregroundStyle(.white).multilineTextAlignment(.center).lineLimit(4).minimumScaleFactor(0.8)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                    .padding(.horizontal, 12).padding(.vertical, 6).background(.black.opacity(0.72), in: .rect(cornerRadius: 8)).accessibilityIdentifier("player-subtitle").allowsHitTesting(false)
            }
        }
        .padding(.horizontal, wide ? 80 : 20).padding(.bottom, shown ? (wide ? 70 : 128) : 32)
        .animation(still ? nil : .easeInOut(duration: 0.2), value: shown)
    }
}

/// Drag along the video and see the moment you are heading to.
struct Scrubber: View {
    let p: BrowserPlayer
    @Binding var scrub: Double?
    @State private var still: UIImage?
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, f = min(1, max(0, (scrub ?? p.now) / max(p.length, 0.1))), x = w * f
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.28)).frame(height: scrub == nil ? 4 : 6)
                Capsule().fill(.white).frame(width: max(0, x), height: scrub == nil ? 4 : 6)
                Circle().fill(.white).frame(width: scrub == nil ? 14 : 20, height: scrub == nil ? 14 : 20).offset(x: x - (scrub == nil ? 7 : 10)).shadow(radius: 2)
            }
            .frame(maxHeight: .infinity).contentShape(.rect)
            .overlay(alignment: .bottomLeading) {
                if let s = scrub {
                    let box: CGFloat = 160
                    let ratio = still.map { $0.size.height / max($0.size.width, 1) } ?? 9 / 16
                    VStack(spacing: 4) {
                        if let still {
                            Image(uiImage: still).resizable().scaledToFill().frame(width: ratio > 1 ? 90 : box, height: ratio > 1 ? 90 * min(ratio, 1.8) : box * ratio)
                                .clipShape(.rect(cornerRadius: 8)).overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.white, lineWidth: 1.5) }
                                .accessibilityIdentifier("player-preview")
                        }
                        Text(BrowserPlayer.time(s)).font(.caption.weight(.bold)).monospacedDigit().foregroundStyle(.white).padding(.horizontal, 8).padding(.vertical, 3).background(.black.opacity(0.75), in: .capsule)
                    }
                    .frame(width: box).offset(x: min(max(x - box / 2, -50), w - box + 50), y: -50).allowsHitTesting(false)
                    .shadow(color: .black.opacity(0.5), radius: 8)
                }
            }
            .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                scrub = min(1, max(0, d.location.x / max(w, 1))) * p.length
            }.onEnded { _ in if let s = scrub { p.seek(s) }; scrub = nil })
        }
        .task(id: scrub != nil) {
            guard scrub != nil else { still = nil; return }
            var shown = -100.0
            while !Task.isCancelled, let s = scrub {
                if abs(s - shown) >= 1.5 { shown = s; if let i = await p.preview.still(at: s), !Task.isCancelled { still = i } }
                try? await Task.sleep(for: .milliseconds(60))
            }
        }
        .accessibilityElement().accessibilityLabel("Position").accessibilityValue(BrowserPlayer.time(p.now))
        .accessibilityAdjustableAction { d in p.skip(d == .increment ? 10 : -10) }
        .accessibilityIdentifier("player-position")
    }
}

struct TalkStatus: View {
    let text: String
    var body: some View {
        HStack(spacing: 8) { ProgressView().tint(.white).controlSize(.small); Text(text).font(.footnote.weight(.medium)).foregroundStyle(.white) }
            .padding(.horizontal, 14).padding(.vertical, 8).glassEffect(.regular, in: .capsule)
            .accessibilityElement(children: .combine).accessibilityIdentifier("player-talk-status")
    }
}

/// Why translation stopped, with a way to try again.
struct TalkProblem: View {
    let talk: BrowserTalk
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Color.coral).accessibilityHidden(true)
                Text(talk.problem ?? "").font(.footnote.weight(.medium)).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("talk-problem")
                Spacer(minLength: 0)
            }
            HStack(spacing: 10) {
                if talk.canRetry { Button("Try again") { talk.retry(); Haptic.tap() }.buttonStyle(.glassProminent).tint(Color.coralFill).accessibilityIdentifier("talk-retry") }
                Button("Dismiss") { talk.dismiss() }.buttonStyle(.glass).tint(.white).accessibilityIdentifier("talk-dismiss")
            }.font(.footnote.weight(.semibold))
        }
        .padding(14).background(.black.opacity(0.85), in: .rect(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(.white.opacity(0.15)) }
    }
}

/// Audio on one side, subtitles on the other, each chosen on its own.
struct TalkPicker: View {
    let talk: BrowserTalk
    let wide: Bool
    let done: () -> Void
    @Environment(\.dynamicTypeSize) private var size
    var body: some View {
        ZStack(alignment: wide ? .bottomTrailing : .bottom) {
            Color.black.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: wide ? 16 : 22) {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("LIVE TRANSLATION · ON THIS IPHONE", systemImage: "lock.fill").font(.caption.weight(.bold)).tracking(1).foregroundStyle(Color.coral)
                        Text("Audio & Subtitles").font(.title2.weight(.bold)).foregroundStyle(.white).accessibilityAddTraits(.isHeader)
                    }
                    if talk.problem != nil { TalkProblem(talk: talk) }
                    if let s = talk.status { TalkStatus(text: s) }
                    if wide {
                        HStack(alignment: .top, spacing: 40) { audio; subtitles; spoken }
                    } else {
                        if size.isAccessibilitySize { audio; subtitles }
                        else { HStack(alignment: .top, spacing: 16) { audio; subtitles } }
                        sourceWide
                    }
                    Text("A voice speaks the translation in place of the original one, and the music stays. On sites that stream, the page opens again first. Nothing is sent anywhere, and nothing is kept once the player closes.")
                        .font(.footnote).foregroundStyle(.white.opacity(0.65)).fixedSize(horizontal: false, vertical: true)
                }.padding(.horizontal, wide ? 40 : 24).padding(.top, wide ? 16 : 28).padding(.bottom, wide ? 90 : 150)
            }
            // Words fade out before they reach the button.
            if !wide { VStack(spacing: 0) { Spacer(minLength: 0); LinearGradient(stops: [.init(color: .black.opacity(0), location: 0), .init(color: .black, location: 0.45)], startPoint: .top, endPoint: .bottom).frame(height: 170) }.ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true) }
            Button(action: done) { Image(systemName: "xmark").font(.system(size: 18, weight: .semibold)).foregroundStyle(.white).frame(width: 48, height: 48) }
                .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .circle).padding(20).accessibilityLabel("Done").accessibilityIdentifier("talk-done")
        }
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, done)
        .task { await talk.lookUp() }
    }
    private var audio: some View { column("Audio", "audio", "Original", talk.choice.audio) { talk.choice.audio = $0 } }
    private var subtitles: some View { column("Subtitles", "subtitles", "Off", talk.choice.subtitles) { talk.choice.subtitles = $0 } }
    private var spoken: some View {
        let auto = talk.choice.spoken == nil ? talk.spoken.map { "Automatic (\($0.plain))" } ?? "Automatic" : "Automatic"
        return column("Video language", "spoken", auto, talk.choice.spoken, source: true) { talk.choice.spoken = $0 }
    }
    /// The languages a video may be in, two to a row.
    @ViewBuilder private var sourceWide: some View {
        if size.isAccessibilitySize { spoken } else {
            VStack(alignment: .leading, spacing: 2) {
                Text("Video language").font(.headline).foregroundStyle(.white.opacity(0.9)).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
                Divider().overlay(.white.opacity(0.15)).padding(.bottom, 4)
                let pick = talk.choice.spoken
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 0)], spacing: 2) {
                    row(pick == nil ? talk.spoken.map { "Automatic (\($0.plain))" } ?? "Automatic" : "Automatic", pick == nil, "spoken-off") { talk.choice.spoken = nil }
                    ForEach(TalkLanguage.allCases) { l in
                        let off = talk.hearable.map { !$0.contains(l) } == true && pick != l
                        row(l.name, pick == l, "spoken-\(l.rawValue)", note: off ? "Not on this iPhone" : nil) { talk.choice.spoken = l }.disabled(off)
                    }
                }
            }
        }
    }
    private func column(_ title: String, _ id: String, _ none: String, _ pick: TalkLanguage?, source: Bool = false, _ set: @escaping (TalkLanguage?) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.headline).foregroundStyle(.white.opacity(0.9)).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
            Divider().overlay(.white.opacity(0.15)).padding(.bottom, 4)
            row(none, pick == nil, "\(id)-off") { set(nil) }
            ForEach(source ? TalkLanguage.allCases : TalkLanguage.outputs) { l in
                let off = source && talk.hearable.map { !$0.contains(l) } == true && pick != l
                row(l.name, pick == l, "\(id)-\(l.rawValue)", note: off ? "Not on this iPhone" : nil) { set(l) }.disabled(off)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func row(_ t: String, _ on: Bool, _ id: String, note: String? = nil, _ f: @escaping () -> Void) -> some View {
        Button { f(); Haptic.tap() } label: {
            HStack(spacing: 10) {
                Image(systemName: "checkmark").font(.subheadline.weight(.bold)).foregroundStyle(Color.coral).opacity(on ? 1 : 0).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(t).font(.body.weight(on ? .semibold : .regular)).foregroundStyle(.white.opacity(note != nil ? 0.4 : on ? 1 : 0.75))
                    if let note { Text(note).font(.caption).foregroundStyle(.white.opacity(0.5)) }
                }
                Spacer(minLength: 0)
            }.frame(minHeight: 44).contentShape(.rect)
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier(id)
    }
}
