import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

/// Records straight into the vault. The recording is written only to a protected working file while it runs, sealed
/// the moment it stops, and written out in words on this phone so search finds it. Nothing is sent anywhere.
struct VoiceNoteView: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene
    var album: UUID? = nil
    @State private var recorder: AVAudioRecorder?
    @State private var file: URL?
    @State private var refused = false
    static let flat = [Double](repeating: 0, count: 48)
    @State private var levels = VoiceNoteView.flat
    /// Every reading since the start, kept to draw the note's shape once it's saved.
    @State private var heard: [Double] = []
    @State private var paused = false
    /// A call, Siri or another app took the microphone. What was said before it is kept.
    @State private var cutOff = false
    @State private var time = 0.0
    @State private var saving: String?
    @State private var failure: Failure?
    static let limit = 3 * 3600.0

    private var live: Bool { recorder != nil }
    private var headline: String { saving ?? (refused ? "The microphone is off" : !live ? "Private voice note" : paused ? "Paused" : "Recording") }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Label("Stays on this phone", systemImage: "lock.fill").font(.footnote.weight(.semibold)).foregroundStyle(Color.inkSoft)
                    .padding(.horizontal, 14).padding(.vertical, 8).background(Color.sheet, in: .capsule).shadow(color: .black.opacity(0.06), radius: 6, y: 2).padding(.top, 4)
                Spacer(minLength: 16)
                if refused {
                    Image(systemName: "mic.slash").font(.system(size: 44, weight: .light)).foregroundStyle(Color.coral).padding(.bottom, 14).accessibilityHidden(true)
                    Text(headline).font(.display(.title2)); Text("Turn it on for this app in the Settings app.").foregroundStyle(Color.inkSoft).padding(.top, 6)
                    Button("Open Settings") { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } }.buttonStyle(PrimaryButton()).padding(.top, 22)
                    Spacer(minLength: 16)
                } else {
                    Text(Duration.seconds(time).formatted(.time(pattern: .minuteSecond(padMinuteToLength: 2)))).font(.system(size: 68, weight: .light, design: .serif)).monospacedDigit()
                        .foregroundStyle(live ? Color.ink : Color.inkSoft).contentTransition(.numericText()).dynamicTypeSize(...DynamicTypeSize.xxLarge).accessibilityLabel("Length")
                    HStack(spacing: 8) { if live && !paused { Circle().fill(Color.coral).frame(width: 9, height: 9).opacity(time.truncatingRemainder(dividingBy: 1) < 0.5 ? 1 : 0.25).accessibilityHidden(true) }; Text(headline).font(.headline).contentTransition(.opacity) }
                        .foregroundStyle(live && !paused ? Color.coral : Color.inkSoft).padding(.top, 2)
                    Wave(levels: levels, tint: Color.coral, rest: Color.coral).frame(height: 110).padding(.horizontal, 22).padding(.vertical, 26).frame(maxWidth: .infinity)
                        .background(Color.sheet, in: FoldedSheet(fold: 26, radius: 24)).shadow(color: .black.opacity(0.08), radius: 14, y: 6).padding(.horizontal, 6).padding(.top, 30).accessibilityHidden(true)
                    Spacer(minLength: 16)
                    HStack(spacing: 38) {
                        Button { discard(); time = 0; levels = Self.flat; heard = []; paused = false; Haptic.tap() } label: { Image(systemName: "trash").font(.title3).frame(width: 56, height: 56).background(Color.sheet, in: .circle) }
                            .accessibilityLabel("Throw this recording away").opacity(live ? 1 : 0).disabled(!live)
                        Button { live ? finish() : start() } label: {
                            ZStack {
                                Circle().fill(Color.coral.opacity(0.14)).frame(width: 124, height: 124).scaleEffect(live && !paused ? 1 + (levels.last ?? 0) * 0.3 : 1)
                                Circle().fill(Color.sheet).frame(width: 96, height: 96).shadow(color: .black.opacity(0.12), radius: 10, y: 4)
                                RoundedRectangle(cornerRadius: live ? 9 : 38).fill(Color.coralFill).frame(width: live ? 34 : 76, height: live ? 34 : 76)
                            }.animation(.snappy, value: live)
                        }.buttonStyle(.plain).disabled(saving != nil).accessibilityLabel(live ? "Stop and save" : "Record").accessibilityIdentifier("voice-record")
                        Button { pause() } label: { Image(systemName: paused ? "mic.fill" : "pause.fill").font(.title3).frame(width: 56, height: 56).background(Color.sheet, in: .circle) }
                            .accessibilityLabel(paused ? "Carry on recording" : "Pause").opacity(live ? 1 : 0).disabled(!live)
                    }.foregroundStyle(Color.ink).buttonStyle(.plain)
                    Text(cutOff ? "Something else used the microphone, so recording stopped here. Tap the microphone to carry on, or the square to save." : live ? "Tap the square to stop and save." : "Tap to start. Up to three hours.").font(.subheadline).foregroundStyle(Color.inkSoft).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).padding(.top, 14).accessibilityIdentifier("voice-hint")
                }
                Text("Saved straight into your vault and written out on this phone, so you can search what was said. Nothing is sent anywhere.").font(.footnote).foregroundStyle(Color.inkSoft).multilineTextAlignment(.center).padding(.horizontal, 22).padding(.top, 22)
            }
            .padding(24).frame(maxWidth: .infinity).foregroundStyle(Color.ink).paperBackground()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { discard(); dismiss() }.disabled(saving != nil) } }
            .failureAlert($failure)
        }
        .interactiveDismissDisabled(live || saving != nil)
        .task(id: live) {
            while let r = recorder, !Task.isCancelled {
                if !paused, !r.isRecording { interrupted() }
                if !paused {
                    r.updateMeters(); let v = max(0, min(1, Double(r.averagePower(forChannel: 0)) / 50 + 1)), loud = v * v
                    withAnimation(.linear(duration: 0.08)) { levels.removeFirst(); levels.append(loud) }; heard.append(loud)
                    time = r.currentTime; if time >= Self.limit { finish(); return }
                }
                try? await Task.sleep(for: .milliseconds(80))
            }
        }
        // Only while it's listening: paused, the phone may sleep as usual.
        .onChange(of: live && !paused) { _, on in UIApplication.shared.isIdleTimerDisabled = on }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification).receive(on: DispatchQueue.main)) { n in if Self.began(n) { interrupted() } }
        // iOS stops the microphone once the app is off the screen, and the vault may lock. What was said is saved, never thrown away.
        .onChange(of: scene) { if scene == .background { finish() } }
        .onDisappear { finish(); UIApplication.shared.isIdleTimerDisabled = false }
    }
    static func began(_ n: Notification) -> Bool { (n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init) == .began }
    private func interrupted() {
        guard let r = recorder, !paused else { return }
        r.pause(); paused = true; cutOff = true; Haptic.refuse(); AccessibilityNotification.Announcement("Recording paused").post()
    }
    private func pause() {
        guard let r = recorder else { return }
        if paused {
            try? AVAudioSession.sharedInstance().setActive(true)
            // A recorder that iOS stopped for good would start its file again from nothing, so that one can only be saved.
            guard r.currentTime > 0 else { failure = .init("This recording can’t carry on. Tap the square to save it, then start another."); return }
            guard r.record() else { failure = .init("The microphone is still in use. Try again in a moment, or tap the square to save what you have."); return }
        } else { r.pause() }
        paused.toggle(); cutOff = false; Haptic.tap()
    }
    /// The whole recording's loudness in at most 72 steps: the loudest moment of each stretch, so a short word still shows.
    static func shape(_ heard: [Double], steps: Int = 72) -> [UInt8] {
        guard !heard.isEmpty else { return [] }
        let n = min(steps, heard.count)
        return (0..<n).map { k in let a = k * heard.count / n, b = max(a + 1, (k + 1) * heard.count / n); return UInt8(max(0, min(255, (heard[a..<b].max() ?? 0) * 255))) }
    }

    private func start() {
        Task {
            guard await AVAudioApplication.requestRecordPermission() else { refused = true; return }
            guard !store.isClosing, recorder == nil else { return } // locked while iOS was asking
            do {
                let s = AVAudioSession.sharedInstance(); try s.setCategory(.playAndRecord, mode: .spokenAudio, options: [.defaultToSpeaker, .allowBluetoothHFP]); try s.setActive(true)
                let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
                let u = dir.appending(path: "voice.m4a")
                let r = try AVAudioRecorder(url: u, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 1, AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue])
                r.isMeteringEnabled = true; guard r.record() else { throw VaultError.unsupported }
                // Counts as work, so a vault that locks now waits for this recording to be sealed.
                store.beginWork(); file = u; recorder = r; Haptic.crease()
            } catch { failure = .init(error); quiet() }
        }
    }
    private func finish() {
        guard let r = recorder, let u = file else { return }
        let length = max(time, r.currentTime), shape = Self.shape(heard), store = store, album = album
        r.stop(); recorder = nil; paused = false; cutOff = false; quiet(); if scene == .active { Haptic.unfold() }
        saving = "Sealing…"
        Task {
            var working = true; @MainActor func rest() { if working { working = false; store.endWork() } }
            defer { rest(); try? FileManager.default.removeItem(at: u.deletingLastPathComponent()); file = nil; saving = nil }
            do {
                let name = "Voice note \(Date.now.formatted(.dateTime.year().month(.abbreviated).day().hour().minute())).m4a".replacingOccurrences(of: ":", with: ".")
                var incoming = VaultStore.Incoming(url: u, name: name, type: .mpeg4Audio); incoming.deleteAfter = false
                let item = try await store.add(incoming, to: album)
                try? store.update { x in if let k = x.items.firstIndex(where: { $0.id == item.id }) { x.items[k].wave = shape; if x.items[k].duration == nil { x.items[k].duration = length } } }
                rest(); guard !store.isClosing else { return } // locked meanwhile: the note is safe, and the vault can close
                saving = "Writing it out…"
                if let words = try? await Captions.make(u, in: u.deletingLastPathComponent()).map(\.text).joined(separator: " "), !words.isEmpty {
                    try? store.update { x in if let k = x.items.firstIndex(where: { $0.id == item.id }) { x.items[k].text = words } }
                }
                dismiss()
            } catch { failure = .init(error) }
        }
    }
    private func discard() { cutOff = false; if let r = recorder { r.stop(); r.deleteRecording(); recorder = nil; quiet(); store.endWork() }; if let u = file, saving == nil { try? FileManager.default.removeItem(at: u.deletingLastPathComponent()); file = nil } }
    private func quiet() { try? AVAudioSession.sharedInstance().setCategory(.playback); try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
}

/// Loudness as mirrored bars. Bars up to `played` take the tint; the rest are quieter.
struct Wave: View {
    let levels: [Double]
    var played = 1.0
    let tint: Color, rest: Color
    var body: some View {
        GeometryReader { g in
            let n = max(1, levels.count), gap = n > 60 ? 2.0 : 3.0, w = max(1.5, (g.size.width - gap * Double(n - 1)) / Double(n))
            HStack(alignment: .center, spacing: gap) {
                ForEach(levels.indices, id: \.self) { k in
                    Capsule().fill(Double(k) < played * Double(n) ? tint : rest).opacity(played < 1 ? 1 : 0.35 + levels[k] * 0.65).frame(width: w, height: max(w, levels[k] * g.size.height))
                }
            }.frame(width: g.size.width, height: g.size.height)
        }
    }
}

/// A voice note in a grid: its shape and how long it runs, on the app's paper.
struct VoiceTile: View {
    let item: VaultItem
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color.tint(0).front.opacity(0.28), Color.tint(0).front.opacity(0.5)], startPoint: .top, endPoint: .bottom).background(Color.sheet)
            Wave(levels: AudioStage.levels(item, steps: 22), tint: Color.coral, rest: Color.coral).padding(.horizontal, 10).padding(.vertical, 22)
        }
        .overlay(alignment: .bottomLeading) { Image(systemName: "waveform").font(.caption2.weight(.bold)).foregroundStyle(Color.ink).padding(6).accessibilityHidden(true) }
    }
}

/// A voice note in the viewer: play it, move through it, change its speed, and read what was said.
struct AudioStage: View {
    let player: AVPlayer, item: VaultItem
    @State private var playing = false
    @State private var at = 0.0
    @State private var whole = 0.0
    @State private var speed: Float = 1
    /// The note's shape. One recorded before shapes were kept is drawn as an even line, not an invented one.
    static func levels(_ item: VaultItem, steps: Int = 72) -> [Double] {
        guard let w = item.wave, !w.isEmpty else { return [Double](repeating: 0.3, count: steps) }
        return (0..<steps).map { k in max(0.08, Double(w[k * w.count / steps]) / 255) }
    }
    var body: some View {
        let levels = Self.levels(item), span = max(whole, 0.1)
        VStack(spacing: 18) {
            Text(item.filename.replacingOccurrences(of: ".m4a", with: "")).font(.display(.title3)).foregroundStyle(.white).multilineTextAlignment(.center).padding(.horizontal, 24)
            GeometryReader { g in
                Wave(levels: levels, played: min(0.9999, at / span), tint: Color.tint(0).front, rest: .white.opacity(0.28)).contentShape(.rect)
                    .gesture(DragGesture(minimumDistance: 0).onChanged { seek(max(0, min(1, $0.location.x / g.size.width)) * span) })
            }
            .frame(height: 92).padding(.horizontal, 24)
            .accessibilityRepresentation { Slider(value: .init(get: { at }, set: { seek($0) }), in: 0...span).accessibilityLabel("Position") }
            HStack { Text(t(at)); Spacer(); Text(t(whole)) }.font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.7)).padding(.horizontal, 26)
            HStack(spacing: 34) {
                Button { seek(max(0, at - 15)) } label: { Image(systemName: "gobackward.15").font(.title) }.accessibilityLabel("Back 15 seconds")
                Button { playing ? player.pause() : player.playImmediately(atRate: speed); playing.toggle(); Haptic.tap() } label: { Image(systemName: playing ? "pause.fill" : "play.fill").font(.system(size: 30)).foregroundStyle(Color.night).frame(width: 78, height: 78).background(.white, in: .circle) }.accessibilityLabel(playing ? "Pause" : "Play")
                Button { seek(min(span, at + 15)) } label: { Image(systemName: "goforward.15").font(.title) }.accessibilityLabel("Forward 15 seconds")
            }.foregroundStyle(.white).buttonStyle(.plain)
            Button { speed = speed == 1 ? 1.5 : speed == 1.5 ? 2 : 1; if playing { player.rate = speed } } label: { Text(speed == 1 ? "1×" : speed == 1.5 ? "1.5×" : "2×").font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(.white).padding(.horizontal, 16).frame(minHeight: 36).background(.white.opacity(0.14), in: .capsule) }
                .buttonStyle(.plain).accessibilityLabel("Speed").accessibilityValue(speed == 1 ? "Normal" : speed == 1.5 ? "One and a half times" : "Double")
            if let words = item.text, !words.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Label("What was said", systemImage: "text.quote").font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.65))
                    let said = Text(words).font(.body).foregroundStyle(.white.opacity(0.92)).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                    // Short notes show whole; long ones scroll inside the card.
                    ViewThatFits(in: .vertical) { said.fixedSize(horizontal: false, vertical: true); ScrollView { said } }
                }.padding(18).frame(maxHeight: 240).fixedSize(horizontal: false, vertical: true).background(.white.opacity(0.08), in: .rect(cornerRadius: 18)).padding(.horizontal, 20)
            } else { Text("No words were written out for this recording.").font(.footnote).foregroundStyle(.white.opacity(0.6)) }
        }
        .task { whole = (try? await player.currentItem?.asset.load(.duration).seconds) ?? item.duration ?? 0; while !Task.isCancelled { let now = player.currentTime().seconds; if now.isFinite { at = now }; if playing, player.rate == 0, at >= whole - 0.2 { playing = false }; try? await Task.sleep(for: .milliseconds(120)) } }
        .onDisappear { player.pause() }
    }
    private func seek(_ s: Double) { at = s; player.seek(to: CMTime(seconds: s, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) }
    private func t(_ s: Double) -> String { Duration.seconds(s.isFinite ? s : 0).formatted(.time(pattern: .minuteSecond(padMinuteToLength: 1))) }
}
