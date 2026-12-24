import AVFoundation
import Observation
import SwiftUI

/// Makes a clean copy to send: smaller, and without place, camera, date or anything else the file carried.
enum ChatWork {
    struct Ready: Sendable { let data: Data, kind: ChatMedia.Kind, width: Int, height: Int, duration: Double?, preview: Data? }
    static func photo(_ d: Data) async throws -> Ready { try await MediaTools.work {
        guard let i = MediaTools.downsample(d, max: 2400), let out = MediaTools.encode(i, quality: 0.82) else { throw VaultError.unsupported }; return .init(data: out, kind: .photo, width: i.width, height: i.height, duration: nil, preview: small(i))
    } }
    static func film(_ u: URL, _ change: VideoWork.Change, in dir: URL) async throws -> Ready {
        var c = change; c.size = .medium; if c.end <= 0 || c.end - c.start > ChatMedia.limit { c.end = c.start + ChatMedia.limit }; let to = dir.appending(path: UUID().uuidString + ".mp4"); defer { try? FileManager.default.removeItem(at: to) }
        try await VideoWork.export(u, to: to, c); let a = AVURLAsset(url: to), g = AVAssetImageGenerator(asset: a); g.appliesPreferredTrackTransform = true; g.maximumSize = .init(width: 2000, height: 2000); let i = try await g.image(at: .zero).image, l = try await a.load(.duration).seconds
        return .init(data: try Data(contentsOf: to), kind: .video, width: i.width, height: i.height, duration: l, preview: small(i))
    }
    static func small(_ i: CGImage) -> Data? { MediaTools.resize(i, max: 260).flatMap { MediaTools.encode($0, quality: 0.6) } }
    /// A square picture for a profile, or a whole one for a status.
    static func portrait(_ d: Data) async throws -> Data { try await MediaTools.work {
        guard let i = MediaTools.downsample(d, max: 900) else { throw VaultError.unsupported }; let s = min(i.width, i.height); guard let sq = i.cropping(to: CGRect(x: (i.width - s) / 2, y: (i.height - s) / 3, width: s, height: s)) else { throw VaultError.unsupported }; return try fit(sq, [480, 360, 240], ChatProfile.maxPicture)
    } }
    static func poster(_ d: Data) async throws -> Data { try await MediaTools.work { guard let i = MediaTools.downsample(d, max: 1400) else { throw VaultError.unsupported }; return try fit(i, [1280, 960, 720, 540], ChatStatus.maxPicture) } }
    private static func fit(_ i: CGImage, _ sizes: [Int], _ most: Int) throws -> Data { for s in sizes { for q in [0.75, 0.5] { if let r = MediaTools.resize(i, max: s), let d = MediaTools.encode(r, quality: q), d.count <= most { return d } } }; throw VaultError.tooBig }
}

/// Sound that also plays when the phone is set to silent, because someone pressed play.
enum AVAudioReady { static func playback() throws { try AVAudioSession.sharedInstance().setCategory(.playback); try AVAudioSession.sharedInstance().setActive(true) } }

/// Records at most a minute into a protected file, reads it into memory and deletes it.
@MainActor @Observable final class VoiceRecorder {
    private(set) var time = 0.0
    private(set) var levels: [UInt8] = []
    private(set) var refused = false
    private(set) var on = false
    private(set) var made: (data: Data, seconds: Double, wave: [UInt8])?
    @ObservationIgnored private var r: AVAudioRecorder?
    @ObservationIgnored private var beat: Task<Void, Never>?
    func start() async {
        guard await AVAudioApplication.requestRecordPermission() else { refused = true; return }
        do {
            let s = AVAudioSession.sharedInstance(); try s.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker]); try s.setActive(true)
            let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
            let x = try AVAudioRecorder(url: dir.appending(path: "voice.m4a"), settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 24000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 48000]); x.isMeteringEnabled = true; guard x.record(forDuration: ChatMedia.limit) else { throw VaultError.unsupported }
            r = x; on = true; levels = []; time = 0; made = nil; Haptic.tap()
            beat = Task { [weak self] in while !Task.isCancelled, let self, let r = self.r { r.updateMeters(); if r.isRecording { self.time = r.currentTime; self.levels.append(UInt8(max(4, min(100, (Double(r.averagePower(forChannel: 0)) / 45 + 1) * 100)))) } else { self.stop(); break }; try? await Task.sleep(for: .milliseconds(80)) } }
        } catch { drop(); Haptic.refuse() }
    }
    func stop() {
        guard let x = r else { return }; let t = max(time, x.currentTime); x.stop(); beat?.cancel(); r = nil; on = false; quiet(); defer { try? FileManager.default.removeItem(at: x.url.deletingLastPathComponent()) }
        if t > 0.5, let d = try? Data(contentsOf: x.url) { made = (d, min(t, ChatMedia.limit), Self.wave(levels)) }; Haptic.crease()
    }
    func drop() { beat?.cancel(); if let x = r { x.stop(); try? FileManager.default.removeItem(at: x.url.deletingLastPathComponent()); quiet() }; r = nil; on = false; made = nil; time = 0; levels = [] }
    private func quiet() { try? AVAudioSession.sharedInstance().setCategory(.playback); try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    static func wave(_ l: [UInt8], _ n: Int = 36) -> [UInt8] { guard !l.isEmpty else { return [] }; return (0..<n).map { k in let a = k * l.count / n, b = max(a + 1, (k + 1) * l.count / n); return l[a..<min(b, l.count)].max() ?? 4 } }
}
/// Plays a voice message from memory.
@MainActor @Observable final class VoicePlayer: NSObject, AVAudioPlayerDelegate {
    private(set) var note: UUID?
    private(set) var part = 0.0
    @ObservationIgnored private var p: AVAudioPlayer?
    @ObservationIgnored private var beat: Task<Void, Never>?
    func play(_ d: Data, note n: UUID) throws {
        stop(); try? AVAudioSession.sharedInstance().setCategory(.playback); let x = try AVAudioPlayer(data: d); x.delegate = self; p = x; note = n; x.play()
        beat = Task { [weak self] in while !Task.isCancelled, let self, let p = self.p { self.part = p.duration > 0 ? p.currentTime / p.duration : 0; try? await Task.sleep(for: .milliseconds(60)) } }
    }
    func stop() { beat?.cancel(); p?.stop(); p = nil; note = nil; part = 0 }
    nonisolated func audioPlayerDidFinishPlaying(_ x: AVAudioPlayer, successfully f: Bool) { Task { @MainActor in self.stop() } }
}
