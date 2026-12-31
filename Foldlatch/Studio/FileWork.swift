import AVFoundation
import PDFKit
import UIKit
import UniformTypeIdentifiers

/// The jobs people upload private files to websites for. All of it happens here instead.
enum PDFWork {
    struct Page: Identifiable, Equatable, Sendable { var id = UUID(); var file: Int; var page: Int; var turns = 0; var covers: [CGRect] = []; var crop: CGRect? = nil; var marks: [Mark] = [] }
    enum Kind: String, CaseIterable, Identifiable, Sendable { case keep, small, flat; var id: Self { self }
        var title: String { switch self { case .keep: "Best quality"; case .small: "Smaller file"; case .flat: "Pictures only" } }
        var note: String { switch self { case .keep: "Text stays sharp and can be selected, except on pages you crop or hide something on."; case .small: "Good for forms that limit the file size. Text can’t be selected."; case .flat: "Removes every hidden layer: text, comments, form entries and links." } } }

    static func open(_ d: Data, password: String? = nil) -> PDFDocument? { guard let p = PDFDocument(data: d) else { return nil }; if p.isLocked { guard let password, p.unlock(withPassword: password) else { return nil } }; return p }
    static func isLocked(_ d: Data) -> Bool { PDFDocument(data: d)?.isLocked == true }
    static func image(_ p: PDFPage, side: CGFloat) -> CGImage? {
        let b = p.bounds(for: .cropBox), r = p.rotation % 180 == 0 ? b.size : CGSize(width: b.height, height: b.width); guard r.width > 0, r.height > 0 else { return nil }; let k = side / max(r.width, r.height)
        return p.thumbnail(of: CGSize(width: r.width * k, height: r.height * k), for: .cropBox).cgImage
    }
    static func pages(from photos: [Data]) -> [Data]? {
        var out: [Data] = []
        for d in photos {
            let ok: Bool = autoreleasepool { guard let i = PhotoRenderer(data: d)?.picture(.init(), max: 2400), let p = sheet(i, points: CGSize(width: 595, height: 842), quality: 0.85, fit: true) else { return false }; out.append(p); return true }; if !ok { return nil }
        }
        return out
    }
    /// One page that is only a picture.
    private static func sheet(_ i: CGImage, points: CGSize, quality: Double, fit: Bool) -> Data? {
        guard let j = MediaTools.encode(i, type: .jpeg, quality: quality), let u = UIImage(data: j) else { return nil }
        let wide = fit && i.width > i.height, s = wide ? CGSize(width: points.height, height: points.width) : points, k = min(s.width / CGFloat(i.width), s.height / CGFloat(i.height)), z = CGSize(width: CGFloat(i.width) * k, height: CGFloat(i.height) * k)
        return UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: s)).pdfData { c in c.beginPage(); u.draw(in: CGRect(x: (s.width - z.width) / 2, y: (s.height - z.height) / 2, width: z.width, height: z.height)) }
    }
    /// Pages with something hidden become pictures, so the words under a box don't exist in the new file.
    static func build(_ pages: [Page], _ files: [PDFDocument], _ kind: Kind) -> Data? {
        guard !pages.isEmpty else { return nil }; let out = PDFDocument()
        for p in pages {
            let ok: Bool = autoreleasepool {
                guard files.indices.contains(p.file), let copy = files[p.file].page(at: p.page)?.copy() as? PDFPage else { return false }
                copy.rotation = (copy.rotation + p.turns * 90) % 360
                if kind == .keep, p.covers.isEmpty { out.insert(copy, at: out.pageCount); return true }
                let b = copy.bounds(for: .cropBox), s = copy.rotation % 180 == 0 ? b.size : CGSize(width: b.height, height: b.width)
                guard let i = image(copy, side: kind == .small ? 1400 : 2600), let g = CGContext(data: nil, width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
                let w = CGFloat(i.width), h = CGFloat(i.height); g.setFillColor(UIColor.white.cgColor); g.fill(CGRect(x: 0, y: 0, width: w, height: h)); g.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h)); g.setFillColor(UIColor.black.cgColor)
                for c in p.covers { g.fill(CGRect(x: c.minX * w, y: (1 - c.maxY) * h, width: c.width * w, height: c.height * h).integral.insetBy(dx: -1, dy: -1)) }
                guard let f = g.makeImage(), let d = sheet(f, points: s, quality: kind == .small ? 0.55 : 0.88, fit: false), let q = PDFDocument(data: d)?.page(at: 0) else { return false }
                out.insert(q, at: out.pageCount); return true
            }
            if !ok { return nil }
        }
        out.documentAttributes = [:]; return out.dataRepresentation()
    }
}

enum VideoWork {
    struct Change: Equatable, Sendable {
        var start = 0.0, end = 0.0, silent = false, size = Size.same
        /// The photo editor's looks and light, applied to every frame.
        var grade = PhotoEdit()
        var frame = Frame.original, turns = 0, mirror = false, speed = 1.0
        /// Blurs every face the phone can find, frame by frame.
        var faces = false
        var words = "", style = Style.clean, place = Place.bottom
        /// Lines of speech shown as it's said, timed against the original video.
        var captions: [Captions.Line] = []
        var volume = 1.0, fadeIn = false, fadeOut = false
        /// Whether any frame needs drawing again, rather than copying as it is.
        /// A free crop over the turned picture, from its top left, each side from 0 to 1. Nil keeps the chosen shape around the middle.
        var box: CGRect? = nil
        var redraws: Bool { box != nil || grade != PhotoEdit() || frame != .original || turns % 4 != 0 || mirror || faces || !captions.isEmpty || !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
    enum Frame: String, CaseIterable, Identifiable, Sendable {
        case original, square, portrait, story, wide
        var id: Self { self }
        var title: String { switch self { case .original: "Original"; case .square: "Square"; case .portrait: "4:5"; case .story: "9:16"; case .wide: "16:9" } }
        var ratio: Double? { switch self { case .original: nil; case .square: 1; case .portrait: 0.8; case .story: 9.0 / 16; case .wide: 16.0 / 9 } }
    }
    enum Style: String, CaseIterable, Identifiable, Sendable { case clean, label, serif; var id: Self { self }; var title: String { rawValue.capitalized } }
    enum Place: String, CaseIterable, Identifiable, Sendable { case top, middle, bottom; var id: Self { self }; var title: String { rawValue.capitalized } }
    static let speeds = [0.25, 0.5, 1, 2, 4]
    enum Size: String, CaseIterable, Identifiable, Sendable { case same, medium, small; var id: Self { self }; var title: String { switch self { case .same: "Original"; case .medium: "720p"; case .small: "540p" } }
        var preset: String { switch self { case .same: AVAssetExportPresetHighestQuality; case .medium: AVAssetExportPreset1280x720; case .small: AVAssetExportPreset960x540 } } }
    /// Copies only the picture and the sound. Whatever else the file held, such as a trail of places, isn't carried over.
    static func export(_ from: URL, to: URL, _ c: Change, faces finder: @escaping @Sendable (CIImage) -> [CGRect] = VideoGrader.faces) async throws {
        let a = AVURLAsset(url: from), whole = try await a.load(.duration), film = AVMutableComposition(), start = CMTime(seconds: max(0, c.start), preferredTimescale: 600), end = c.end > 0 ? min(whole, CMTime(seconds: c.end, preferredTimescale: 600)) : whole
        guard end > start, let v = try await a.loadTracks(withMediaType: .video).first, let t = film.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw VaultError.unsupported }
        let r = CMTimeRange(start: start, end: end); try t.insertTimeRange(r, of: v, at: .zero); t.preferredTransform = try await v.load(.preferredTransform)
        if !c.silent, c.volume > 0 { for s in try await a.loadTracks(withMediaType: .audio) { let had = try await s.load(.timeRange), part = r.intersection(had); if part.duration > .zero { try film.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)?.insertTimeRange(part, of: s, at: part.start - r.start) } } }
        let speed = min(4, max(0.25, c.speed))
        if speed != 1 { for k in film.tracks { k.scaleTimeRange(CMTimeRange(start: .zero, duration: r.duration), toDuration: CMTimeMultiplyByFloat64(r.duration, multiplier: 1 / speed)) } }
        guard let e = AVAssetExportSession(asset: film, presetName: c.size.preset) else { throw VaultError.unsupported }
        // Slowed or sped-up voices keep their own pitch.
        e.audioTimePitchAlgorithm = .spectral
        if c.redraws { e.videoComposition = try await composition(film, VideoGrader(c, faces: finder, trimmed: true), c) }
        if let mix = await sound(film, c) { e.audioMix = mix }
        e.metadata = []; e.metadataItemFilter = .forSharing(); e.shouldOptimizeForNetworkUse = true; try await e.export(to: to, as: .mp4)
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: to.path)
    }
    /// Draws every frame through `g`, at the size the frame and turns call for.
    static func composition(_ asset: AVAsset, _ g: VideoGrader, _ c: Change, whole: Bool = false) async throws -> AVMutableVideoComposition {
        guard let v = try await asset.loadTracks(withMediaType: .video).first else { throw VaultError.unsupported }
        let n = try await v.load(.naturalSize), t = try await v.load(.preferredTransform), o = CGRect(origin: .zero, size: n).applying(t).size
        let comp = try await AVMutableVideoComposition.videoComposition(with: asset) { q in q.finish(with: g.frame(q.sourceImage, at: q.compositionTime.seconds), context: nil) }
        comp.renderSize = VideoGrader.size(CGSize(width: abs(o.width), height: abs(o.height)), c, whole: whole)
        // Say which colours the frames are in, taken from the original, so the preview shows what the saved copy will look like.
        let ext = (try? await v.load(.formatDescriptions))?.first.flatMap { CMFormatDescriptionGetExtensions($0) as? [CFString: Any] } ?? [:]
        comp.colorPrimaries = ext[kCVImageBufferColorPrimariesKey] as? String ?? AVVideoColorPrimaries_ITU_R_709_2
        comp.colorTransferFunction = ext[kCVImageBufferTransferFunctionKey] as? String ?? AVVideoTransferFunction_ITU_R_709_2
        comp.colorYCbCrMatrix = ext[kCVImageBufferYCbCrMatrixKey] as? String ?? AVVideoYCbCrMatrix_ITU_R_709_2
        return comp
    }
    /// Volume and gentle fades, one second long or a third of the video if that's shorter.
    static func sound(_ film: AVAsset, _ c: Change) async -> AVAudioMix? {
        guard !c.silent, c.volume > 0, c.volume != 1 || c.fadeIn || c.fadeOut, let tracks = try? await film.loadTracks(withMediaType: .audio), !tracks.isEmpty, let d = try? await film.load(.duration) else { return nil }
        let v = Float(min(1, max(0, c.volume))), fade = CMTimeMinimum(CMTime(seconds: 1, preferredTimescale: 600), CMTimeMultiplyByFloat64(d, multiplier: 1.0 / 3)), mix = AVMutableAudioMix()
        mix.inputParameters = tracks.map { k in
            let p = AVMutableAudioMixInputParameters(track: k); p.setVolume(v, at: .zero)
            if c.fadeIn { p.setVolumeRamp(fromStartVolume: 0, toEndVolume: v, timeRange: CMTimeRange(start: .zero, duration: fade)) }
            if c.fadeOut { p.setVolumeRamp(fromStartVolume: v, toEndVolume: 0, timeRange: CMTimeRange(start: d - fade, duration: fade)) }
            return p
        }
        return mix
    }
}

extension VaultStore {
    /// Runs `body` with a readable copy of a file, in a folder only this app can open while the phone is unlocked, and always deletes it.
    func withCopy<T: Sendable>(of i: VaultItem, _ body: @Sendable (URL, URL) async throws -> T) async throws -> T {
        guard !i.isRestricted else { throw VaultError.unsupported }; beginWork(); defer { endWork() }
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete]); defer { try? FileManager.default.removeItem(at: dir) }
        let u = dir.appending(path: "in.\(i.utType.preferredFilenameExtension ?? "mov")"); try await open(i, into: u); return try await body(u, dir)
    }
    /// Writes a readable copy. The caller owns it, keeps it in a protected folder and deletes it.
    func open(_ i: VaultItem, into u: URL) async throws {
        guard !i.isRestricted else { throw VaultError.unsupported }; beginWork(); defer { endWork() }; let files = files, id = i.blobID
        try await Task.detached(priority: .userInitiated) {
            let r = try files.reader(id); guard FileManager.default.createFile(atPath: u.path, contents: nil, attributes: [.protectionKey: FileProtectionType.complete]) else { throw VaultError.unsupported }
            let h = try FileHandle(forWritingTo: u); defer { try? h.close() }; var at = 0; while at < r.length { let d = try r.read(offset: at, count: min(4 << 20, r.length - at)); guard !d.isEmpty else { throw VaultError.damaged }; try h.write(contentsOf: d); at += d.count }
        }.value
    }
}
