import AVFoundation
import Foundation

/// The sound of a streamed video as its page receives it, kept in memory so it can be heard ahead of the picture.
final class StreamSound: @unchecked Sendable {
    struct Piece: Sendable { let start: Double; let data: Data }
    private struct Part { let start: Double; var samples: [Float]; var end: Double { start + Double(samples.count) / SoundAhead.rate } }
    private let lock = NSLock()
    private var queue: [UInt8] = []
    private var head: Data?, scale = 0.0, track = 0
    private var building: Data?, last: Data?
    private static func onlyType(_ d: Data) -> Bool { d.count >= 8 && d.subdata(in: 4..<8) == Data("ftyp".utf8) && u32([UInt8](d.prefix(4)), 0) == UInt32(d.count) }
    private var ready: [Piece] = []
    private var parts: [Part] = []

    /// Fed the bytes a page gave its stream, in any split.
    func feed(_ d: Data, track t: Int, offset: Double = 0) {
        lock.withLock {
            if t != track { track = t; queue = []; head = nil; building = nil; ready = []; parts = []; scale = 0 }
            queue.append(contentsOf: d)
            var at = 0
            while queue.count - at >= 8 {
                let n = Int(Self.u32(queue, at)), kind = String(decoding: queue[at + 4..<at + 8], as: UTF8.self)
                guard n >= 8, n <= 8 << 20 else { at = queue.count; building = nil; break }
                guard queue.count - at >= n else { break }
                let box = Data(queue[at..<at + n]); at += n
                switch kind {
                case "ftyp": head = box; building = nil
                case "moov":
                    let all = (head.map { $0.count < 4096 && Self.onlyType($0) ? $0 : Data() } ?? Data()) + box
                    guard !Self.locked(box), let s = Self.timescale(box), s > 0 else { head = nil; scale = 0; continue }
                    if let old = last, old != all { ready = []; parts = [] }
                    head = all; last = all; scale = s
                case "moof": building = box
                case "mdat":
                    if let h = head, scale > 0, let m = building, let s = Self.decodeTime(m) {
                        ready.append(Piece(start: Double(s) / scale + offset, data: h + m + box))
                    }
                    building = nil
                default: break
                }
            }
            queue.removeFirst(at)
            if ready.count > 24 { ready.removeFirst(ready.count - 24) }
        }
    }
    func clear() { lock.withLock { queue = []; head = nil; last = nil; building = nil; ready = []; parts = []; scale = 0; track = 0 } }
    func forgetDecoded() { lock.withLock { parts = [] } }
    /// Starts over at a fresh beginning, keeping what was already decoded.
    func cut() { lock.withLock { queue = []; building = nil } }

    var waiting: Bool { lock.withLock { !ready.isEmpty } }
    /// Decodes what has arrived, nearest the moment playing first.
    func decode(around now: Double) async {
        while let p: Piece = lock.withLock({
            ready.removeAll { $0.start < now - 25 }
            ready.sort { abs($0.start - now) < abs($1.start - now) }
            return ready.isEmpty ? nil : ready.removeFirst()
        }) {
            if lock.withLock({ parts.contains { abs($0.start - p.start) < 0.05 } }) { continue }
            guard let x = await Self.samples(p), !x.isEmpty else { continue }
            lock.withLock {
                parts.removeAll { $0.end < now - 15 || $0.start > now + 180 }
                parts.append(Part(start: p.start, samples: x)); parts.sort { $0.start < $1.start }
            }
        }
    }
    /// How far unbroken sound reaches on from `t`.
    func reach(from t: Double) -> Double {
        lock.withLock {
            var end = t, found = false
            for p in parts where p.end > end {
                if p.start > end + 0.15 { break }
                end = max(end, p.end); found = true
            }
            return found ? end : t
        }
    }
    func take(from t: Double, seconds: Double) -> [Float] {
        lock.withLock {
            let r = SoundAhead.rate, want = Int(seconds * r)
            var out = [Float](repeating: 0, count: max(0, want)), last = 0
            for p in parts where p.end > t && p.start < t + seconds {
                let o = Int(((p.start - t) * r).rounded())
                let a = max(0, o), b = min(want, o + p.samples.count)
                guard b > a else { continue }
                out.replaceSubrange(a..<b, with: p.samples[(a - o)..<(b - o)]); last = max(last, b)
            }
            return Array(out[..<last])
        }
    }

    private static func u32(_ b: [UInt8], _ i: Int) -> UInt32 { UInt32(b[i]) << 24 | UInt32(b[i + 1]) << 16 | UInt32(b[i + 2]) << 8 | UInt32(b[i + 3]) }
    /// Walks the boxes inside a box, depth first through the containers.
    private static func find(_ path: [String], in b: [UInt8], from: Int, to: Int) -> Range<Int>? {
        var i = from
        while i + 8 <= to {
            let n = Int(u32(b, i)); guard n >= 8, i + n <= to else { return nil }
            if String(decoding: b[i + 4..<i + 8], as: UTF8.self) == path[0] {
                return path.count == 1 ? (i + 8..<i + n) : find(Array(path.dropFirst()), in: b, from: i + 8, to: i + n)
            }
            i += n
        }
        return nil
    }
    static func timescale(_ moov: Data) -> Double? {
        let b = [UInt8](moov)
        guard let r = find(["mdia", "mdhd"], in: b, from: Self.trakStart(b) ?? b.count, to: b.count), r.count >= 16 else { return nil }
        let i = r.lowerBound
        if b[i] == 1 { return r.count >= 24 ? Double(u32(b, i + 20)) : nil }
        return Double(u32(b, i + 12))
    }
    private static func trakStart(_ b: [UInt8]) -> Int? { find(["trak"], in: b, from: 8, to: b.count)?.lowerBound }
    static func decodeTime(_ moof: Data) -> UInt64? {
        let b = [UInt8](moof)
        guard let r = find(["traf", "tfdt"], in: b, from: 8, to: b.count), r.count >= 8 else { return nil }
        let i = r.lowerBound
        if b[i] == 1 { return r.count >= 12 ? UInt64(u32(b, i + 4)) << 32 | UInt64(u32(b, i + 8)) : nil }
        return UInt64(u32(b, i + 4))
    }
    /// Protected sound is left alone.
    static func locked(_ moov: Data) -> Bool { [MoovMark.enca, MoovMark.sinf, MoovMark.pssh].contains { moov.range(of: $0) != nil } }
    private enum MoovMark { static let enca = Data("enca".utf8), sinf = Data("sinf".utf8), pssh = Data("pssh".utf8) }

    /// Decodes one stretch in memory.
    static func samples(_ p: Piece) async -> [Float]? {
        let src = Memory(p.data), a = AVURLAsset(url: URL(string: "foldlatch-stream://sound/\(UUID().uuidString).mp4")!)
        a.resourceLoader.setDelegate(src, queue: src.q)
        guard let tracks = try? await a.loadTracks(withMediaType: .audio), let t = tracks.first else { return nil }
        let out: [Float] = await withCheckedContinuation { c in
            worker.async {
                guard let r = try? AVAssetReader(asset: a) else { return c.resume(returning: []) }
                let o = AVAssetReaderAudioMixOutput(audioTracks: [t], audioSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: SoundAhead.rate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
                guard r.canAdd(o) else { return c.resume(returning: []) }
                r.add(o)
                r.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: 60, preferredTimescale: 600))
                guard r.startReading() else { return c.resume(returning: []) }
                var got: [Float] = []
                while let b = o.copyNextSampleBuffer(), got.count < 60 * 16_000 {
                    guard let d = CMSampleBufferGetDataBuffer(b) else { continue }
                    let n = CMBlockBufferGetDataLength(d) / 4; guard n > 0 else { continue }
                    var part = [Float](repeating: 0, count: n)
                    _ = part.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(d, atOffset: 0, dataLength: n * 4, destination: $0.baseAddress!) }
                    got.append(contentsOf: part)
                }
                if r.status == .reading { r.cancelReading() }
                c.resume(returning: got)
            }
        }
        withExtendedLifetime(src) {}
        return out
    }
    private static let worker = DispatchQueue(label: "browser.stream.sound", qos: .userInitiated)

    private final class Memory: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
        let d: Data, q = DispatchQueue(label: "browser.stream.memory")
        init(_ d: Data) { self.d = Data(d) }
        func resourceLoader(_ l: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource r: AVAssetResourceLoadingRequest) -> Bool {
            if let i = r.contentInformationRequest { i.contentType = AVFileType.mp4.rawValue; i.contentLength = Int64(d.count); i.isByteRangeAccessSupported = true }
            if let w = r.dataRequest {
                let s = Int(w.currentOffset), e = w.requestsAllDataToEndOfResource ? d.count : min(d.count, Int(w.requestedOffset) + w.requestedLength)
                if s >= 0, e > s { w.respond(with: d.subdata(in: s..<e)) }
            }
            r.finishLoading(); return true
        }
    }
}
