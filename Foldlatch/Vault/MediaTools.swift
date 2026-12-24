import AVFoundation
import CoreGraphics
import ImageIO
import PDFKit
import UIKit
import UniformTypeIdentifiers
import Vision

struct MediaInfo: Sendable {
    var width: Int?, height: Int?, duration: Double?, createdAt: Date?
    /// Where it was taken, as latitude and longitude, if the photo says.
    var place: [Double]?
    var thumbnail: Data?, visualHash: UInt64?
    var labels: [String] = [], text: String?
}

/// Everything here runs on the device. Nothing is sent anywhere.
enum MediaTools {
    /// Image and Vision calls block their thread until the system decoder answers. Swift's shared workers are few (one per core),
    /// so a screen of thumbnails could occupy them all and freeze the app, unlocking included. This queue keeps that work apart.
    private static let queue: OperationQueue = { let q = OperationQueue(); q.maxConcurrentOperationCount = 3; q.qualityOfService = .userInitiated; return q }()
    static func work<T: Sendable>(_ body: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { c in queue.addOperation { c.resume(returning: autoreleasepool { body() }) } }
    }
    static func work<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { c in queue.addOperation { c.resume(with: Result { try autoreleasepool { try body() } }) } }
    }

    static func kind(of type: UTType) -> ItemKind { type.conforms(to: .image) ? .photo : type.conforms(to: .audiovisualContent) && !type.conforms(to: .audio) ? .video : .document }

    static func downsample(_ data: Data, max: Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return thumbnail(src, max: max)
    }
    private static func thumbnail(_ src: CGImageSource, max: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                     kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: max] as CFDictionary)
    }
    /// Pictures from someone else are opened only if they are of a kind Foldlatch itself sends. Rare formats are where attacks on image readers hide.
    static func isOrdinary(_ d: Data, most: Int = 60_000_000) -> Bool {
        guard let s = CGImageSourceCreateWithData(d as CFData, [kCGImageSourceShouldCache: false] as CFDictionary), let t = CGImageSourceGetType(s).flatMap({ UTType($0 as String) }), [.heic, .jpeg, .png].contains(t),
              let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any], let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int else { return false }
        return (1...16_000).contains(w) && (1...16_000).contains(h) && w * h <= most // a few bytes can claim to be a picture that fills all memory
    }
    static func imageType(_ d: Data) -> UTType? { CGImageSourceCreateWithData(d as CFData, nil).flatMap(CGImageSourceGetType).flatMap { UTType($0 as String) } }
    static func encode(_ image: CGImage, type: UTType = .heic, quality: Double) -> Data? {
        for t in [type, .jpeg] {
            let out = NSMutableData()
            guard let d = CGImageDestinationCreateWithData(out, t.identifier as CFString, 1, nil) else { continue }
            CGImageDestinationAddImage(d, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
            if CGImageDestinationFinalize(d) { return out as Data }
        }
        return nil
    }

    static func inspect(_ url: URL, kind: ItemKind, type: UTType) async -> MediaInfo {
        var info = MediaInfo(), preview: CGImage?
        switch kind {
        case .photo: (info, preview) = await work { CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary).map(photo) ?? (MediaInfo(), nil) }
        case .video:
            let asset = AVURLAsset(url: url)
            info.duration = try? await asset.load(.duration).seconds
            if let t = try? await asset.loadTracks(withMediaType: .video).first, let (s, m) = try? await t.load(.naturalSize, .preferredTransform) {
                let r = CGRect(origin: .zero, size: s).applying(m); info.width = Int(abs(r.width)); info.height = Int(abs(r.height))
            }
            if let c = try? await asset.load(.creationDate) { info.createdAt = try? await c.load(.dateValue) }
            let g = AVAssetImageGenerator(asset: asset); g.appliesPreferredTrackTransform = true; g.maximumSize = CGSize(width: 1600, height: 1600)
            preview = try? await g.image(at: CMTime(seconds: min(1, (info.duration ?? 0) / 2), preferredTimescale: 600)).image
        case .document: (info, preview) = await work { () -> (MediaInfo, CGImage?) in
            var info = MediaInfo(), preview: CGImage?
            if type.conforms(to: .pdf), let doc = PDFDocument(url: url) {
                preview = doc.page(at: 0)?.thumbnail(of: CGSize(width: 1200, height: 1200), for: .mediaBox).cgImage
                info.text = doc.string.map { String($0.prefix(20_000)) }
            } else if type.conforms(to: .text) { info.text = (try? String(contentsOf: url, encoding: .utf8)).map { String($0.prefix(20_000)) } }
            return (info, preview)
            }
        }
        return await finish(info, preview, kind)
    }
    /// For a picture made inside the app, which has never been a file.
    static func inspect(photo d: Data) async -> MediaInfo { let (i, p) = await work { CGImageSourceCreateWithData(d as CFData, nil).map(photo) ?? (MediaInfo(), nil) }; return await finish(i, p, .photo) }
    private static func finish(_ start: MediaInfo, _ preview: CGImage?, _ kind: ItemKind) async -> MediaInfo {
        guard let preview else { return start }
        return await work {
            var info = start
            if let small = resize(preview, max: 480) { info.thumbnail = encode(small, quality: 0.7) }
            if kind != .document { info.visualHash = differenceHash(preview) }
            let (labels, text) = analyse(preview)
            info.labels = kind == .document ? [] : labels
            if info.text?.isEmpty ?? true { info.text = text }
            return info
        }
    }

    /// When a picture was taken, from whichever of its date fields it has: the camera's first, then when it was saved.
    static func taken(_ p: [CFString: Any]?) -> Date? {
        let exif = p?[kCGImagePropertyExifDictionary] as? [CFString: Any], tiff = p?[kCGImagePropertyTIFFDictionary] as? [CFString: Any], png = p?[kCGImagePropertyPNGDictionary] as? [CFString: Any]
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = .current
        for s in [exif?[kCGImagePropertyExifDateTimeOriginal], exif?[kCGImagePropertyExifDateTimeDigitized], tiff?[kCGImagePropertyTIFFDateTime], png?[kCGImagePropertyPNGCreationTime]].compactMap({ $0 as? String }) {
            for form in ["yyyy:MM:dd HH:mm:ss", "yyyy-MM-dd'T'HH:mm:ssZ", "yyyy-MM-dd HH:mm:ss", "yyyy:MM:dd HH:mm:ssZ"] {
                f.dateFormat = form
                if let d = f.date(from: s.trimmingCharacters(in: .whitespaces)), d > Date(timeIntervalSince1970: 0), d < .now.addingTimeInterval(86_400) { return d }
            }
        }
        return nil
    }
    /// Reads only the header of a picture held in memory, for dating things added before dates were read this carefully.
    /// Where a picture was taken, from its own GPS details. Read on this phone, kept only in the encrypted index.
    static func place(_ p: [CFString: Any]?) -> [Double]? {
        guard let g = p?[kCGImagePropertyGPSDictionary] as? [CFString: Any], var lat = g[kCGImagePropertyGPSLatitude] as? Double, var lon = g[kCGImagePropertyGPSLongitude] as? Double else { return nil }
        if (g[kCGImagePropertyGPSLatitudeRef] as? String)?.uppercased() == "S" { lat = -abs(lat) }
        if (g[kCGImagePropertyGPSLongitudeRef] as? String)?.uppercased() == "W" { lon = -abs(lon) }
        guard abs(lat) <= 90, abs(lon) <= 180, lat != 0 || lon != 0 else { return nil }
        return [lat, lon]
    }
    static func place(in data: Data) -> [Double]? { CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary).flatMap { place(CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any]) } }
    static func taken(in data: Data) -> Date? { CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary).flatMap { taken(CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any]) } }
    private static func photo(_ src: CGImageSource) -> (MediaInfo, CGImage?) {
        var info = MediaInfo(); let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        info.width = p?[kCGImagePropertyPixelWidth] as? Int; info.height = p?[kCGImagePropertyPixelHeight] as? Int
        if let o = p?[kCGImagePropertyOrientation] as? Int, o >= 5 { swap(&info.width, &info.height) }
        info.createdAt = taken(p); info.place = place(p)
        return (info, thumbnail(src, max: 1600))
    }
    /// Things people usually want hidden before sharing: faces, codes, and writing. Parts of the picture from the top left.
    enum Private: String, CaseIterable, Sendable, Identifiable {
        case faces, places, background, codes, numbers, writing
        var id: Self { self }
        var title: String { switch self { case .faces: "Faces"; case .places: "Signs and plates"; case .background: "Blur the background"; case .codes: "QR and barcodes"; case .numbers: "Numbers, emails, links"; case .writing: "All writing" } }
        /// Covered with boxes; the background is blurred around the people instead.
        var boxes: Bool { self != .background }
    }
    /// Things in view that could tell a person, or an AI, where a picture was taken, even with the hidden place removed.
    struct Clue: Hashable, Sendable { enum Kind: Sendable { case street, plate, sign, scene }; let kind: Kind, text: String }
    static func clues(_ image: CGImage) -> [Clue] {
        let read = VNRecognizeTextRequest(), look = VNClassifyImageRequest(); read.recognitionLevel = .accurate; read.usesLanguageCorrection = false
        for q in [read, look] as [VNRequest] { try? VNImageRequestHandler(cgImage: image).perform([q]) }
        var out: [Clue] = []; for l in (read.results ?? []).compactMap({ $0.topCandidates(1).first }) where l.confidence >= 0.3 { if let c = clue(l.string), !out.contains(c) { out.append(c) } }
        let seen = (look.results ?? []).filter { $0.confidence > 0.35 }.map(\.identifier)
        for (words, name) in scenes where seen.contains(where: { s in words.contains(s) }) { out.append(.init(kind: .scene, text: name)) }
        return Array(out.prefix(12))
    }
    private static let scenes: [(Set<String>, String)] = [(["building", "house", "skyscraper", "cityscape", "street", "road", "bridge", "tower", "storefront", "castle", "church", "monument"], "Buildings or a street"), (["mountain", "beach", "coast", "shore", "waterfall", "volcano", "island", "cliff", "harbour", "harbor", "lighthouse"], "A landscape people could recognise"), (["window", "balcony"], "A view that may show what’s outside")]
    private static let streets: Set<String> = ["street", "st", "road", "rd", "avenue", "ave", "lane", "drive", "boulevard", "blvd", "square", "highway", "rue", "rua", "calle", "via", "avenida", "platz", "plaza", "praça", "chaussée", "marg", "nagar"]
    /// Writing that names a place: street names, number plates, and short signs such as a shop's name. Long sentences are left to "All writing".
    static func names(place s: String) -> Bool {
        guard let c = clue(s) else { return false }
        return c.kind != .sign || s.split(whereSeparator: \.isWhitespace).count <= 4
    }
    /// A scene someone could recognise: buildings, a street, a landmark or a well-known view.
    static func recognisable(_ labels: [String]) -> Bool { scenes.prefix(2).contains { words, _ in labels.contains { words.contains($0) } } }
    static func clue(_ s: String) -> Clue? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines); guard t.count >= 3, t.count <= 80 else { return nil }
        let w = t.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        if w.count > 1, w.contains(where: { streets.contains($0) || ($0.count > 7 && ($0.hasSuffix("straße") || $0.hasSuffix("strasse") || $0.hasSuffix("straat"))) }) { return .init(kind: .street, text: t) }
        let j = t.filter { $0.isLetter || $0.isNumber }, digits = j.filter(\.isNumber).count
        if (5...8).contains(j.count), digits >= 2, digits < j.count, t == t.uppercased(), w.count <= 3 { return .init(kind: .plate, text: t) }
        return j.count - digits >= 4 ? .init(kind: .sign, text: t) : nil
    }
    static func details(_ image: CGImage) -> [Private: [CGRect]] {
        let face = VNDetectFaceRectanglesRequest(), code = VNDetectBarcodesRequest(), read = VNRecognizeTextRequest(), people = VNDetectHumanRectanglesRequest(), look = VNClassifyImageRequest()
        read.recognitionLevel = .accurate; read.usesLanguageCorrection = false; people.upperBodyOnly = false
        for q in [face, code, read, people, look] as [VNRequest] { try? VNImageRequestHandler(cgImage: image).perform([q]) }
        func top(_ r: CGRect, _ x: CGFloat, _ y: CGFloat) -> CGRect { CGRect(x: r.minX, y: 1 - r.maxY, width: r.width, height: r.height).insetBy(dx: -r.width * x, dy: -r.height * y).intersection(CGRect(x: 0, y: 0, width: 1, height: 1)) }
        let lines = (read.results ?? []).compactMap { o in o.topCandidates(1).first.map { ($0.string, top(o.boundingBox, 0.03, 0.18)) } }
        let telling = lines.filter { $0.0.filter(\.isNumber).count >= 4 || $0.0.contains("@") || $0.0.lowercased().contains("www.") || $0.0.contains("://") }
        let bodies = (people.results ?? []).filter { $0.confidence > 0.5 }.map { top($0.boundingBox, 0, 0) }
        // Blurring around people only helps when there are people to keep, and something behind them that gives the place away.
        let scene = recognisable((look.results ?? []).filter { $0.confidence > 0.3 }.map(\.identifier))
        return [.faces: (face.results ?? []).map { top($0.boundingBox, 0.18, 0.25) }, .places: lines.filter { names(place: $0.0) }.map(\.1), .background: scene && !(bodies.isEmpty && (face.results ?? []).isEmpty) ? bodies : [], .codes: (code.results ?? []).map { top($0.boundingBox, 0.06, 0.06) }, .numbers: telling.map(\.1), .writing: lines.map(\.1)].filter { !$0.value.isEmpty }
    }

    static func resize(_ image: CGImage, max: Int) -> CGImage? {
        let s = min(1, Double(max) / Double(Swift.max(image.width, image.height)))
        return draw(image, Swift.max(1, Int(Double(image.width) * s)), Swift.max(1, Int(Double(image.height) * s)), CGColorSpace(name: CGColorSpace.sRGB)!, CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
    }
    private static func draw(_ image: CGImage, _ w: Int, _ h: Int, _ space: CGColorSpace, _ info: UInt32) -> CGContext? {
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info)
        c?.interpolationQuality = .high; c?.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h)); return c
    }
    /// 64-bit gradient hash: near-identical pictures differ in only a few bits.
    static func differenceHash(_ image: CGImage) -> UInt64? {
        guard let c = draw(image, 9, 8, CGColorSpaceCreateDeviceGray(), CGImageAlphaInfo.none.rawValue), let p = c.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        var h: UInt64 = 0
        for y in 0..<8 { for x in 0..<8 { h = (h << 1) | (p[y * c.bytesPerRow + x] > p[y * c.bytesPerRow + x + 1] ? 1 : 0) } }
        return h
    }
    private static func analyse(_ image: CGImage) -> ([String], String?) {
        let classify = VNClassifyImageRequest(), read = VNRecognizeTextRequest()
        read.recognitionLevel = .accurate
        let handler = VNImageRequestHandler(cgImage: image)
        try? handler.perform([classify]); try? handler.perform([read])
        let labels = (classify.results ?? []).filter { $0.confidence > 0.35 }.prefix(12).map { $0.identifier.replacingOccurrences(of: "_", with: " ") }
        let text = (read.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        return (Array(labels), text.isEmpty ? nil : String(text.prefix(20_000)))
    }
}
