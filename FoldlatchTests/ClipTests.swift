import AVFoundation
import CoreImage
import ImageIO
import XCTest
@testable import Foldlatch

/// Clips: what they show, how long they are, what they sound like, and what they never carry.
final class ClipTests: XCTestCase {
    func plain(_ c: UIColor, _ w: Int = 600, _ h: Int = 800) -> CGImage { let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true; f.preferredRange = .standard; return UIGraphicsImageRenderer(size: .init(width: w, height: h), format: f).image { x in c.setFill(); x.fill(.init(x: 0, y: 0, width: w, height: h)) }.cgImage! }
    func at(_ i: CGImage, _ x: Double, _ y: Double) -> [Int] { var p = [UInt8](repeating: 0, count: 4); let c = CGContext(data: &p, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!; c.interpolationQuality = .none; c.draw(i, in: CGRect(x: -(x * Double(i.width)).rounded(.down), y: -(Double(i.height) - 1 - (y * Double(i.height)).rounded(.down)), width: Double(i.width), height: Double(i.height))); return p.prefix(3).map(Int.init) }
    func isRed(_ c: [Int], line: UInt = #line) { XCTAssertTrue(c[0] > 190 && c[1] < 80 && c[2] < 80, "\(c) should be red", line: line) }
    func isBlue(_ c: [Int], line: UInt = #line) { XCTAssertTrue(c[2] > 190 && c[0] < 80 && c[1] < 80, "\(c) should be blue", line: line) }
    func still(_ u: URL, _ t: Double) async throws -> CGImage { let g = AVAssetImageGenerator(asset: AVURLAsset(url: u)); g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero; g.appliesPreferredTrackTransform = true; return try await g.image(at: CMTime(seconds: t, preferredTimescale: 600)).image }
    /// How loud a stretch of a file is.
    func loud(_ u: URL, _ a: Double, _ b: Double) async throws -> Double {
        let s = AVURLAsset(url: u); guard let t = try await s.loadTracks(withMediaType: .audio).first else { return 0 }; let r = try AVAssetReader(asset: s), o = AVAssetReaderTrackOutput(track: t, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false]); r.add(o); r.timeRange = CMTimeRange(start: CMTime(seconds: a, preferredTimescale: 600), end: CMTime(seconds: b, preferredTimescale: 600)); r.startReading(); var sum = 0.0, n = 0.0
        while let x = o.copyNextSampleBuffer() { let d = try XCTUnwrap(x.dataBuffer).dataBytes(); d.withUnsafeBytes { for v in $0.bindMemory(to: Int16.self) { sum += pow(Double(v) / 32768, 2); n += 1 } } }
        return n == 0 ? 0 : (sum / n).squareRoot()
    }
    func temp(_ e: String = "mp4") -> URL { URL.temporaryDirectory.appending(path: UUID().uuidString + "." + e) }

    func testTimesAddUpAndFitAMinute() {
        for _ in 0..<300 {
            var c = Clip(pieces: (0..<Int.random(in: 1...20)).map { k in Bool.random() ? .init(item: k, film: true, whole: 200, start: 5, end: 5 + .random(in: 0.5...190)) : .init(item: k, end: .random(in: 0.5...10)) }); c.change = Clip.Change.allCases.randomElement()!
            XCTAssertEqual(c.starts.count, c.pieces.count); XCTAssertEqual(c.starts.last! + c.pieces.last!.span, c.total, accuracy: 1e-6); let small = c.pieces.map(\.span); let before = c.total; c.fit(); XCTAssertTrue(c.fits); if before <= 60 { XCTAssertEqual(c.total, before, accuracy: 1e-9) } else { XCTAssertGreaterThan(c.total, 59.5) }
            for (p, s) in zip(c.pieces, small) { XCTAssertLessThanOrEqual(p.span, s + 1e-9); XCTAssertGreaterThanOrEqual(p.span, min(s, 0.5) - 1e-9) }
            let painter = ClipPainter(c, .init(width: 90, height: 160)); for _ in 0..<20 { let on = painter.active(.random(in: 0...c.total)); XCTAssertTrue((1...2).contains(on.count), "\(on.count)"); for (k, t) in on { XCTAssertTrue(t >= -1e-6 && t <= c.pieces[k].span + 1e-6) } }
        }
        for s in Collage.Shape.allCases { let z = Clip(shape: s).size(); XCTAssertEqual(Int(z.width) % 2, 0); XCTAssertEqual(Int(z.height) % 2, 0); XCTAssertEqual(min(z.width, z.height), 1080); XCTAssertEqual(z.width / z.height, s.ratio, accuracy: 0.003) }
    }
    @MainActor func testStoryWithPhotosVideoAndSound() async throws {
        let film = try await TestSupport.film(), out = temp(); defer { for u in [film, out] { try? FileManager.default.removeItem(at: u) } }; XCTAssertNotNil(try Data(contentsOf: film).range(of: Data("38.7223".utf8)))
        let red = plain(.red, 900, 1600), blue = plain(.blue, 900, 1600); var c = Clip(pieces: [.init(item: 0, end: 2), .init(item: 1, film: true, whole: 3, start: 1, end: 3, sound: true), .init(item: 2, end: 2)]); c.shape = .story; let half = c.blend
        try await ClipWork.film(c, [.photo { red }, .film(film), .photo { blue }], to: out, short: 360); let a = AVURLAsset(url: out), d = try await a.load(.duration).seconds; XCTAssertEqual(d, 6 - 2 * half, accuracy: 0.08)
        let v = try await a.loadTracks(withMediaType: .video), z = try await v[0].load(.naturalSize); XCTAssertEqual(z, CGSize(width: 360, height: 640)); let first = try await still(out, 0.5), mid = try await still(out, 2.4), last = try await still(out, d - 0.3)
        isRed(at(first, 0.5, 0.5)); isBlue(at(last, 0.5, 0.5)); let m = at(mid, 0.5, 0.05); XCTAssertTrue(m[1] > 150 && m[2] > 150, "the video's sky, the right way up: \(m)")
        let quiet = try await loud(out, 0.2, 1.0), tone = try await loud(out, 2.1, 2.7), end = try await loud(out, 3.9, 4.6); XCTAssertLessThan(quiet, 0.01); XCTAssertGreaterThan(tone, 0.1); XCTAssertLessThan(end, 0.01)
        let bytes = try Data(contentsOf: out); XCTAssertNil(bytes.range(of: Data("38.7223".utf8))); let meta = try await a.load(.metadata); XCTAssertNil(meta.first { $0.identifier?.rawValue.lowercased().contains("location") == true })
        c.pieces[1].volume = 0; try? FileManager.default.removeItem(at: out); try await ClipWork.film(c, [.photo { red }, .film(film), .photo { blue }], to: out, short: 240); let none = try await loud(out, 0, 4); XCTAssertLessThan(none, 0.001)
    }
    @MainActor func testMovingCollageLoopsAndKeepsItsPlaces() async throws {
        let film = try await TestSupport.film(320, 320, seconds: 1), long = try await TestSupport.film(320, 320, seconds: 3), out = temp(); defer { for u in [film, long, out] { try? FileManager.default.removeItem(at: u) } }; let red = plain(.red, 400, 400)
        var s = Collage(cut: .side(0.5, .photo(0), .stack(0.5, .photo(1), .photo(2))), order: [1, 0, 2], frames: .init(repeating: .init(), count: 3)); s.shape = .square; s.corner = 0.2
        let c = Clip(pieces: [.init(item: 0), .init(item: 1, film: true, whole: 1, end: 1, sound: true), .init(item: 2, film: true, whole: 3, end: 3, sound: true, volume: 0)], sheet: s); XCTAssertEqual(c.total, 3)
        try await ClipWork.film(c, [.photo { red }, .film(film), .film(long)], to: out, short: 480); for t in [0.3, 1.5, 2.7] { let i = try await still(out, t); isRed(at(i, 0.75, 0.25)); let p = at(i, 0.01 / 2, 0.5); XCTAssertTrue(p.allSatisfy { $0 > 235 }, "paper \(p)"); let l = at(i, 0.05, 0.12); XCTAssertGreaterThan(l[2], 130, "\(l)") }
        // The short video starts over: a moment later in the next round looks like the same moment in the first.
        let one = at(try await still(out, 0.4), 0.25, 0.62), two = at(try await still(out, 1.4), 0.25, 0.62); XCTAssertTrue(zip(one, two).allSatisfy { abs($0 - $1) < 14 }, "\(one) \(two)")
        let first = try await loud(out, 0.2, 0.8), after = try await loud(out, 1.3, 2.8); XCTAssertGreaterThan(first, 0.1); XCTAssertLessThan(after, 0.01)
    }
    @MainActor func testEveryChangeAddedSoundAndStopping() async throws {
        let film = try await TestSupport.film(160, 160, seconds: 2); defer { try? FileManager.default.removeItem(at: film) }; let red = plain(.red), blue = plain(.blue)
        for change in Clip.Change.allCases {
            var c = Clip(pieces: [.init(item: 0, end: 1.5), .init(item: 1, end: 1.5)]); c.change = change; c.title = "Us, at last"; c.shape = .square; let s = CGSize(width: 200, height: 200), p = ClipPainter(c, s), join = c.starts[1]
            func paint(_ t: Double) throws -> CGImage { let i = try XCTUnwrap(p.frame(t) { k, _ in CIImage(cgImage: k == 0 ? red : blue) }); XCTAssertEqual(i.extent, CGRect(origin: .zero, size: s)); return try XCTUnwrap(PhotoRenderer.context.createCGImage(i, from: i.extent)) }
            isRed(at(try paint(0.1), 0.5, 0.3)); isBlue(at(try paint(c.total - 0.05), 0.5, 0.3)); XCTAssertGreaterThan(at(try paint(1 / 30), 0.5, 0.3)[0], 150)
            if change != .cut { let m = try paint(join + c.blend / 2), l = at(m, 0.02, 0.3), r = at(m, 0.98, 0.3); if change == .slide { isRed(l); isBlue(r) } else { XCTAssertTrue(l[0] > 60 && l[2] > 60, "\(l)") } }
        }
        let c = Clip(pieces: [.init(item: 0, end: 4)]), out = temp(); defer { try? FileManager.default.removeItem(at: out) }; try await ClipWork.film(c, [.photo { red }], sound: film, to: out, short: 160); let on = try await loud(out, 0.3, 1.6), off = try await loud(out, 2.4, 3.8); XCTAssertGreaterThan(on, 0.1); XCTAssertLessThan(off, 0.01)
        let halt = Halt(), gone = temp(); do { try await ClipWork.film(Clip(pieces: [.init(item: 0, end: 30)]), [.photo { red }], to: gone, short: 160, halt: halt) { p in if p > 0.05 { halt.now() } }; XCTFail("should stop") } catch is CancellationError {}; XCTAssertFalse(FileManager.default.fileExists(atPath: gone.path))
        for bad in [Clip(), Clip(pieces: [.init(item: 0, end: 61)]), Clip(pieces: [.init(item: 3)])] { do { try await ClipWork.film(bad, [.photo { red }], to: gone); XCTFail() } catch {} }; do { try await ClipWork.film(c, [.photo { nil }], to: gone, short: 160); XCTFail() } catch {}; XCTAssertFalse(FileManager.default.fileExists(atPath: gone.path))
    }
    func testGIF() async throws {
        let red = plain(.red), blue = plain(.blue); var c = Clip(pieces: [.init(item: 0, end: 1.5), .init(item: 1, end: 1.5)]); c.change = .cut
        let d = try await ClipWork.gif(c, [.photo { red }, .photo { blue }], long: 200), s = try XCTUnwrap(CGImageSourceCreateWithData(d as CFData, nil)); XCTAssertEqual(CGImageSourceGetCount(s), 37); let a = try XCTUnwrap(CGImageSourceCreateImageAtIndex(s, 2, nil)), b = try XCTUnwrap(CGImageSourceCreateImageAtIndex(s, 35, nil)); XCTAssertEqual(max(a.width, a.height), 200); isRed(at(a, 0.5, 0.5)); isBlue(at(b, 0.5, 0.5))
        c.pieces[1].end = 20; let long = try await ClipWork.gif(c, [.photo { red }, .photo { blue }], long: 120); XCTAssertEqual(CGImageSourceGetCount(try XCTUnwrap(CGImageSourceCreateWithData(long as CFData, nil))), 75)
    }
    @MainActor func testClipGoesIntoTheVaultAndLeavesNothingBehind() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString); defer { try? FileManager.default.removeItem(at: root) }; let k = KeyManager(root: root, iterations: 1000), id = try Identity(), (z, _) = try k.create(pin: "135790", inboxPublicKey: id.agreement().publicKey.rawRepresentation), v = try VaultStore(root: root, session: z, identity: id)
        let f = try await v.add(.init(file: try await TestSupport.film(), name: "a.mov")), p = try await v.add(picture: MediaTools.encode(plain(.red), quality: 0.9)!, name: "b.heic", type: .heic); var dir: URL!
        do {
            let desk = ClipDesk([f, p]); try await desk.load(v); dir = desk.dir; XCTAssertEqual(desk.pieces.map(\.film), [true, false]); XCTAssertTrue(desk.pieces[0].sound); XCTAssertEqual(desk.pieces[0].whole, 3, accuracy: 0.1); XCTAssertEqual(desk.posters.count, 2)
            let c = Clip(pieces: desk.pieces), one = try await desk.draft(v, c), two = try await desk.draft(v, c); XCTAssertEqual(one, two); XCTAssertTrue(FileManager.default.fileExists(atPath: one.path)); let made = try await desk.save(v, c, gif: false), g = try await desk.save(v, c, gif: true)
            XCTAssertEqual(made.kind, .video); XCTAssertEqual(made.duration ?? 0, c.total, accuracy: 0.1); XCTAssertNotNil(made.thumbID); XCTAssertEqual(g.kind, .photo); XCTAssertEqual(g.utType, .gif); XCTAssertEqual(v.visible.count, 4); XCTAssertNil(desk.progress)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path)); var given = f; given.restricted = true; do { try await ClipDesk([given]).load(v); XCTFail() } catch {}
        // A folder left by a crash is emptied at the next start.
        let left = URL.temporaryDirectory.appending(path: UUID().uuidString); try FileManager.default.createDirectory(at: left.appending(path: "x"), withIntermediateDirectories: true); try Data("secret".utf8).write(to: left.appending(path: "x/a.mov")); AppDelegate.sweep(left); XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: left.path), []); try FileManager.default.removeItem(at: left)
    }
}
extension CMBlockBuffer { func dataBytes() -> Data { var d = Data(count: CMBlockBufferGetDataLength(self)); let n = d.count; d.withUnsafeMutableBytes { _ = CMBlockBufferCopyDataBytes(self, atOffset: 0, dataLength: n, destination: $0.baseAddress!) }; return d } }
