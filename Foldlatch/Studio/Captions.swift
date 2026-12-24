import AVFoundation
import Speech

/// Captions made from what's said in a video, worked out on this phone. The sound is never sent anywhere:
/// if the phone can't recognise speech by itself in this language, no captions are made.
enum Captions {
    struct Line: Equatable, Sendable, Identifiable { var id = UUID(); var start: Double, end: Double, text: String }
    enum Problem: LocalizedError {
        case notAllowed, notOnPhone, nothingSaid
        var errorDescription: String? {
            switch self {
            case .notAllowed: "Foldlatch isn’t allowed to recognise speech. You can allow it in Settings, Foldlatch."
            case .notOnPhone: "This phone can’t recognise speech in your language without sending it away, so no captions were made."
            case .nothingSaid: "No speech was found in this video."
            }
        }
    }

    /// Words with their start and length in seconds, gathered into short lines that are easy to read: at most seven words
    /// or three seconds, broken early at the end of a sentence or at a pause.
    static func lines(_ words: [(text: String, at: Double, length: Double)]) -> [Line] {
        var out: [Line] = [], now: [String] = [], from = 0.0, last = 0.0
        func close() { if !now.isEmpty { out.append(Line(start: from, end: max(last, from + 0.6), text: now.joined(separator: " "))) }; now = [] }
        for w in words where !w.text.trimmingCharacters(in: .whitespaces).isEmpty {
            if !now.isEmpty, now.count >= 7 || w.at + w.length - from > 3 || w.at - last > 0.8 { close() }
            if now.isEmpty { from = w.at }
            now.append(w.text); last = w.at + w.length
            if let e = w.text.last, ".?!".contains(e) { close() }
        }
        close()
        // Each line stays up until the next begins, if that's soon, so they don't flicker.
        for k in out.indices.dropLast() where out[k + 1].start - out[k].end < 0.5 { out[k].end = out[k + 1].start }
        return out
    }

    /// One recognition, finished exactly once: with words, an error, or when the person leaves.
    private final class Job: @unchecked Sendable {
        private let lock = NSLock(); private var c: CheckedContinuation<[(text: String, at: Double, length: Double)], Error>?; var task: SFSpeechRecognitionTask?
        func start(_ k: CheckedContinuation<[(text: String, at: Double, length: Double)], Error>) { lock.withLock { c = k } }
        func finish(_ r: Result<[(text: String, at: Double, length: Double)], Error>) { let k = lock.withLock { defer { c = nil }; return c }; k?.resume(with: r) }
        func cancel() { task?.cancel(); finish(.failure(CancellationError())) }
    }
    /// Asks once for permission to recognise speech.
    static func allowed() async -> Bool {
        if SFSpeechRecognizer.authorizationStatus() == .authorized { return true }
        return await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) } }
    }

    /// The video's sound, read on the phone, as caption lines. `video` and `folder` are a protected working copy.
    static func make(_ video: URL, in folder: URL, start: Double = 0, end: Double = 0) async throws -> [Line] {
        guard await allowed() else { throw Problem.notAllowed }
        guard let r = SFSpeechRecognizer(), r.supportsOnDeviceRecognition, r.isAvailable else { throw Problem.notOnPhone }
        let a = AVURLAsset(url: video), whole = try await a.load(.duration).seconds
        guard try await !a.loadTracks(withMediaType: .audio).isEmpty else { throw Problem.nothingSaid }
        let sound = folder.appending(path: "sound.m4a")
        guard let e = AVAssetExportSession(asset: a, presetName: AVAssetExportPresetAppleM4A) else { throw VaultError.unsupported }
        let to = end > start ? min(end, whole) : whole
        e.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600), end: CMTime(seconds: to, preferredTimescale: 600))
        try await e.export(to: sound, as: .m4a)
        defer { try? FileManager.default.removeItem(at: sound) }
        let q = SFSpeechURLRecognitionRequest(url: sound); q.requiresOnDeviceRecognition = true; q.shouldReportPartialResults = false; q.addsPunctuation = true
        let job = Job()
        let words: [(text: String, at: Double, length: Double)] = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                job.start(c); job.task = r.recognitionTask(with: q) { result, error in
                    if let result, result.isFinal { job.finish(.success(result.bestTranscription.segments.map { ($0.substring, $0.timestamp + start, $0.duration) })) }
                    else if let error { job.finish(.failure(error)) }
                }
            }
        } onCancel: { job.cancel() }
        withExtendedLifetime(r) {}
        let out = lines(words); guard !out.isEmpty else { throw Problem.nothingSaid }; return out
    }
}
