import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

/// Records straight into the vault. The recording is written only to a protected working file while it runs, sealed
/// the moment it stops, and written out in words on this phone so search finds it. Nothing is sent anywhere.
struct VoiceNoteView: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var album: UUID? = nil
    @State private var recorder: AVAudioRecorder?
    @State private var file: URL?
    @State private var refused = false
    @State private var levels: [Double] = Array(repeating: 0, count: 40)
    @State private var time = 0.0
    @State private var saving: String?
    @State private var failure: Failure?
    static let limit = 3 * 3600.0

    var body: some View {
        NavigationStack {
            VStack(spacing: 26) {
                Spacer()
                Text(saving ?? (recorder != nil ? "Recording" : refused ? "The microphone is off" : "Private voice note")).font(.display(.title2)).contentTransition(.opacity)
                if refused {
                    Text("Turn it on for this app in the Settings app.").foregroundStyle(Color.inkSoft)
                    Button("Open Settings") { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } }
                } else {
                    Text(Duration.seconds(time).formatted(.time(pattern: .minuteSecond(padMinuteToLength: 2)))).font(.system(size: 44, weight: .light, design: .rounded)).monospacedDigit().foregroundStyle(recorder != nil ? Color.ink : Color.inkSoft)
                    HStack(alignment: .center, spacing: 3) {
                        ForEach(levels.indices, id: \.self) { k in Capsule().fill(Color.coral.opacity(0.35 + levels[k] * 0.65)).frame(width: 4, height: 6 + levels[k] * 64) }
                    }.frame(height: 72).accessibilityHidden(true)
                    Button { recorder == nil ? start() : finish() } label: {
                        ZStack {
                            Circle().strokeBorder(Color.coral.opacity(0.35), lineWidth: 4).frame(width: 92, height: 92)
                            RoundedRectangle(cornerRadius: recorder == nil ? 37 : 10).fill(Color.coral).frame(width: recorder == nil ? 74 : 38, height: recorder == nil ? 74 : 38)
                        }.animation(.snappy, value: recorder != nil)
                    }.buttonStyle(.plain).disabled(saving != nil).accessibilityLabel(recorder == nil ? "Record" : "Stop and save").accessibilityIdentifier("voice-record")
                }
                Spacer()
                Text("Saved straight into your vault and written out on this phone, so you can search what was said. Nothing is sent anywhere.").font(.footnote).foregroundStyle(Color.inkSoft).multilineTextAlignment(.center).padding(.horizontal, 30)
            }
            .padding(24).frame(maxWidth: .infinity).foregroundStyle(Color.ink).paperBackground()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { discard(); dismiss() }.disabled(saving != nil) } }
            .failureAlert($failure)
        }
        .interactiveDismissDisabled(recorder != nil || saving != nil)
        .task(id: recorder != nil) {
            while let r = recorder, !Task.isCancelled {
                r.updateMeters(); let v = max(0, min(1, Double(r.averagePower(forChannel: 0)) / 50 + 1))
                withAnimation(.linear(duration: 0.08)) { levels.removeFirst(); levels.append(v * v) }
                time = r.currentTime; if time >= Self.limit { finish(); return }
                try? await Task.sleep(for: .milliseconds(80))
            }
        }
        .onDisappear { discard() }
    }

    private func start() {
        Task {
            guard await AVAudioApplication.requestRecordPermission() else { refused = true; return }
            do {
                let s = AVAudioSession.sharedInstance(); try s.setCategory(.playAndRecord, mode: .spokenAudio, options: [.defaultToSpeaker, .allowBluetoothHFP]); try s.setActive(true)
                let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
                let u = dir.appending(path: "voice.m4a")
                let r = try AVAudioRecorder(url: u, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 1, AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue])
                r.isMeteringEnabled = true; guard r.record() else { throw VaultError.unsupported }
                file = u; recorder = r; Haptic.crease()
            } catch { failure = .init(error); quiet() }
        }
    }
    private func finish() {
        guard let r = recorder, let u = file else { return }
        r.stop(); recorder = nil; quiet(); Haptic.unfold()
        saving = "Sealing…"
        Task {
            defer { try? FileManager.default.removeItem(at: u.deletingLastPathComponent()); file = nil; saving = nil }
            do {
                let name = "Voice note \(Date.now.formatted(.dateTime.year().month(.abbreviated).day().hour().minute())).m4a".replacingOccurrences(of: ":", with: ".")
                var incoming = VaultStore.Incoming(url: u, name: name, type: .mpeg4Audio); incoming.deleteAfter = false
                let item = try await store.add(incoming, to: album)
                saving = "Writing it out…"
                if let words = try? await Captions.make(u, in: u.deletingLastPathComponent()).map(\.text).joined(separator: " "), !words.isEmpty {
                    try? store.update { x in if let k = x.items.firstIndex(where: { $0.id == item.id }) { x.items[k].text = words } }
                }
                dismiss()
            } catch { failure = .init(error) }
        }
    }
    private func discard() { if let r = recorder { r.stop(); r.deleteRecording(); recorder = nil; quiet() }; if let u = file, saving == nil { try? FileManager.default.removeItem(at: u.deletingLastPathComponent()); file = nil } }
    private func quiet() { try? AVAudioSession.sharedInstance().setCategory(.playback); try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
}

/// A voice note in the viewer: play it, move through it, and read what was said.
struct AudioStage: View {
    let player: AVPlayer, item: VaultItem
    @State private var playing = false
    @State private var at = 0.0
    @State private var whole = 0.0
    var body: some View {
        VStack(spacing: 22) {
            Image(systemName: "waveform").font(.system(size: 54, weight: .light)).foregroundStyle(.white.opacity(0.9)).symbolEffect(.variableColor.iterative, isActive: playing).accessibilityHidden(true)
            Slider(value: .init(get: { at }, set: { at = $0; player.seek(to: CMTime(seconds: $0, preferredTimescale: 600)) }), in: 0...max(whole, 0.1)).tint(.white).padding(.horizontal, 30).accessibilityLabel("Position")
            HStack { Text(t(at)); Spacer(); Text(t(whole)) }.font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.7)).padding(.horizontal, 32)
            Button { playing ? player.pause() : player.play(); playing.toggle(); Haptic.tap() } label: { Image(systemName: playing ? "pause.circle.fill" : "play.circle.fill").font(.system(size: 64)).foregroundStyle(.white) }.accessibilityLabel(playing ? "Pause" : "Play")
            if let words = item.text, !words.isEmpty {
                ScrollView { Text(words).font(.body).foregroundStyle(.white.opacity(0.9)).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled).padding(18) }
                    .background(.white.opacity(0.08), in: .rect(cornerRadius: 16)).padding(.horizontal, 20).frame(maxHeight: 260)
            } else { Text("No words were written out for this recording.").font(.footnote).foregroundStyle(.white.opacity(0.6)) }
        }
        .task { whole = (try? await player.currentItem?.asset.load(.duration).seconds) ?? 0; while !Task.isCancelled { at = player.currentTime().seconds; if playing, player.rate == 0, at >= whole - 0.2 { playing = false }; try? await Task.sleep(for: .milliseconds(250)) } }
        .onDisappear { player.pause() }
    }
    private func t(_ s: Double) -> String { Duration.seconds(s.isFinite ? s : 0).formatted(.time(pattern: .minuteSecond(padMinuteToLength: 1))) }
}
