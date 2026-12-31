import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import UIKit
import UniformTypeIdentifiers
import Vision

/// A short film made of the vault's own photos and videos: one after another, or side by side on a moving sheet.
struct Clip: Equatable, Sendable {
    enum Change: String, CaseIterable, Identifiable, Sendable { case soft, slide, cut; var id: Self { self }; var title: String { switch self { case .soft: "Fade"; case .slide: "Slide"; case .cut: "Cut" } } }
    struct Piece: Equatable, Sendable, Identifiable {
        var id = UUID()
        /// Which of the chosen items this is.
        var item: Int
        var film = false
        /// How long the whole video is. Nothing for a photo.
        var whole = 0.0
        var start = 0.0
        var end = 3.0
        var sound = false
        var volume = 1.0
        var span: Double { max(0.1, end - start) }
    }
    static let longest = 60.0, longestGIF = 6.0, shortest = 0.5
    var pieces: [Piece] = []
    /// Set for a moving collage. Its frames follow the items' order.
    var sheet: Collage?
    var shape = Collage.Shape.story
    var change = Change.soft
    var drift = true
    var title = ""
    /// How loud an added voice or sound is.
    var extra = 1.0

    /// Neighbours share this much time while one gives way to the other.
    var blend: Double { sheet != nil || change == .cut || pieces.count < 2 ? 0 : min(0.6, (pieces.map(\.span).min() ?? 0) / 2) }
    var starts: [Double] { var t = 0.0; return pieces.map { p in defer { t += p.span - blend }; return sheet == nil ? t : 0 } }
    var total: Double {
        if sheet != nil { return pieces.filter(\.film).map(\.span).max() ?? 6 }
        return pieces.isEmpty ? 0 : pieces.reduce(0) { $0 + $1.span } - blend * Double(pieces.count - 1)
    }
    var fits: Bool { total <= Self.longest + 0.01 }
    /// Shortens the longest parts first until the clip is no longer than a minute.
    mutating func fit(_ limit: Double = Clip.longest) {
        guard total > limit else { return }
        if sheet != nil { for k in pieces.indices { pieces[k].end = min(pieces[k].end, pieces[k].start + limit) }; return }
        let spans = pieces.map(\.span); var lo = Self.shortest, hi = max(Self.shortest, spans.max() ?? 0)
        func capped(_ c: Double) -> Clip { var x = self; for k in x.pieces.indices { x.pieces[k].end = x.pieces[k].start + min(spans[k], c) }; return x }
        for _ in 0..<40 { let m = (lo + hi) / 2; if capped(m).total <= limit { lo = m } else { hi = m } }
        self = capped(lo)
    }
    /// The picture's size, by its shorter side. Video needs even numbers.
    func size(_ short: CGFloat = 1080) -> CGSize {
        let r = sheet?.shape.ratio ?? shape.ratio; func even(_ v: CGFloat) -> CGFloat { (v / 2).rounded() * 2 }
        return r >= 1 ? CGSize(width: even(short * r), height: even(short)) : CGSize(width: even(short), height: even(short / r))
    }
}

/// Lets a screen stop work that is already running.
final class Halt: @unchecked Sendable { private let lock = NSLock(); private var on = false; func now() { lock.withLock { on = true } }; var isOn: Bool { lock.withLock { on } } }

enum ClipSource: Sendable { case photo(@Sendable () -> CGImage?), film(URL) }

/// Draws any moment of a clip. The same code draws the preview, the video and the GIF.
final class ClipPainter {
    let clip: Clip, size: CGSize, starts: [Double], total: Double
    private var base: CIImage, cells: [Int: CGRect] = [:], title: CIImage?, band: CIImage?, soft: CIImage?
    private var kept: [Int: CIImage] = [:], focus: [Int: CGPoint] = [:]
    init(_ c: Clip, _ s: CGSize) {
        clip = c; size = s; starts = c.starts; total = c.total; let full = CGRect(origin: .zero, size: s)
        base = CIImage(color: CIColor(color: UIColor(hex: c.sheet?.paper ?? 0x111111))).cropped(to: full)
        if let sheet = c.sheet { cells = sheet.cells(s); if !sheet.caption.isEmpty { let b = sheet.band(s); band = Self.words(Collage.words(sheet.caption, b, dark: sheet.isLight), s, y: s.height - b / 2, shade: false); base = band!.composited(over: base) } }
        else if !c.title.isEmpty { title = Self.words(Collage.words(c.title, min(s.width, s.height) * 0.2, dark: false), s, y: s.height * 0.82, shade: true) }
    }
    private static func words(_ t: NSAttributedString, _ s: CGSize, y: CGFloat, shade: Bool) -> CIImage {
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = false; f.preferredRange = .standard
        let i = UIGraphicsImageRenderer(size: s, format: f).image { c in
            let z = t.size(), k = min(1, s.width * 0.88 / max(z.width, 1)), g = c.cgContext; g.translateBy(x: s.width / 2, y: y); g.scaleBy(x: k, y: k); if shade { g.setShadow(offset: .zero, blur: z.height * 0.35, color: UIColor.black.withAlphaComponent(0.75).cgColor) }
            t.draw(at: CGPoint(x: -z.width / 2, y: -z.height / 2)) }
        return i.cgImage.map { CIImage(cgImage: $0) } ?? CIImage.empty()
    }
    private func ease(_ x: Double) -> Double { let v = min(1, max(0, x)); return v * v * (3 - 2 * v) }
    /// The pieces on screen at a moment, and how far into each it is.
    func active(_ t: Double) -> [(Int, Double)] {
        if clip.sheet != nil { return clip.pieces.indices.map { k in (k, clip.pieces[k].film ? t.truncatingRemainder(dividingBy: clip.pieces[k].span) : t) } }
        let on = clip.pieces.indices.filter { t >= starts[$0] - 1e-6 && t < starts[$0] + clip.pieces[$0].span - 1e-6 }.map { ($0, t - starts[$0]) }
        return on.isEmpty ? (clip.pieces.indices.last.map { [($0, clip.pieces[$0].span - 0.001)] } ?? []) : on
    }
    /// `image` gives a piece's own picture, the right way up, with its corner at zero.
    func frame(_ t: Double, image: (Int, Double) -> CIImage?) -> CIImage? {
        let full = CGRect(origin: .zero, size: size); var out = base; let on = active(t)
        if let sheet = clip.sheet {
            if sheet.soft {
                if soft == nil { guard let s = backdrop(sheet, on, image) else { return nil }; soft = band?.composited(over: s) ?? s }
                out = soft ?? out
            }
            for (k, c) in cells.sorted(by: { $0.key < $1.key }) {
                let n = sheet.order[k]; guard let which = clip.pieces.firstIndex(where: { $0.item == n }), let i = image(which, on[which].1), i.extent.width > 0 else { return nil }; var f = sheet.frames[n]; if clip.drift, !clip.pieces[which].film { f.zoom = max(1, f.zoom) * (1 + 0.07 * (0.5 - 0.5 * cos(t / max(total, 0.1) * 2 * .pi))) }
                let r = Collage.place(i.extent.size, in: c, f), box = CGRect(x: c.minX, y: size.height - c.maxY, width: c.width, height: c.height)
                let p = i.transformed(by: CGAffineTransform(scaleX: r.width / i.extent.width, y: r.height / i.extent.height).concatenating(.init(translationX: r.minX, y: size.height - r.maxY))).cropped(to: box), round = sheet.radius(c)
                if round > 0.5 { let m = CIFilter.roundedRectangleGenerator(); m.extent = box; m.radius = Float(round); m.color = .white; let b = CIFilter.blendWithMask(); b.inputImage = p; b.backgroundImage = out; b.maskImage = m.outputImage; out = (b.outputImage ?? out).cropped(to: full) } else { out = p.composited(over: out) }
            }
            return out.cropped(to: full)
        }
        kept = kept.filter { k, _ in on.contains { $0.0 == k } }
        for (n, (k, at)) in on.enumerated() {
            let p = clip.pieces[k]; guard let i = picture(k, at, image) else { return nil }
            let far = at / p.span, z = clip.drift && !p.film ? 1 + 0.08 * (k % 2 == 0 ? far : 1 - far) : 1
            // The zoom closes in on what the eye goes to first, found on the phone; the middle when nothing stands out.
            let f = focus[k] ?? CGPoint(x: size.width / 2, y: size.height / 2)
            let q = z == 1 ? i : i.transformed(by: CGAffineTransform(translationX: -f.x, y: -f.y).concatenating(.init(scaleX: z, y: z)).concatenating(.init(translationX: f.x, y: f.y))).cropped(to: full)
            if n == 0 { out = q.composited(over: out); continue }
            let a = ease(at / max(clip.blend, 0.001))
            if clip.change == .slide { let x = (size.width * (1 - a)).rounded(); out = q.transformed(by: .init(translationX: x, y: 0)).composited(over: out.transformed(by: .init(translationX: x - size.width, y: 0)).composited(over: base)).cropped(to: full) }
            else { let d = CIFilter.dissolveTransition(); d.inputImage = out; d.targetImage = q; d.time = Float(a); out = (d.outputImage ?? q).cropped(to: full) }
        }
        if let title { let a = min(ease(t / 0.4), ease((3.2 - t) / 0.6)); if a > 0 { let m = CIFilter.colorMatrix(); m.inputImage = title; m.aVector = CIVector(x: 0, y: 0, z: 0, w: a); out = (m.outputImage ?? title).composited(over: out) } }
        return out.cropped(to: full)
    }
    /// The first piece, soft and dimmed, behind the others, as the still collage has it. Drawn once: a video gives its opening picture.
    private func backdrop(_ sheet: Collage, _ on: [(Int, Double)], _ image: (Int, Double) -> CIImage?) -> CIImage? {
        guard let n = sheet.order.first, let which = clip.pieces.firstIndex(where: { $0.item == n }), let i = image(which, on[which].1), i.extent.width > 0 else { return nil }
        let k = min(1, 160 / max(i.extent.width, i.extent.height)), s = i.transformed(by: .init(scaleX: k, y: k)), r = s.extent.integral
        guard let p = PhotoRenderer.context.createCGImage(s.clampedToExtent().cropped(to: r), from: r, format: .RGBA8, colorSpace: PhotoRenderer.wide), let b = Collage.backdrop(p, size) else { return nil }
        let full = CGRect(origin: .zero, size: size), big = CIImage(cgImage: b).clampedToExtent().transformed(by: .init(scaleX: size.width / CGFloat(b.width), y: size.height / CGFloat(b.height))).cropped(to: full)
        guard let done = PhotoRenderer.context.createCGImage(big, from: full, format: .RGBA8, colorSpace: PhotoRenderer.wide) else { return nil }; return CIImage(cgImage: done)
    }
    /// Fills the screen when that loses little. Otherwise the whole picture shows, on a soft copy of itself.
    private func picture(_ k: Int, _ at: Double, _ image: (Int, Double) -> CIImage?) -> CIImage? {
        if let i = kept[k] { return i }; guard let i = image(k, at), i.extent.width > 0, i.extent.height > 0 else { return nil }
        let full = CGRect(origin: .zero, size: size), e = i.extent, x = size.width / e.width, y = size.height / e.height
        func put(_ i: CIImage, _ s: CGFloat) -> CIImage { let e = i.extent; return i.transformed(by: CGAffineTransform(scaleX: s, y: s).concatenating(.init(translationX: (size.width - e.width * s) / 2, y: (size.height - e.height * s) / 2))) }
        var o: CIImage
        if min(x, y) / max(x, y) > 0.72 { o = put(i, max(x, y)).cropped(to: full) } else {
            let s = 64 / max(e.width, e.height), small = i.transformed(by: .init(scaleX: s, y: s)), tidy = small.cropped(to: small.extent.integral.insetBy(dx: 1, dy: 1)), n = tidy.transformed(by: .init(translationX: -tidy.extent.minX, y: -tidy.extent.minY))
            let b = n.clampedToExtent().applyingGaussianBlur(sigma: 3).cropped(to: n.extent); o = put(b, max(size.width / n.extent.width, size.height / n.extent.height)).cropped(to: full)
            let d = CIFilter.exposureAdjust(); d.inputImage = o; d.ev = -0.9; o = put(i, min(x, y)).composited(over: d.outputImage ?? o).cropped(to: full)
        }
        // A photo is laid out once and then only moved.
        if !clip.pieces[k].film, let c = PhotoRenderer.context.createCGImage(o, from: full, format: .RGBA8, colorSpace: PhotoRenderer.wide) {
            o = CIImage(cgImage: c); kept[k] = o
            if clip.drift, let f = Self.focus(c) { focus[k] = CGPoint(x: f.x * size.width, y: f.y * size.height) }
        }
        return o
    }
}

extension ClipPainter {
    /// Where the eye goes first in a picture, from 0 to 1 with the origin at the bottom left, kept a little in from the edges so the zoom stays smooth.
    static func focus(_ i: CGImage) -> CGPoint? {
        let c = CIImage(cgImage: i), k = min(1, 512 / CGFloat(max(i.width, i.height)))
        let q = VNGenerateAttentionBasedSaliencyImageRequest(); try? VNImageRequestHandler(ciImage: c.transformed(by: .init(scaleX: k, y: k))).perform([q])
        guard let b = (q.results?.first?.salientObjects ?? []).max(by: { $0.confidence * Float($0.boundingBox.width * $0.boundingBox.height) < $1.confidence * Float($1.boundingBox.width * $1.boundingBox.height) })?.boundingBox, b.width < 0.95 || b.height < 0.95 else { return nil }
        return CGPoint(x: min(0.8, max(0.2, b.midX)), y: min(0.8, max(0.2, b.midY)))
    }
}

/// Reads one video's pictures in order, and starts over when asked for an earlier moment.
final class ClipFilm {
    let asset: AVURLAsset
    private let track: AVAssetTrack, turn: CGAffineTransform, start: Double, end: Double
    private var reader: AVAssetReader?, output: AVAssetReaderTrackOutput?, now: CIImage?, next: (Double, CIImage)?, at = -1.0
    init(_ u: URL, start: Double, end: Double) async throws {
        asset = AVURLAsset(url: u); guard let t = try await asset.loadTracks(withMediaType: .video).first else { throw VaultError.unsupported }
        track = t; turn = try await t.load(.preferredTransform); self.start = start; self.end = end
    }
    private func open() throws {
        reader?.cancelReading(); let r = try AVAssetReader(asset: asset); r.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 6000), end: CMTime(seconds: end, preferredTimescale: 6000))
        let o = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelBufferMetalCompatibilityKey as String: true]); o.alwaysCopiesSampleData = false
        guard r.canAdd(o) else { throw VaultError.unsupported }; r.add(o); guard r.startReading() else { throw r.error ?? VaultError.damaged }; reader = r; output = o; now = nil; next = nil
    }
    private func pull() -> (Double, CIImage)? {
        while let s = output?.copyNextSampleBuffer() {
            guard let b = CMSampleBufferGetImageBuffer(s) else { continue }
            let up = CGAffineTransform(scaleX: 1, y: -1), i = CIImage(cvPixelBuffer: b).transformed(by: up.concatenating(turn).concatenating(up)), e = i.extent
            return (CMSampleBufferGetPresentationTimeStamp(s).seconds - start, i.transformed(by: .init(translationX: -e.minX, y: -e.minY)))
        }
        return nil
    }
    func picture(_ t: Double) throws -> CIImage {
        if reader == nil || t < at - 1e-6 { try open() }; at = t
        if now == nil { guard let f = pull() else { throw reader?.error ?? VaultError.damaged }; now = f.1; next = pull() }
        while let n = next, n.0 <= t + 1e-4 { now = n.1; next = pull() }
        if reader?.status == .failed { throw reader?.error ?? VaultError.damaged }
        return now!
    }
    func close() { reader?.cancelReading(); reader = nil; now = nil; next = nil }
}

enum ClipWork {
    /// Hands out each piece's picture for the painter.
    private final class Stock {
        let films: [Int: ClipFilm], clip: Clip, sources: [ClipSource]; var photos: [Int: CIImage] = [:], failure: Error?
        init(_ c: Clip, _ s: [ClipSource]) async throws { clip = c; sources = s; var f: [Int: ClipFilm] = [:]; for (k, p) in c.pieces.enumerated() { if case .film(let u) = s[p.item] { f[k] = try await ClipFilm(u, start: p.start, end: p.end) } }; films = f }
        func image(_ k: Int, _ t: Double) -> CIImage? {
            if let f = films[k] { do { return try f.picture(t) } catch { failure = error; return nil } }
            if let i = photos[k] { return i }; guard case .photo(let get) = sources[clip.pieces[k].item], let c = get() else { failure = VaultError.unsupported; return nil }
            // On a moving sheet every photo shows all the time. In a story, the painter keeps the one it needs.
            let i = CIImage(cgImage: c); if clip.sheet != nil { photos[k] = i }; return i
        }
        func close() { films.values.forEach { $0.close() } }
    }
    private struct Box<T>: @unchecked Sendable { let it: T }

    /// Writes the clip as a video. The file holds only the new pictures and sound, and nothing the originals knew about where or when.
    static func film(_ clip: Clip, _ sources: [ClipSource], sound: URL? = nil, to: URL, short: CGFloat = 1080, halt: Halt = .init(), progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        guard !clip.pieces.isEmpty, clip.fits, clip.pieces.allSatisfy({ sources.indices.contains($0.item) }) else { throw VaultError.unsupported }
        let stock = Box(it: try await Stock(clip, sources)), size = clip.size(short), total = clip.total, mix = Box(it: try await mixed(clip, stock.it.films.mapValues(\.asset), sound))
        let w = try AVAssetWriter(outputURL: to, fileType: .mp4); w.shouldOptimizeForNetworkUse = true; w.metadata = []
        let v = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: Int(size.width * size.height * 4), AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel, AVVideoMaxKeyFrameIntervalDurationKey: 2]])
        let p = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: v, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: Int(size.width), kCVPixelBufferHeightKey as String: Int(size.height), kCVPixelBufferMetalCompatibilityKey as String: true])
        v.expectsMediaDataInRealTime = false; w.add(v); var a: AVAssetWriterInput?
        if mix.it != nil { let i = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 160_000]); i.expectsMediaDataInRealTime = false; w.add(i); a = i }
        let kit = Box(it: (w, v, p, a))
        do {
            try await MediaTools.work { try write(clip, size, total, stock.it, kit.it, mix.it, halt, progress) }
            stock.it.close(); await w.finishWriting(); guard w.status == .completed else { throw w.error ?? VaultError.damaged }
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: to.path); progress(1)
        } catch { stock.it.close(); mix.it?.0.cancelReading(); if w.status == .writing { w.cancelWriting() }; try? FileManager.default.removeItem(at: to); throw error }
    }
    private static func write(_ clip: Clip, _ size: CGSize, _ total: Double, _ stock: Stock, _ kit: (AVAssetWriter, AVAssetWriterInput, AVAssetWriterInputPixelBufferAdaptor, AVAssetWriterInput?), _ mix: (AVAssetReader, AVAssetReaderAudioMixOutput)?, _ halt: Halt, _ progress: (Double) -> Void) throws {
        let (w, v, p, a) = kit, painter = ClipPainter(clip, size), count = max(1, Int((total * 30).rounded())), space = CGColorSpace(name: CGColorSpace.itur_709)!, box = CGRect(origin: .zero, size: size)
        guard w.startWriting() else { throw w.error ?? VaultError.damaged }; w.startSession(atSourceTime: .zero); if let m = mix, !m.0.startReading() { throw m.0.error ?? VaultError.damaged }
        var loud = mix != nil
        func pour() throws -> Bool { guard loud, let a, let m = mix, a.isReadyForMoreMediaData else { return false }; if let s = m.1.copyNextSampleBuffer() { guard a.append(s) else { throw w.error ?? VaultError.damaged }; return true }; if m.0.status == .failed { throw m.0.error ?? VaultError.damaged }; loud = false; a.markAsFinished(); return false }
        func check() throws { if halt.isOn { throw CancellationError() }; if w.status != .writing { throw w.error ?? VaultError.damaged } }
        for n in 0..<count {
            while !v.isReadyForMoreMediaData { try check(); if try !pour() { usleep(1500) } }
            try check(); _ = try pour()
            try autoreleasepool {
                var b: CVPixelBuffer?; guard let pool = p.pixelBufferPool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &b) == kCVReturnSuccess, let b else { throw VaultError.damaged }
                guard let i = painter.frame(Double(n) / 30, image: stock.image) else { throw stock.failure ?? VaultError.unsupported }
                PhotoRenderer.context.render(i, to: b, bounds: box, colorSpace: space); guard p.append(b, withPresentationTime: CMTime(value: Int64(n), timescale: 30)) else { throw w.error ?? VaultError.damaged }
            }
            if n % 6 == 0 { progress(Double(n) / Double(count)) }
        }
        v.markAsFinished(); while loud { try check(); if try !pour(), loud { usleep(1500) } }
        w.endSession(atSourceTime: CMTime(value: Int64(count), timescale: 30))
    }
    /// Every sound in its place, faded at the joins.
    private static func mixed(_ clip: Clip, _ films: [Int: AVURLAsset], _ sound: URL?) async throws -> (AVAssetReader, AVAssetReaderAudioMixOutput)? {
        let c = AVMutableComposition(), total = clip.total, starts = clip.starts; var rules: [AVMutableAudioMixInputParameters] = []; func time(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 44100) }
        func put(_ asset: AVURLAsset, from: Double, to: Double, at: Double, volume: Double, fade: Double) async throws {
            guard volume > 0.001, let s = try await asset.loadTracks(withMediaType: .audio).first else { return }; let had = try await s.load(.timeRange), r = CMTimeRange(start: time(from), end: time(to)).intersection(had); guard r.duration > .zero, let t = c.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { return }
            try t.insertTimeRange(r, of: s, at: time(at) + r.start - time(from)); let m = AVMutableAudioMixInputParameters(track: t), end = at + to - from, f = max(0.03, min(fade, (to - from) / 2))
            m.setVolumeRamp(fromStartVolume: 0, toEndVolume: Float(volume), timeRange: CMTimeRange(start: time(at), duration: time(f))); m.setVolumeRamp(fromStartVolume: Float(volume), toEndVolume: 0, timeRange: CMTimeRange(start: time(end - f), duration: time(f))); rules.append(m)
        }
        for (k, p) in clip.pieces.enumerated() where p.sound { if let f = films[k] { try await put(f, from: p.start, to: min(p.end, p.start + total), at: starts[k], volume: p.volume, fade: clip.blend) } }
        if let sound { let f = AVURLAsset(url: sound, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true]), d = try await f.load(.duration).seconds; try await put(f, from: 0, to: min(d, total), at: 0, volume: clip.extra, fade: d > total ? 0.8 : 0.03) }
        let tracks = try await c.loadTracks(withMediaType: .audio); guard !tracks.isEmpty else { return nil }
        let r = try AVAssetReader(asset: c), o = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
        let m = AVMutableAudioMix(); m.inputParameters = rules; o.audioMix = m; guard r.canAdd(o) else { throw VaultError.unsupported }; r.add(o); r.timeRange = CMTimeRange(start: .zero, duration: time(total)); return (r, o)
    }
    /// A looping picture, made in memory. No sound, and no more than six seconds.
    static func gif(_ clip: Clip, _ sources: [ClipSource], long: CGFloat = 480, halt: Halt = .init(), progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> Data {
        guard !clip.pieces.isEmpty, clip.pieces.allSatisfy({ sources.indices.contains($0.item) }) else { throw VaultError.unsupported }
        let stock = Box(it: try await Stock(clip, sources)); defer { stock.it.close() }; let r = clip.size(1000), size = clip.size(long * min(r.width, r.height) / max(r.width, r.height)), rate = 12.5, count = max(1, Int(min(clip.total, Clip.longestGIF) * rate))
        return try await MediaTools.work {
            let d = NSMutableData(), painter = ClipPainter(clip, size); guard let g = CGImageDestinationCreateWithData(d, UTType.gif.identifier as CFString, count, nil) else { throw VaultError.unsupported }
            CGImageDestinationSetProperties(g, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
            for n in 0..<count {
                if halt.isOn { throw CancellationError() }
                try autoreleasepool {
                    guard let i = painter.frame(Double(n) / rate, image: stock.it.image), let c = PhotoRenderer.context.createCGImage(i, from: CGRect(origin: .zero, size: size), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!) else { throw stock.it.failure ?? VaultError.unsupported }
                    CGImageDestinationAddImage(g, c, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1 / rate, kCGImagePropertyGIFUnclampedDelayTime: 1 / rate]] as CFDictionary)
                }
                progress(Double(n + 1) / Double(count))
            }
            guard CGImageDestinationFinalize(g) else { throw VaultError.damaged }; return d as Data
        }
    }
}
