import AVFoundation
import Foundation

/// The sound of a streamed video as its page receives it, kept in memory so it can be heard ahead of the picture.
final class StreamSound: @unchecked Sendable {
    struct Piece: Sendable { let id: Int, start, scale: Double; let head, moof, mdat: Data; var size: Int { moof.count + mdat.count } }
    private struct Part { let id: Int, start: Double; var samples: [Float]; var end: Double { start + Double(samples.count) / SoundAhead.rate } }
    private let lock = NSLock()
    private var queue: [UInt8] = []
    private var head: Data?, scale = 0.0, track = 0
    private var building: Data?, last: Data?
    private static func onlyType(_ d: Data) -> Bool { d.count >= 8 && d.subdata(in: 4..<8) == Data("ftyp".utf8) && u32([UInt8](d.prefix(4)), 0) == UInt32(d.count) }
    /// Every piece of the last while, still compressed, in order. Going back, or adding a voice to subtitles, works from these.
    private var kept: [Piece] = [], count = 0, size = 0
    /// Pieces that gave nothing, or no background, so they aren't tried for ever.
    private var mute: Set<Int> = [], bare: Set<Int> = []
    /// Goes up whenever everything is thrown away, so work begun before that is dropped.
    private var era = 0
    private func empty() { era += 1; kept = []; size = 0; mute = []; bare = []; parts = []; backs = [] }
    /// Pages choose these sizes, so what is held is capped both ways.
    private func hold(_ p: Piece) {
        // The same moment again: the very same sound is known already, anything else takes its place.
        if let i = kept.firstIndex(where: { abs($0.start - p.start) < 0.02 }) {
            let old = kept[i]; if old.mdat == p.mdat, old.head == p.head { return }
            kept.remove(at: i); size -= old.size; mute.remove(old.id); bare.remove(old.id); parts.removeAll { $0.id == old.id }; backs.removeAll { $0.id == old.id }
        }
        kept.insert(p, at: kept.firstIndex { $0.start > p.start } ?? kept.count); size += p.size
        while size > 24 << 20 || kept.count > 1500, let i = kept.indices.min(by: { kept[$0].id < kept[$1].id }) { let old = kept.remove(at: i); size -= old.size; mute.remove(old.id); bare.remove(old.id) }
    }
    private var parts: [Part] = []

    /// Fed the bytes a page gave its stream, in any split.
    func feed(_ d: Data, track t: Int, offset: Double = 0) {
        lock.withLock {
            if t != track { track = t; queue = []; head = nil; building = nil; empty(); scale = 0 }
            queue.append(contentsOf: d)
            var at = 0
            while queue.count - at >= 8 {
                let n = Int(Self.u32(queue, at)), kind = String(decoding: queue[at + 4..<at + 8], as: UTF8.self)
                guard n >= 8, n <= 4 << 20 else { at = queue.count; building = nil; break }
                guard queue.count - at >= n else { break }
                let box = Data(queue[at..<at + n]); at += n
                switch kind {
                case "ftyp": head = box; building = nil
                case "moov":
                    let all = (head.map { $0.count < 4096 && Self.onlyType($0) ? $0 : Data() } ?? Data()) + box
                    guard !Self.locked(box), let s = Self.timescale(box), s > 0 else { head = nil; scale = 0; continue }
                    if let old = last, old != all { empty() }
                    head = all; last = all; scale = s
                case "moof": building = box
                case "mdat":
                    if let h = head, scale > 0, let m = building, let s = Self.decodeTime(m) {
                        count += 1; hold(Piece(id: count, start: Double(s) / scale + offset, scale: scale, head: h, moof: m, mdat: box))
                    }
                    building = nil
                default: break
                }
            }
            queue.removeFirst(at)
        }
    }
    func clear() { lock.withLock { queue = []; head = nil; last = nil; building = nil; empty(); scale = 0; track = 0 } }
    func forgetDecoded() { lock.withLock { era += 1; parts = []; backs = []; mute = []; bare = [] } }
    /// Starts over at a fresh beginning, keeping what was already decoded.
    func cut() { lock.withLock { queue = []; building = nil } }

    var waiting: Bool { lock.withLock { !kept.isEmpty } }
    /// Decodes what has arrived, in the order it will be heard. With `apart`, the sound without its voices is kept too.
    /// `moved` ends it early once the picture is somewhere else.
    func decode(around now: Double, apart: Bool = false, moved: @Sendable (Double) async -> Bool = { _ in false }) async {
        var ahead = true
        while !Task.isCancelled, await !moved(now), let (p, before, age): (Piece, Piece?, Int) = lock.withLock({
            let heard = Set(parts.map(\.id)), music = Set(backs.map(\.id))
            func due(_ i: Int, _ here: Int) -> Bool {
                let p = kept[i]; guard p.start > now - 25, p.start < now + Self.far, !mute.contains(p.id) else { return false }
                // Music is only made for what is still to come, in order, so that it runs on without a seam.
                return !heard.contains(p.id) || (apart && i >= here && !music.contains(p.id) && !bare.contains(p.id))
            }
            // What is on now comes first, then what follows, then what has just been.
            let here = kept.lastIndex { $0.start <= now } ?? 0
            guard let i = kept.indices.first(where: { $0 >= here && due($0, here) }) ?? kept.indices.last(where: { $0 < here && due($0, here) }) else { return nil }
            ahead = i >= here; return (kept[i], i > 0 ? kept[i - 1] : nil, era)
        }) {
            // Compressed sound leans on what came just before it, so the piece before is decoded again in front of it.
            let joined = before.flatMap { b in p.start - b.start < 15 && b.head == p.head ? b : nil }
            let got = await Self.sound(p, after: joined)
            if Task.isCancelled { return }
            guard let x = got, !x.left.isEmpty else { lock.withLock { if age == era { _ = mute.insert(p.id) } }; continue }
            let from = p.start + x.late, low = Self.lower(x), back = apart && ahead ? split(x, at: from, p.id) : nil
            lock.withLock {
                guard age == era else { return }
                // Anything still worth decoding begins after now - 25, so nothing is dropped only to be decoded again.
                parts.removeAll { $0.id == p.id || $0.end < now - 26 || $0.start > now + 180 }
                parts.append(Part(id: p.id, start: from, samples: low)); parts.sort { $0.start < $1.start }
                // Only a page that piles pieces on top of each other gets this far. What is dropped isn't decoded again.
                var long = parts.reduce(0) { $0 + $1.end - $1.start }; while long > 400, let q = parts.first { long -= q.end - q.start; mute.insert(q.id); parts.removeFirst() }
                backs.removeAll { $0.end < now - 26 || $0.start > now + 180 }
                if let back, !back.left.isEmpty { backs.removeAll { $0.id == p.id || abs($0.start - back.start) < 0.02 }; backs.append(back); backs.sort { $0.start < $1.start } } else if apart, ahead { bare.insert(p.id) }
                var full = backs.reduce(0) { $0 + $1.end - $1.start }; while full > 240, let q = backs.first { full -= q.end - q.start; bare.insert(q.id); backs.removeFirst() }
            }
        }
    }

    // MARK: Music and everything else, without the voices

    static let full = 48_000.0
    /// Kept as 16-bit: a minute of it is about 11 MB, and no more than this many seconds ahead are worked out.
    private static let far = 60.0
    private struct Back { let id: Int, start: Double; let left: [Int16], right: [Int16]; var end: Double { start + Double(left.count) / StreamSound.full } }
    /// `late` is how much was missing at the front.
    struct Stereo: Sendable { var left: [Float], right: [Float]; var late = 0.0 }
    private var backs: [Back] = []
    /// One stretch goes through at a time. A decoder that was told to stop may still be inside when the next one begins.
    private let splitting = NSLock()
    private var splitter: VoiceSplit?, upTo = -1.0, ends: (Float, Float) = (0, 0)
    private func split(_ x: Stereo, at start: Double, _ id: Int) -> Back? { splitting.withLock { apart(x, at: start, id) } }
    private func apart(_ x: Stereo, at start: Double, _ id: Int) -> Back? {
        if splitter == nil { splitter = VoiceSplit(rate: Self.full, channels: 2, most: 4096) }
        guard let s = splitter else { return nil }
        let joins = abs(start - upTo) < 0.05 && x.left.count > Int(0.1 * Self.full); if !joins { s.reset() }
        var l = x.left, r = x.right, start = start
        // Pieces can meet a few samples apart. They are joined exactly, so there is no tick and nothing drifts.
        if joins {
            let gap = Int(((start - upTo) * Self.full).rounded()); start = upTo
            if gap < 0 { l.removeFirst(-gap); r.removeFirst(-gap) } else if gap > 0 {
                func bridge(_ a: Float, _ b: Float) -> [Float] { (1...gap).map { a + (b - a) * Float($0) / Float(gap + 1) } }
                l = bridge(ends.0, l[0]) + l; r = bridge(ends.1, r[0]) + r
            }
        }
        upTo = start + Double(l.count) / Self.full; ends = (l[l.count - 1], r[r.count - 1]); let n = l.count
        let ok = l.withUnsafeMutableBufferPointer { a in r.withUnsafeMutableBufferPointer { b in
            var i = 0; while i < n { let k = min(4096, n - i), at = [a.baseAddress! + i, b.baseAddress! + i]; guard s.run(at, k, to: at) else { return false }; i += k }; return true
        } }
        guard ok else { return nil }
        // What comes out is a moment behind; after a jump that moment is empty and is left off.
        let skip = joins ? 0 : min(n, s.lag), at = start - Double(s.lag) / Self.full + Double(skip) / Self.full
        func small(_ v: [Float]) -> [Int16] { v[skip...].map { Int16(max(-1, min(1, $0)) * 32_767) } }
        return Back(id: id, start: at, left: small(l), right: small(r))
    }
    /// The background from `t` on, as far as it is unbroken; less than asked for, or nothing, when it isn't there.
    func background(from t: Double, seconds: Double) -> Stereo {
        lock.withLock {
            var out = Stereo(left: [], right: []); var at = t; let want = Int(seconds * Self.full)
            var before = backs.last { $0.end <= at }?.end ?? -.infinity
            for b in backs where b.end > at {
                // Where two stretches were worked out apart, a moment between them is missing. A breath of quiet beats the music stopping.
                if b.start > at + 0.01, b.start - before < 0.25, out.left.count < want { let n = min(want - out.left.count, Int((b.start - at) * Self.full)); out.left += [Float](repeating: 0, count: n); out.right += [Float](repeating: 0, count: n); at += Double(n) / Self.full; if out.left.count >= want { break } }
                before = b.end
                if b.start > at + 0.01 { break }
                let a = max(0, Int(((at - b.start) * Self.full).rounded())), n = min(want - out.left.count, b.left.count - a)
                guard n > 0 else { continue }
                for i in a..<a + n { out.left.append(Float(b.left[i]) / 32_767); out.right.append(Float(b.right[i]) / 32_767) }
                at = max(at, b.start) + Double(n) / Self.full; if out.left.count >= want { break }
            }
            return out
        }
    }
    private static func lower(_ x: Stereo) -> [Float] {
        let n = x.left.count / 3; var o = [Float](repeating: 0, count: n)
        for i in 0..<n { let k = i * 3; o[i] = (x.left[k] + x.left[k + 1] + x.left[k + 2] + x.right[k] + x.right[k + 1] + x.right[k + 2]) / 6 }
        return o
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

    /// Pieces say when in the video they belong. Decoded on their own they start from nothing, so that is written over.
    static func placed(_ moof: Data, at ticks: UInt64) -> Data? {
        var b = [UInt8](moof)
        guard let r = find(["traf", "tfdt"], in: b, from: 8, to: b.count), r.count >= 8 else { return nil }
        let i = r.lowerBound, wide = b[i] == 1; guard !wide || r.count >= 12, wide || ticks <= UInt64(UInt32.max) else { return nil }
        for k in 0..<(wide ? 8 : 4) { b[i + 4 + k] = UInt8(truncatingIfNeeded: ticks >> UInt64(((wide ? 8 : 4) - 1 - k) * 8)) }
        return Data(b)
    }
    /// Decodes one stretch in memory.
    static func sound(_ p: Piece, after b: Piece? = nil) async -> Stereo? {
        let gap = b.map { p.start - $0.start } ?? 0
        guard let own = placed(p.moof, at: UInt64((gap * p.scale).rounded())) else { return nil }
        var all = p.head; if let b { guard let first = placed(b.moof, at: 0) else { return nil }; all += first + b.mdat }; all += own + p.mdat
        let src = Memory(all), a = AVURLAsset(url: URL(string: "foldlatch-stream://sound/\(UUID().uuidString).mp4")!)
        a.resourceLoader.setDelegate(src, queue: src.q)
        guard let tracks = try? await a.loadTracks(withMediaType: .audio), let t = tracks.first else { return nil }
        // Files often leave out their first moment, the encoder's run-up. That shifts everything after it.
        let run = (try? await t.load(.segments).first?.timeMapping.source.start.seconds).flatMap { $0.isFinite ? min(max($0, 0), 0.2) : nil } ?? 0
        let out: Stereo = await withCheckedContinuation { c in
            worker.async {
                var got = Stereo(left: [], right: []); got.late = max(0, run - gap)
                guard let r = try? AVAssetReader(asset: a) else { return c.resume(returning: got) }
                let o = AVAssetReaderAudioMixOutput(audioTracks: [t], audioSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: full, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
                guard r.canAdd(o) else { return c.resume(returning: got) }
                r.add(o); guard r.startReading() else { return c.resume(returning: got) }
                var skip = Int((max(0, gap - run) * full).rounded())
                while got.left.count < Int(30 * full), let b = o.copyNextSampleBuffer() {
                    guard let d = CMSampleBufferGetDataBuffer(b) else { continue }
                    let n = CMBlockBufferGetDataLength(d) / 8; guard n > 0 else { continue }
                    var part = [Float](repeating: 0, count: n * 2)
                    _ = part.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(d, atOffset: 0, dataLength: n * 8, destination: $0.baseAddress!) }
                    let from = min(skip, n); skip -= from
                    for i in from..<n { got.left.append(part[i * 2]); got.right.append(part[i * 2 + 1]) }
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
