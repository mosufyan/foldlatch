import AVFoundation
import Speech

/// Listens to a video's sound on this phone. Speech to text never leaves it.
enum Listener {
    typealias Words = [(text: String, at: Double, length: Double)]
    struct Heard: Sendable { var words: [(text: String, at: Double, length: Double)]; var sure: Double }
    enum Problem: LocalizedError {
        case unsupported(TalkLanguage), silent, unheard, noTranslation(TalkLanguage), noVoice(TalkLanguage), broken
        /// Whether trying again could help.
        var passes: Bool { switch self { case .noTranslation, .broken: true; default: false } }
        var errorDescription: String? {
            switch self {
            case .unsupported(let l): "This iPhone can’t recognise \(l.plain) speech on its own, so this video can’t be translated."
            case .silent: "This video has no sound to translate."
            case .unheard: "Foldlatch couldn’t reach this video’s sound. Protected videos and some players keep it to themselves."
            case .noTranslation(let l): "\(l.plain) translation isn’t ready on this iPhone. Allow its download when asked, or check that iOS is up to date."
            case .noVoice(let l): "The \(l.plain) voice isn’t on this iPhone. You can add it in Settings, Accessibility, Read & Speak."
            case .broken: "Translation stopped working. Try again."
            }
        }
    }

    static func module(_ l: TalkLanguage) async -> (any SpeechModule)? {
        if SpeechTranscriber.isAvailable, let x = await SpeechTranscriber.supportedLocale(equivalentTo: l.locale) {
            let p = SpeechTranscriber.Preset.timeIndexedProgressiveTranscription
            return SpeechTranscriber(locale: x, transcriptionOptions: p.transcriptionOptions, reportingOptions: [.fastResults], attributeOptions: [.audioTimeRange, .transcriptionConfidence])
        }
        if let x = await DictationTranscriber.supportedLocale(equivalentTo: l.locale) {
            return DictationTranscriber(locale: x, contentHints: [], transcriptionOptions: [.punctuation], reportingOptions: [.frequentFinalization], attributeOptions: [.audioTimeRange, .transcriptionConfidence])
        }
        return nil
    }
    static func installed(_ l: TalkLanguage) async -> Bool { guard let m = await module(l) else { return false }; return await AssetInventory.status(forModules: [m]) == .installed }
    static func prepare(_ l: TalkLanguage) async throws {
        guard let m = await module(l) else { throw Problem.unsupported(l) }
        if let r = try await AssetInventory.assetInstallationRequest(supporting: [m]) { try await r.downloadAndInstall() }
    }
    static func can(_ l: TalkLanguage) async -> Bool { await module(l) != nil }

    /// Everything said in one stretch of sound, timed from its beginning.
    static func hear(_ s: [Float], rate: Double, in l: TalkLanguage) async throws -> Heard {
        guard rate.isFinite, rate >= 4_000, rate <= 192_000 else { throw Problem.broken }
        if s.isEmpty { return Heard(words: [], sure: 0) }
        guard let m = await module(l) else { throw Problem.unsupported(l) }
        let best = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [m])
        guard let f = best ?? AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true) else { throw Problem.broken }
        let (stream, input) = AsyncStream<AnalyzerInput>.makeStream()
        let analyzer = SpeechAnalyzer(modules: [m])
        let gather = Task { () -> Heard in
            var words: Words = [], sure: [Double] = []
            func take(_ text: AttributedString, _ range: CMTimeRange) {
                for run in text.runs {
                    let t = String(text[run.range].characters); if t.isEmpty { continue }
                    if let c = run[AttributeScopes.SpeechAttributes.ConfidenceAttribute.self] { sure.append(Double(c)) }
                    let r = run[AttributeScopes.SpeechAttributes.TimeRangeAttribute.self] ?? range
                    words.append((t, r.start.seconds.isFinite ? r.start.seconds : 0, r.duration.seconds.isFinite ? max(0, r.duration.seconds) : 0))
                }
            }
            if let t = m as? SpeechTranscriber { for try await r in t.results where r.isFinal { take(r.text, r.range) } }
            else if let t = m as? DictationTranscriber { for try await r in t.results where r.isFinal { take(r.text, r.range) } }
            return Heard(words: words, sure: sure.isEmpty ? (words.isEmpty ? 0 : 0.5) : sure.reduce(0, +) / Double(sure.count))
        }
        return try await withTaskCancellationHandler {
          do {
            try await analyzer.start(inputSequence: stream)
            let chunk = Int(rate)
            var k = 0, frames: Int64 = 0
            while k < s.count {
                if let b = buffer(Array(s[k..<min(s.count, k + chunk)]), rate: rate, into: f) {
                    input.yield(AnalyzerInput(buffer: b, bufferStartTime: CMTime(value: frames, timescale: CMTimeScale(f.sampleRate)))); frames += Int64(b.frameLength)
                }
                k += chunk
            }
            input.finish()
            try await analyzer.finalizeAndFinishThroughEndOfInput()
            return try await gather.value
          } catch { input.finish(); gather.cancel(); await analyzer.cancelAndFinishNow(); throw error }
        } onCancel: { input.finish(); gather.cancel(); Task { await analyzer.cancelAndFinishNow() } }
    }

    static func buffer(_ s: [Float], rate: Double, into f: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard !s.isEmpty, rate > 0, [.pcmFormatFloat32, .pcmFormatInt16, .pcmFormatInt32].contains(f.commonFormat) else { return nil }
        let n = max(1, Int((Double(s.count) * f.sampleRate / rate).rounded()))
        guard let b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: AVAudioFrameCount(n)) else { return nil }
        b.frameLength = AVAudioFrameCount(n)
        let step = rate / f.sampleRate, last = s.count - 1, chans = Int(f.channelCount), mixed = f.isInterleaved
        for i in 0..<n {
            let x = Double(i) * step, k = min(Int(x), last), w = Float(x - Double(k)), v = max(-1, min(1, s[k] + (s[min(k + 1, last)] - s[k]) * w))
            for c in 0..<chans {
                let (row, col) = mixed ? (0, i * chans + c) : (c, i)
                switch f.commonFormat {
                case .pcmFormatFloat32: b.floatChannelData?[row][col] = v
                case .pcmFormatInt16: b.int16ChannelData?[row][col] = Int16(v * 32767)
                default: b.int32ChannelData?[row][col] = Int32(Double(v) * 2_147_483_647)
                }
            }
        }
        return b
    }

    /// Which language a few seconds of sound is in, heard both ways at once.
    static func guess(_ s: [Float], rate: Double, among: [TalkLanguage], fallback: TalkLanguage) async -> TalkLanguage {
        guard among.count > 1 else { return among.first ?? fallback }
        let heard = await withTaskGroup(of: (TalkLanguage, Heard)?.self) { g in
            for l in among { g.addTask { (try? await hear(s, rate: rate, in: l)).map { (l, $0) } } }
            var out: [TalkLanguage: (words: Int, sure: Double)] = [:]
            for await r in g { if let r { out[r.0] = (TalkTrack.phrases(r.1.words).map { $0.text.split(separator: " ").count }.reduce(0, +), r.1.sure) } }
            return out
        }
        return TalkTrack.likelier(heard, fallback: fallback)
    }
}

/// Reads a video's sound ahead of the picture, so its translation is ready when it is said.
final class SoundAhead: @unchecked Sendable {
    static let rate = 16_000.0
    private let reader: AVAssetReader, out: AVAssetReaderAudioMixOutput
    let start: Double
    private(set) var at: Double
    private var rest: [Float] = []

    init(_ asset: AVAsset, from: Double) async throws {
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard !tracks.isEmpty else { throw Listener.Problem.silent }
        reader = try AVAssetReader(asset: asset)
        out = AVAssetReaderAudioMixOutput(audioTracks: [tracks[0]], audioSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: Self.rate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
        out.alwaysCopiesSampleData = false
        guard reader.canAdd(out) else { throw Listener.Problem.unheard }
        reader.add(out)
        start = max(0, from); at = start
        reader.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600), duration: .positiveInfinity)
        // Past the end there is nothing to read, which isn't a failure: going back starts it again.
        if let d = try? await asset.load(.duration), d.isNumeric, d.seconds > 0, start >= d.seconds - 0.05 { return }
        guard reader.startReading() else { throw reader.error ?? Listener.Problem.unheard }
    }
    /// The next `seconds` of sound; less at the end, nothing after it. Call off the main thread.
    func next(_ seconds: Double) -> [Float] {
        let want = Int(seconds * Self.rate)
        var got = rest; rest = []
        while got.count < want, reader.status == .reading, let b = out.copyNextSampleBuffer() {
            guard let d = CMSampleBufferGetDataBuffer(b) else { continue }
            let n = CMBlockBufferGetDataLength(d) / 4; guard n > 0 else { continue }
            var part = [Float](repeating: 0, count: n)
            _ = part.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(d, atOffset: 0, dataLength: n * 4, destination: $0.baseAddress!) }
            got.append(contentsOf: part)
        }
        if got.count > want { rest = Array(got[want...]); got.removeSubrange(want...) }
        at += Double(got.count) / Self.rate
        return got
    }
    /// Only once no read is under way.
    func stop() { if reader.status == .reading { reader.cancelReading() } }
    var broke: Bool { reader.status == .failed }
    deinit { if reader.status == .reading { reader.cancelReading() } }
}
