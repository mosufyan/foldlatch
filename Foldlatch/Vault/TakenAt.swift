import AVFoundation
import CryptoKit
import ImageIO
import UniformTypeIdentifiers

/// Finds out whether a picture, film or sound says where it was made, and takes that out of a copy without recompressing it.
/// Every copy is read again afterwards: some kinds of file look as if they were cleaned and weren't.
enum TakenAt {
    enum Found: Sendable { case no, yes, unknown }

    // MARK: Pictures

    /// Written names of places, beside the exact spot.
    private static let names: Set<String> = ["City", "Country", "CountryName", "CountryCode", "State", "ProvinceState", "Location", "Sublocation", "SubLocation", "LocationCreated", "LocationShown"]
    /// How the same details look inside a file, for parts the system's reader passes over.
    private static let marks = ["GPSLatitude", "GPSLongitude", "GPSCoordinates", "GPSPosition", "LocationCreated", "LocationShown", "location.ISO6709"].map { Data($0.utf8) }
    static func marked(_ d: Data) -> Bool { marks.contains { d.range(of: $0) != nil } }

    static func look(_ d: Data) -> Found {
        if marked(d) || jpegRest(d).map(telling) == true { return .yes }
        // The moving half of some phones' photos, kept inside the picture. It can hold a place of its own.
        if d.count > 12, d[d.startIndex + 4..<d.startIndex + 8] == Data("ftyp".utf8), d.range(of: Data("mpvd".utf8)) != nil { return .yes }
        guard let s = source(d), CGImageSourceGetCount(s) > 0, CGImageSourceCopyPropertiesAtIndex(s, 0, nil) != nil else { return .unknown }
        for n in 0..<CGImageSourceGetCount(s) {
            if (CGImageSourceCopyPropertiesAtIndex(s, n, nil) as? [CFString: Any])?[kCGImagePropertyGPSDictionary] != nil { return .yes }
            if let m = CGImageSourceCopyMetadataAtIndex(s, n, nil), !places(m).isEmpty { return .yes }
        }
        return .no
    }
    /// The same picture without its place. Nil if it can't be taken out for certain.
    static func clean(_ d: Data) -> Data? {
        guard let first = source(d), let kind = CGImageSourceGetType(first), CGImageSourceGetCount(first) == 1 else { return nil }
        // In a TIFF the old details stay behind in the file, out of sight, so only kinds that are written afresh are cleaned.
        guard let t = UTType(kind as String), [.jpeg, .heic, .heif, .png].contains(t) else { return nil }
        // PNG keeps them in parts of their own, which the system leaves behind even when it says it removed them.
        guard let body = t == .png ? pngBare(d) : jpegWhole(d), let s = source(body) else { return nil }
        let keep = CGImageSourceCopyMetadataAtIndex(first, 0, nil).flatMap(CGImageMetadataCreateMutableCopy) ?? CGImageMetadataCreateMutable(), out = NSMutableData()
        for p in places(keep) { CGImageMetadataRemoveTagWithPath(keep, nil, p as CFString) }
        guard let to = CGImageDestinationCreateWithData(out, kind, 1, nil),
              CGImageDestinationCopyImageSource(to, s, [kCGImageDestinationMetadata: keep, kCGImageDestinationMergeMetadata: false, kCGImageMetadataShouldExcludeGPS: true] as CFDictionary, nil) else { return nil }
        let made = out as Data
        guard look(made) == .no, turn(made) == turn(d) else { return nil }
        return made
    }
    private static func source(_ d: Data) -> CGImageSource? { CGImageSourceCreateWithData(d as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) }
    private static func turn(_ d: Data) -> Int { source(d).flatMap { (CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any])?[kCGImagePropertyOrientation] as? Int } ?? 1 }
    private static func places(_ m: CGImageMetadata) -> [String] {
        var out: [String] = []
        CGImageMetadataEnumerateTagsUsingBlock(m, nil, nil) { p, _ in
            let name = (p as String).split(separator: ":").last.map(String.init) ?? ""; if name.hasPrefix("GPS") || names.contains(name) { out.append(p as String) }; return true
        }
        return out
    }
    /// What follows the end of a JPEG: a picture for bright screens, or the moving half of some phones' photos. Nil if nothing does.
    private static func jpegRest(_ d: Data) -> Data? { jpegEnd(d).flatMap { $0 < d.endIndex ? d[$0...] : nil } }
    private static func telling(_ rest: Data) -> Bool { rest.range(of: Data("Exif\0\0".utf8)) != nil || rest.range(of: Data("ftyp".utf8)) != nil || marked(rest) }
    private static func jpegWhole(_ d: Data) -> Data { guard let e = jpegEnd(d), e < d.endIndex, telling(d[e...]) else { return d }; return Data(d[..<e]) }
    private static func jpegEnd(_ d: Data) -> Data.Index? {
        guard d.count > 4, d[d.startIndex] == 0xFF, d[d.startIndex + 1] == 0xD8 else { return nil }
        return d.withUnsafeBytes { (b: UnsafeRawBufferPointer) -> Data.Index? in
            var i = 2, scan = false
            while i + 1 < b.count {
                guard b[i] == 0xFF else { if scan { i += 1; continue }; return nil }
                switch b[i + 1] {
                case 0xFF: i += 1
                case 0x00 where scan, 0x01, 0xD0...0xD7: i += 2
                case 0xD9: return d.startIndex + i + 2
                case let m:
                    guard i + 3 < b.count else { return nil }
                    scan = m == 0xDA; i += 2 + (Int(b[i + 2]) << 8 | Int(b[i + 3]))
                }
            }
            return nil
        }
    }
    /// A PNG without its text and camera parts. The picture itself isn't touched.
    private static func pngBare(_ d: Data) -> Data? {
        let d = Data(d), drop: Set<Data> = Set(["eXIf", "iTXt", "tEXt", "zTXt"].map { Data($0.utf8) }); var out = Data(d.prefix(8)), i = 8
        while i + 12 <= d.count {
            let n = d[i..<i + 4].reduce(0) { $0 << 8 | Int($1) }, end = i + 12 + n; guard end <= d.count else { return nil }
            let kind = Data(d[i + 4..<i + 8]); if !drop.contains(kind) { out += d[i..<end] }
            i = end; if kind == Data("IEND".utf8) { return out }
        }
        return nil
    }

    // MARK: Film and sound

    static func look(_ a: AVAsset) async -> Found {
        guard let tracks = try? await a.load(.tracks), !tracks.isEmpty, let forms = try? await a.load(.availableMetadataFormats) else { return .unknown }
        for f in forms { guard let m = try? await a.loadMetadata(for: f) else { return .unknown }; if m.contains(where: tells) { return .yes } }
        for t in tracks {
            guard let m = try? await t.load(.metadata), let kinds = try? await t.load(.formatDescriptions) else { return .unknown }
            if m.contains(where: tells) { return .yes }
            switch t.mediaType {
            case .video, .audio, .auxiliaryPicture, .timecode, .depthData: break
            // An iPhone names what each of these holds. Anything else, such as a drone's captions, may be a trail of places.
            case .metadata: for k in kinds { guard k.mediaSubType == .boxed, let ids = CMMetadataFormatDescriptionGetIdentifiers(k) as? [String], !ids.contains(where: names(place:)) else { return .yes } }
            default: return .yes
            }
        }
        return .no
    }
    private static func tells(_ i: AVMetadataItem) -> Bool { i.commonKey == .commonKeyLocation || (i.identifier?.rawValue).map(names(place:)) == true || (i.key as? String).map(names(place:)) == true }
    private static func names(place s: String) -> Bool { let s = s.lowercased(); return ["location", "gps", "xyz", "loci", "latitude", "longitude"].contains { s.contains($0) } }
    /// Copies the picture and the sound as they are and leaves everything else the file held behind.
    static func clean(_ from: URL, to: URL, type: AVFileType) async -> Bool {
        do {
            let a = AVURLAsset(url: from), film = AVMutableComposition(), all = try await a.load(.tracks).filter { $0.mediaType == .video || $0.mediaType == .audio }
            for t in all {
                guard let k = film.addMutableTrack(withMediaType: t.mediaType, preferredTrackID: kCMPersistentTrackID_Invalid) else { return false }
                let r = try await t.load(.timeRange); try k.insertTimeRange(r, of: t, at: r.start); k.preferredTransform = try await t.load(.preferredTransform)
            }
            guard !all.isEmpty, let e = AVAssetExportSession(asset: film, presetName: AVAssetExportPresetPassthrough), e.supportedFileTypes.contains(type) else { return false }
            e.metadata = []; e.metadataItemFilter = .forSharing(); try await e.export(to: to, as: type)
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: to.path)
            let made = AVURLAsset(url: to), was = try await a.load(.duration).seconds, now = try await made.load(.duration).seconds
            let found = await look(made), count = try await made.load(.tracks).count
            return found == .no && count == all.count && abs(was - now) < 1
        } catch { return false }
    }
}

/// A place that couldn't be taken out, so nothing was sent.
struct PlaceKept: LocalizedError {
    let name: String
    /// Whether the file could be read at all.
    let known: Bool
    var shared = false
    var errorDescription: String? {
        let why = known ? "“\(name)” says where it was taken, and that can’t be removed from this kind of file." : "Foldlatch can’t check whether “\(name)” says where it was taken."
        return why + (shared ? " It wasn’t shared." : " Nothing was sent.")
    }
}

extension VaultStore {
    /// Whether a copy of this could give away where it was taken.
    func looksPlaced(_ i: VaultItem) async -> TakenAt.Found {
        if i.kind == .photo { guard let d = try? await data(i) else { return .unknown }; return await MediaTools.work { TakenAt.look(d) } }
        guard i.kind == .video || i.isVoice else { return .no }
        guard let r = try? files.reader(i.blobID) else { return .unknown }
        // Read straight from the vault, without a playable copy.
        let ends = await MediaTools.work { [0, max(0, r.length - (2 << 20))].contains { TakenAt.marked((try? r.read(offset: $0, count: 2 << 20)) ?? Data()) } }
        if ends { return .yes }
        let p = VaultPlayer(reader: r, type: i.utType); guard let a = p.player.currentItem?.asset else { return .unknown }
        let found = await TakenAt.look(a); withExtendedLifetime(p) {}
        // A sound file iOS can't read has nowhere it's known to keep a place. A film might.
        return found == .unknown && i.isVoice ? .no : found
    }
    /// A sealed copy without the place, for sending, or nil if there's nothing to take out. The vault's own copy isn't changed.
    /// The caller owns `dir` and deletes it.
    func withoutPlace(_ i: VaultItem, in dir: URL) async throws -> (reader: BlobReader, digest: Data)? {
        let found = await looksPlaced(i); if found == .no { return nil }
        guard found == .yes else { throw PlaceKept(name: i.filename, known: false) }
        let id = UUID(), key = SymmetricKey(size: .bits256), sealed = dir.appending(path: id.uuidString)
        if i.kind == .photo {
            let d = try await data(i)
            guard let made = try await MediaTools.work({ () throws -> Data? in guard let c = TakenAt.clean(d) else { return nil }; return try BlobCipher.encrypt(c, to: sealed, id: id, key: key) }) else { throw PlaceKept(name: i.filename, known: true) }
            return (try BlobReader(url: sealed, id: id, key: key), made)
        }
        let ext = i.utType.preferredFilenameExtension ?? "mov", plain = dir.appending(path: "\(id.uuidString)-in.\(ext)"), clean = dir.appending(path: "\(id.uuidString)-out.\(ext)")
        defer { for u in [plain, clean] { try? FileManager.default.removeItem(at: u) } }
        try await open(i, into: plain)
        guard await TakenAt.clean(plain, to: clean, type: AVFileType(rawValue: i.utType.identifier)) else { throw PlaceKept(name: i.filename, known: true) }
        let made = try await MediaTools.work { try BlobCipher.encrypt(from: clean, to: sealed, id: id, key: key) }
        return (try BlobReader(url: sealed, id: id, key: key), made)
    }
    /// A folder only this app can open, and only while the phone is unlocked.
    static func privateFolder() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete]); return d
    }
}
