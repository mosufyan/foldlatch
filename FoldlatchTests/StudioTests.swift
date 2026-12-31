import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import UIKit
import XCTest
@testable import Foldlatch

final class StudioTests: XCTestCase {
    /// A plain picture with known colours: left half `a`, right half `b`.
    func halves(_ w: Int = 400, _ h: Int = 300, _ a: UIColor = .init(white: 0.5, alpha: 1), _ b: UIColor = .init(white: 0.5, alpha: 1), draw: (CGContext) -> Void = { _ in }) -> CGImage {
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true; f.preferredRange = .standard
        return UIGraphicsImageRenderer(size: .init(width: w, height: h), format: f).image { c in a.setFill(); c.fill(.init(x: 0, y: 0, width: w / 2, height: h)); b.setFill(); c.fill(.init(x: w / 2, y: 0, width: w - w / 2, height: h)); draw(c.cgContext) }.cgImage!
    }
    /// Colour at a place given as parts of the picture, from the top left.
    func at(_ i: CGImage, _ x: Double, _ y: Double) -> [Int] {
        var p = [UInt8](repeating: 0, count: 4); let c = CGContext(data: &p, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.interpolationQuality = .none; c.draw(i, in: CGRect(x: -(x * Double(i.width)).rounded(.down), y: -(Double(i.height) - 1 - (y * Double(i.height)).rounded(.down)), width: Double(i.width), height: Double(i.height))); return p.prefix(3).map(Int.init)
    }
    func edited(_ i: CGImage, _ stage: PhotoRenderer.Stage = .finished, _ change: (inout PhotoEdit) -> Void) -> CGImage { var e = PhotoEdit(); change(&e); return PhotoRenderer(i).picture(e, stage)! }
    func near(_ a: [Int], _ b: [Int], _ t: Int = 4, line: UInt = #line) { XCTAssertTrue(zip(a, b).allSatisfy { abs($0 - $1) <= t }, "\(a) is not \(b)", line: line) }

    func testNoChangesMeansNoChange() { let i = halves(400, 300, .init(red: 0.8, green: 0.3, blue: 0.2, alpha: 1), .init(red: 0.1, green: 0.4, blue: 0.7, alpha: 1)), o = edited(i) { _ in }; XCTAssertEqual(o.width, 400); XCTAssertEqual(o.height, 300); near(at(o, 0.25, 0.5), at(i, 0.25, 0.5), 2); near(at(o, 0.75, 0.5), at(i, 0.75, 0.5), 2) }
    func testEveryAdjustmentDoesWhatItSays() {
        let grey = halves(), mid = at(grey, 0.25, 0.5)[0]; func v(_ a: Adjust, _ x: Double) -> Int { at(edited(grey) { $0[a] = x }, 0.25, 0.5)[0] }
        for a in [Adjust.exposure, .brightness] { XCTAssertGreaterThan(v(a, 0.5), mid + 15, a.title); XCTAssertLessThan(v(a, -0.5), mid - 15, a.title) }
        XCTAssertLessThan(v(.blackPoint, 1), mid - 5)
        let red = halves(400, 300, .init(red: 0.7, green: 0.4, blue: 0.4, alpha: 1)); func gap(_ i: CGImage) -> Int { let c = at(i, 0.25, 0.5); return c[0] - c[1] }
        for a in [Adjust.saturation, .vibrance] { XCTAssertGreaterThan(gap(edited(red) { $0[a] = 0.8 }), gap(red) + 5, a.title); XCTAssertLessThan(gap(edited(red) { $0[a] = -0.8 }), gap(red) - 5, a.title) }
        XCTAssertLessThanOrEqual(abs(gap(edited(red) { $0[.saturation] = -1 })), 2)
        let warm = at(edited(grey) { $0[.warmth] = 0.6 }, 0.25, 0.5), cold = at(edited(grey) { $0[.warmth] = -0.6 }, 0.25, 0.5); XCTAssertGreaterThan(warm[0], warm[2] + 8); XCTAssertGreaterThan(cold[2], cold[0] + 8)
        let pink = at(edited(grey) { $0[.tint] = 0.8 }, 0.25, 0.5), green = at(edited(grey) { $0[.tint] = -0.8 }, 0.25, 0.5); XCTAssertGreaterThan(pink[0], pink[1] + 4); XCTAssertGreaterThan(green[1], green[0] + 4)
        let two = halves(400, 300, .init(white: 0.2, alpha: 1), .init(white: 0.8, alpha: 1)); func spread(_ i: CGImage) -> Int { at(i, 0.9, 0.5)[0] - at(i, 0.1, 0.5)[0] }
        XCTAssertGreaterThan(spread(edited(two) { $0[.contrast] = 0.8 }), spread(two) + 8); XCTAssertLessThan(spread(edited(two) { $0[.contrast] = -0.8 }), spread(two) - 8)
        XCTAssertGreaterThan(at(edited(two) { $0[.shadows] = 1 }, 0.1, 0.5)[0], at(two, 0.1, 0.5)[0] + 8); XCTAssertLessThan(at(edited(two) { $0[.shadows] = -1 }, 0.1, 0.5)[0], at(two, 0.1, 0.5)[0] - 8)
        XCTAssertLessThan(at(edited(two) { $0[.highlights] = -1 }, 0.9, 0.5)[0], at(two, 0.9, 0.5)[0] - 5); XCTAssertGreaterThan(at(edited(two) { $0[.highlights] = 1 }, 0.9, 0.5)[0], at(two, 0.9, 0.5)[0] + 5)
        let dark = edited(grey) { $0[.vignette] = 1 }; XCTAssertLessThan(at(dark, 0.02, 0.03)[0], at(dark, 0.5, 0.5)[0] - 20); XCTAssertGreaterThan(at(edited(grey) { $0[.vignette] = -1 }, 0.02, 0.03)[0], mid + 20)
        let g = edited(grey) { $0[.grain] = 1 }; XCTAssertGreaterThan(Set((0..<60).map { at(g, 0.1 + Double($0) / 100, 0.5)[0] }).count, 5)
        // The ones that work on edges change an edge and leave flat parts alone.
        for a in [Adjust.sharpness, .definition] { let o = edited(two) { $0[a] = 1 }; XCTAssertNotEqual(at(o, 0.497, 0.5), at(two, 0.497, 0.5), a.title); near(at(o, 0.1, 0.5), at(two, 0.1, 0.5), 3) }
        XCTAssertEqual(edited(two) { $0[.noise] = 1 }.width, 400)
    }
    func testLooksCurvesAndColourMix() {
        let i = halves(400, 300, .init(red: 0.75, green: 0.35, blue: 0.3, alpha: 1), .init(red: 0.25, green: 0.4, blue: 0.75, alpha: 1)), before = at(i, 0.25, 0.5)
        for l in Look.allCases where l != .none { let o = at(edited(i) { $0.look = l }, 0.25, 0.5); XCTAssertNotEqual(o, before, l.title); near(at(edited(i) { $0.look = l; $0.strength = 0 }, 0.25, 0.5), before, 3) }
        for l in [Look.silver] { let c = at(edited(i) { $0.look = l }, 0.25, 0.5); XCTAssertLessThanOrEqual(c.max()! - c.min()!, 2) }
        XCTAssertGreaterThan(at(edited(i) { $0.curves[.all] = [.init(x: 0, y: 0), .init(x: 0.5, y: 0.75), .init(x: 1, y: 1)] }, 0.25, 0.5)[1], before[1] + 15)
        let b = at(edited(i) { $0.curves[.blue] = [.init(x: 0, y: 0.3), .init(x: 1, y: 1)] }, 0.25, 0.5); XCTAssertGreaterThan(b[2], before[2] + 20); XCTAssertLessThan(abs(b[0] - before[0]), 6)
        // Only the reds move; the blue half stays as it was.
        let o = edited(i) { $0.mix[.red] = Shift(colour: -1) }; let r = at(o, 0.25, 0.5); XCTAssertLessThan(r[0] - r[1], (before[0] - before[1]) / 2); near(at(o, 0.75, 0.5), at(i, 0.75, 0.5), 3)
        for n in 0..<200 { var g = SystemRandomNumberGenerator(); let p = (0..<(2 + n % 6)).map { k in CGPoint(x: Double(k) / Double(1 + n % 6), y: Double.random(in: 0...1, using: &g)) }, t = Curves.table(p); XCTAssertTrue(t.allSatisfy { $0 >= 0 && $0 <= 1 && $0.isFinite }); XCTAssertLessThanOrEqual(t.max()!, p.map(\.y).max()! + 1e-9) }
    }
    func testCropTurnMirrorAndTilt() {
        // Four corners in four colours, so any mix-up shows.
        let i = halves(400, 200, .red, .green) { c in UIColor.blue.setFill(); c.fill(.init(x: 0, y: 100, width: 200, height: 100)); UIColor.white.setFill(); c.fill(.init(x: 200, y: 100, width: 200, height: 100)) }
        let t = edited(i) { $0.shape.turn() }; XCTAssertEqual([t.width, t.height], [200, 400]); near(at(t, 0.25, 0.25), [0, 0, 255], 6); near(at(t, 0.75, 0.25), [255, 0, 0], 6); near(at(t, 0.25, 0.75), [255, 255, 255], 6)
        let f = edited(i) { $0.shape.mirror() }; near(at(f, 0.25, 0.25), [0, 255, 0], 6); let four = edited(i) { for _ in 0..<4 { $0.shape.turn() } }; near(at(four, 0.25, 0.25), [255, 0, 0], 4)
        let ft = edited(i) { $0.shape.mirror(); $0.shape.turn() }; near(at(ft, 0.75, 0.25), [0, 255, 0], 6); near(at(ft, 0.25, 0.25), [255, 255, 255], 6)
        let c = edited(i) { $0.shape.crop = CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5) }; XCTAssertEqual([c.width, c.height], [200, 100]); near(at(c, 0.05, 0.05), [0, 255, 0], 6); near(at(c, 0.95, 0.95), [0, 255, 0], 6)
        // Whatever the tilt, no empty corner ever shows, and places map there and back.
        let white = halves(300, 200, .white, .white), s = CGSize(width: 300, height: 200)
        for _ in 0..<400 {
            var g = Geometry(); g.straighten = .random(in: -45...45); g.vertical = .random(in: -1...1); g.horizontal = .random(in: -1...1); for _ in 0..<Int.random(in: 0...3) { g.turn() }; if Bool.random() { g.mirror() }
            let o = edited(white) { $0.shape = g }; for p in [(0.0, 0.0), (0.999, 0), (0, 0.999), (0.999, 0.999), (0.5, 0)] { let c = at(o, p.0, p.1); XCTAssertGreaterThan(c.min()!, 250, "\(p) \(c) \(o.width)x\(o.height) \(g)") }
            g.crop = CGRect(x: 0.2, y: 0.1, width: 0.5, height: 0.6); let p = CGPoint(x: 0.3, y: 0.8), q = g.finished(g.original(p, s), s); XCTAssertEqual(p.x, q.x, accuracy: 1e-6); XCTAssertEqual(p.y, q.y, accuracy: 1e-6)
        }
        var g = Geometry(); g.fit(1, CGSize(width: 400, height: 200)); XCTAssertEqual(g.crop, CGRect(x: 0.25, y: 0, width: 0.5, height: 1))
    }
    /// The promise that matters most: nothing under a box, and nothing outside a crop, can be found in the saved file.
    func testHiddenPartsAreReallyGone() async throws {
        func secret(_ t: String) -> CGImage { halves(1200, 900, .white, .white) { _ in (t as NSString).draw(at: .init(x: 300, y: 400), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 90), .foregroundColor: UIColor.black]) } }
        let one = secret("PIN 4471"), two = secret("KEY 9026"), box = Mark(kind: .cover, points: [.init(x: 0.2, y: 0.4), .init(x: 0.8, y: 0.62)])
        // With the strongest sharpening, blurring and repair next to it, two different secrets must give the very same picture.
        func file(_ i: CGImage) throws -> Data { var e = PhotoEdit(); e.marks = [box]; e[.definition] = 1; e[.sharpness] = 1; e[.noise] = 1; e[.shadows] = 1; e[.brilliance] = 1; e.shape.straighten = 7; e.spots = [Spot(centre: .init(x: 0.5, y: 0.7), radius: 0.05, from: .init(dx: 0, dy: -0.18))]; return try XCTUnwrap(PhotoRenderer(i).picture(e)?.dataProvider?.data as Data?) }
        let same = try file(one) == file(two); XCTAssertTrue(same)
        var e = PhotoEdit(); e.marks = [box]; let (d, _) = try XCTUnwrap(PhotoRenderer(one).file(e)); let info = await MediaTools.inspect(photo: d); XCTAssertNil(info.text); let open = try XCTUnwrap(PhotoRenderer(one).file(.init())).0, clear = await MediaTools.inspect(photo: open); XCTAssertTrue(clear.text?.contains("4471") == true)
        let c = edited(one) { $0.marks = [box] }; near(at(c, 0.21, 0.41), [0, 0, 0], 0); near(at(c, 0.5, 0.5), [0, 0, 0], 0)
    }
    func testSavedFilesCarryNothingElse() throws {
        let out = NSMutableData(), w = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(w, halves(), [kCGImagePropertyOrientation: 6, kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 38.7, kCGImagePropertyGPSLatitudeRef: "N"], kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2024:05:01 10:00:00", kCGImagePropertyExifUserComment: "secret-note"], kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "Camera-X"]] as CFDictionary); XCTAssertTrue(CGImageDestinationFinalize(w))
        let r = try XCTUnwrap(PhotoRenderer(data: out as Data)); XCTAssertEqual(r.size, CGSize(width: 300, height: 400)) // turned upright first
        var e = PhotoEdit(); e[.exposure] = 0.1; let (d, _) = try XCTUnwrap(r.file(e)); let p = CGImageSourceCopyPropertiesAtIndex(CGImageSourceCreateWithData(d as CFData, nil)!, 0, nil) as! [CFString: Any]
        XCTAssertNil(p[kCGImagePropertyGPSDictionary]); XCTAssertNil((p[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFModel]); XCTAssertNil((p[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifDateTimeOriginal]); for s in ["secret-note", "Camera-X"] { XCTAssertNil(d.range(of: Data(s.utf8))) }
    }
    func testRepairRemovesASpot() {
        let i = halves(600, 400, .init(red: 0.6, green: 0.7, blue: 0.8, alpha: 1), .init(red: 0.6, green: 0.7, blue: 0.8, alpha: 1)) { c in UIColor.black.setFill(); c.fillEllipse(in: .init(x: 190, y: 190, width: 20, height: 20)) }, r = PhotoRenderer(i)
        XCTAssertLessThan(at(i, 1.0 / 3, 0.5)[0], 10); var e = PhotoEdit(); e.spots = [r.spot(at: .init(x: 1.0 / 3, y: 0.5), radius: 0.04, after: e)]; let o = r.picture(e)!; near(at(o, 1.0 / 3, 0.5), at(i, 0.8, 0.5), 5); near(at(o, 0.8, 0.5), at(i, 0.8, 0.5), 2)
        e.spots.append(r.spot(at: .init(x: 0.01, y: 0.01), radius: 0.05, after: e)); XCTAssertNotNil(r.picture(e)) // right in a corner
    }
    func testDrawingAreasAndPreviewMatch() {
        let i = halves(1600, 1200); let o = edited(i) { $0.marks = [Mark(kind: .pen, points: [.init(x: 0.1, y: 0.5), .init(x: 0.9, y: 0.5)], width: 0.02, colour: 0xFF0000)] }; near(at(o, 0.5, 0.5), [255, 0, 0], 12); near(at(o, 0.5, 0.2), at(i, 0.5, 0.2), 2)
        for k in [Mark.Kind.highlighter, .arrow, .text("Olá 👋")] { XCTAssertNotNil(edited(i) { $0.marks = [Mark(kind: k, points: [.init(x: 0.5, y: 0.5), .init(x: 0.6, y: 0.6)])] }) }; XCTAssertNotNil(edited(i) { $0.marks = [Mark(kind: .pen, points: []), Mark(kind: .cover, points: []), Mark(kind: .cover, points: [.init(x: -3, y: -3), .init(x: 9, y: 9)])] })
        let a = edited(i) { $0.areas = [Area(centre: .init(x: 0.25, y: 0.5), radius: 0.1, light: 1)] }; XCTAssertGreaterThan(at(a, 0.25, 0.5)[0], at(a, 0.75, 0.5)[0] + 25); near(at(a, 0.75, 0.5), at(i, 0.75, 0.5), 2)
        // What's on screen while editing and what's saved must look alike.
        var e = PhotoEdit(); e[.exposure] = 0.2; e[.shadows] = 0.5; e[.definition] = 0.5; e.look = .dusk; e[.vignette] = 0.6; e.shape.straighten = 5; let big = PhotoRenderer(i).picture(e)!, little = PhotoRenderer(MediaTools.resize(i, max: 800)!).picture(e)!; for p in [(0.1, 0.1), (0.5, 0.5), (0.9, 0.7)] { near(at(big, p.0, p.1), at(little, p.0, p.1), 5) }
    }
    func testCollageLayoutsFitEveryNumberOfPhotos() {
        for n in 2...10 { for shape in Collage.Shape.allCases {
            let r = (0..<n).map { [0.75, 1.5, 1, 0.56, 1.33][$0 % 5] }, ideas = Cut.suggest(r, sheet: shape.ratio); XCTAssertGreaterThanOrEqual(ideas.count, 2); XCTAssertEqual(ideas, Cut.suggest(r, sheet: shape.ratio))
            for cut in ideas {
                let page = CGRect(x: 0, y: 0, width: 1000 * shape.ratio, height: 1000); var c: [Int: CGRect] = [:]; cut.cells(page, 0, &c); XCTAssertEqual(Set(c.keys), Set(0..<n)); XCTAssertEqual(c.values.reduce(0) { $0 + $1.width * $1.height }, page.width * page.height, accuracy: 1)
                for a in c.values { XCTAssertTrue(page.insetBy(dx: -0.01, dy: -0.01).contains(a)); XCTAssertGreaterThan(min(a.width, a.height), 8) }; XCTAssertEqual(cut.seams(page, 0).count, n - 1)
                for s in cut.seams(page, 0) { var m: [Int: CGRect] = [:]; cut.moving(s.id[...], to: 5).cells(page, 0, &m); XCTAssertEqual(m.count, n); XCTAssertTrue(m.values.allSatisfy { $0.width > 0 && $0.height > 0 }) }
            }
        } }
        XCTAssertTrue(Cut.suggest([], sheet: 1).isEmpty)
        // A photo always fills its piece, however far it's pushed or zoomed.
        for _ in 0..<300 { let cell = CGRect(x: 10, y: 20, width: .random(in: 20...300), height: .random(in: 20...300)), p = Collage.place(.init(width: .random(in: 10...4000), height: .random(in: 10...4000)), in: cell, .init(zoom: .random(in: 0...5), move: .init(x: .random(in: -3...3), y: .random(in: -3...3)))); XCTAssertTrue(p.insetBy(dx: -0.01, dy: -0.01).contains(cell)) }
    }
    func testCollagePictureHasEachPhotoTheRightWayUp() throws {
        let one = halves(400, 400, .red, .red) { c in UIColor.yellow.setFill(); c.fill(.init(x: 0, y: 0, width: 400, height: 200)) }, two = halves(400, 400, .blue, .blue); var c = Collage(cut: .side(0.5, .photo(0), .photo(1)), order: [0, 1], frames: [.init(), .init()]); c.shape = .landscape
        let p = try XCTUnwrap(c.picture(1500) { k, _ in [one, two][k] }); XCTAssertEqual([p.width, p.height], [1500, 1000]); near(at(p, 0.25, 0.2), [255, 255, 0], 6); near(at(p, 0.25, 0.8), [255, 0, 0], 6); near(at(p, 0.75, 0.5), [0, 0, 255], 6); near(at(p, 0.002, 0.002), [255, 255, 255], 2)
        c.order = [1, 0]; c.caption = "Lisbon, 2026 👋"; c.paper = 0x111111; c.corner = 0.5; let q = try XCTUnwrap(c.picture(1500) { k, _ in [one, two][k] }); near(at(q, 0.25, 0.4), [0, 0, 255], 6); near(at(q, 0.01, 0.98), [17, 17, 17], 3)
        XCTAssertNil(c.picture(1500) { _, _ in nil }) // never a collage with a hole in it
    }
    // MARK: PDF
    func pdf(_ words: [String]) -> PDFDocument { let b = CGRect(x: 0, y: 0, width: 595, height: 842); return PDFDocument(data: UIGraphicsPDFRenderer(bounds: b, format: { let f = UIGraphicsPDFRendererFormat(); f.documentInfo = [kCGPDFContextAuthor as String: "Ana Secret", kCGPDFContextTitle as String: "Private title"]; return f }()).pdfData { c in for w in words { c.beginPage(); (w as NSString).draw(at: .init(x: 80, y: 400), withAttributes: [.font: UIFont.systemFont(ofSize: 36)]) } })! }
    // MARK: More PDF tools

    /// A two-colour page: red on the left half, blue on the right, with words that can be selected.
    func halfPage(_ words: String = "PIN 9026") -> PDFDocument { let b = CGRect(x: 0, y: 0, width: 600, height: 800); return PDFDocument(data: UIGraphicsPDFRenderer(bounds: b).pdfData { c in c.beginPage(); UIColor.red.setFill(); c.fill(CGRect(x: 0, y: 0, width: 300, height: 800)); UIColor.blue.setFill(); c.fill(CGRect(x: 300, y: 0, width: 300, height: 800)); (words as NSString).draw(at: .init(x: 40, y: 60), withAttributes: [.font: UIFont.systemFont(ofSize: 30), .foregroundColor: UIColor.white]) })! }
    func testCropKeepsOnlyThePartChosenEvenOnATurnedPage() throws {
        var p = PDFWork.Page(file: 0, page: 0); p.crop = CGRect(x: 0, y: 0, width: 0.5, height: 1)
        let d = try XCTUnwrap(PDFWork.build([p], [halfPage()], .keep)), out = try XCTUnwrap(PDFWork.decorate(d, [p], .init())), page = try XCTUnwrap(PDFDocument(data: out)?.page(at: 0))
        XCTAssertEqual(page.bounds(for: .mediaBox).size.width, 300, accuracy: 1); XCTAssertEqual(page.bounds(for: .mediaBox).size.height, 800, accuracy: 1)
        let i = try XCTUnwrap(PDFWork.image(page, side: 400)); near(at(i, 0.8, 0.5), [255, 0, 0], 40); near(at(i, 0.2, 0.9), [255, 0, 0], 40)
        XCTAssertFalse(page.string?.contains("9026") == true, "a cropped page is a picture, so nothing cut off is left in the file")
        // Turned a quarter clockwise, the red half is on top. Keeping the top half keeps red.
        var t = PDFWork.Page(file: 0, page: 0, turns: 1); t.crop = CGRect(x: 0, y: 0, width: 1, height: 0.5)
        let td = try XCTUnwrap(PDFWork.build([t], [halfPage()], .keep)), tp = try XCTUnwrap(PDFDocument(data: try XCTUnwrap(PDFWork.decorate(td, [t], .init())))?.page(at: 0)), ti = try XCTUnwrap(PDFWork.image(tp, side: 400))
        XCTAssertEqual(tp.bounds(for: .mediaBox).width, 800, accuracy: 1); XCTAssertEqual(tp.bounds(for: .mediaBox).height, 300, accuracy: 1); near(at(ti, 0.5, 0.5), [255, 0, 0], 40); near(at(ti, 0.1, 0.9), [255, 0, 0], 40)
    }
    func testWritingSignaturesNumbersAndWatermarkLandOnThePage() throws {
        let sig = UIGraphicsImageRenderer(size: .init(width: 90, height: 30)).image { c in UIColor.black.setFill(); c.fill(CGRect(x: 0, y: 0, width: 90, height: 30)) }.pngData()
        var p = PDFWork.Page(file: 0, page: 0); p.marks = [.init(frame: CGRect(x: 0.1, y: 0.5, width: 0.6, height: 0.04), text: "Ana Lima"), .init(frame: CGRect(x: 0.6, y: 0.8, width: 0.3, height: 0.1), ink: sig)]
        let q = PDFWork.Page(file: 1, page: 0), d = try XCTUnwrap(PDFWork.build([p, q], [halfPage(), halfPage("second")], .keep))
        let o = try XCTUnwrap(PDFDocument(data: try XCTUnwrap(PDFWork.decorate(d, [p, q], .init(numbers: true, watermark: "For the rental only")))))
        XCTAssertEqual(o.pageCount, 2); let one = o.page(at: 0)?.string ?? "", two = o.page(at: 1)?.string ?? ""
        XCTAssertTrue(one.contains("Ana Lima")); XCTAssertTrue(one.contains("1 of 2")); XCTAssertTrue(two.contains("2 of 2")); XCTAssertTrue(one.contains("For the rental only")); XCTAssertTrue(one.contains("9026"))
        let i = try XCTUnwrap(PDFWork.image(try XCTUnwrap(o.page(at: 0)), side: 600)); near(at(i, 0.75, 0.85), [0, 0, 0], 30)
        XCTAssertEqual(PDFWork.decorate(d, [q, q], .init(clean: false)), d, "nothing asked means the file is left exactly as it was")
    }
    func testSplitPicturesTextAndPassword() throws {
        let d = try XCTUnwrap(PDFWork.build([.init(file: 0, page: 0), .init(file: 0, page: 1), .init(file: 0, page: 2)], [pdf(["one", "two", "three"])], .keep))
        let parts = try XCTUnwrap(PDFWork.split(d)); XCTAssertEqual(parts.count, 3); XCTAssertEqual(parts.compactMap { PDFDocument(data: $0)?.pageCount }, [1, 1, 1]); XCTAssertEqual(PDFDocument(data: parts[2])?.string?.trimmingCharacters(in: .whitespacesAndNewlines), "three")
        let pics = try XCTUnwrap(PDFWork.pictures(d, side: 800)); XCTAssertEqual(pics.count, 3); XCTAssertEqual(MediaTools.imageType(pics[0]), .jpeg)
        let words = PDFWork.text(d); XCTAssertTrue(words.contains("Page 2\ntwo"), words)
        let scan = try XCTUnwrap(PDFWork.pages(from: [try XCTUnwrap(UIGraphicsImageRenderer(size: .init(width: 1200, height: 800)).image { c in UIColor.white.setFill(); c.fill(.init(x: 0, y: 0, width: 1200, height: 800)); ("Invoice 4471" as NSString).draw(at: .init(x: 100, y: 300), withAttributes: [.font: UIFont.systemFont(ofSize: 90), .foregroundColor: UIColor.black]) }.pngData())])?.first)
        XCTAssertTrue(PDFWork.text(scan).contains("4471"), "a scanned page is read too")
        let locked = try XCTUnwrap(PDFWork.protect(d, password: "long horse battery")); XCTAssertTrue(PDFWork.isLocked(locked)); XCTAssertNil(PDFWork.open(locked, password: "wrong")); XCTAssertEqual(PDFWork.open(locked, password: "long horse battery")?.pageCount, 3)
        XCTAssertNil(locked.range(of: Data("three".utf8)), "the words aren't readable without the password"); XCTAssertNil(PDFWork.protect(d, password: ""))
    }
    @MainActor func testOfficeFilesBecomePDFWithoutTheInternet() async throws {
        let u = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "lease", withExtension: "docx")), d = try await OfficePrinter.pdf(u), o = try XCTUnwrap(PDFDocument(data: d))
        XCTAssertGreaterThan(o.pageCount, 0); XCTAssertTrue((o.string ?? "").contains("Ana Lima"), o.string ?? "no text")
        XCTAssertTrue(PDFWork.isOffice(UTType("org.openxmlformats.spreadsheetml.sheet")!)); XCTAssertFalse(PDFWork.isOffice(.pdf))
    }
    func testPhotosFitUnderASizeLimit() throws {
        let big = try XCTUnwrap(UIGraphicsImageRenderer(size: .init(width: 3000, height: 2000)).image { c in for k in 0..<400 { UIColor(hue: CGFloat(k % 37) / 37, saturation: 0.8, brightness: 0.9, alpha: 1).setFill(); c.fill(CGRect(x: (k * 97) % 3000, y: (k * 53) % 2000, width: 140, height: 90)) } }.cgImage)
        for limit in [150_000, 500_000] { let d = try XCTUnwrap(ImageWork.fit(big, under: limit, type: .jpeg)); XCTAssertLessThanOrEqual(d.count, limit); XCTAssertEqual(MediaTools.imageType(d), .jpeg) }
        XCTAssertEqual(MediaTools.imageType(try XCTUnwrap(ImageWork.convert(big, type: .png, side: 800))), .png)
    }
    func testPDFPagesJoinReorderAndTurn() throws {
        let a = pdf(["one", "two"]), b = pdf(["three"]); let d = try XCTUnwrap(PDFWork.build([.init(file: 1, page: 0), .init(file: 0, page: 1, turns: 1), .init(file: 0, page: 0)], [a, b], .keep)), o = try XCTUnwrap(PDFDocument(data: d))
        XCTAssertEqual((0..<o.pageCount).map { o.page(at: $0)!.string!.trimmingCharacters(in: .whitespacesAndNewlines) }, ["three", "two", "one"]); XCTAssertEqual(o.page(at: 1)?.rotation, 90); XCTAssertEqual(a.page(at: 1)?.rotation, 0)
        for s in ["Ana Secret", "Private title"] { XCTAssertNil(o.documentAttributes?.values.first { "\($0)".contains(s) }); XCTAssertNil(d.range(of: Data(s.utf8))) }
        XCTAssertNil(PDFWork.build([], [a], .keep)); XCTAssertNil(PDFWork.build([.init(file: 4, page: 0)], [a], .keep)); XCTAssertNil(PDFWork.build([.init(file: 0, page: 9)], [a], .keep))
    }
    func testHiddenWordsAreNotInThePDF() async throws {
        let a = pdf(["PIN 4471", "open"]), box = CGRect(x: 0.1, y: 0.45, width: 0.6, height: 0.1), d = try XCTUnwrap(PDFWork.build([.init(file: 0, page: 0, covers: [box]), .init(file: 0, page: 1)], [a], .keep)), o = try XCTUnwrap(PDFDocument(data: d))
        XCTAssertFalse(o.string?.contains("4471") == true); XCTAssertTrue(o.string?.contains("open") == true); let i = try XCTUnwrap(PDFWork.image(o.page(at: 0)!, side: 1600)); near(at(i, 0.3, 0.5), [0, 0, 0], 3); near(at(i, 0.9, 0.9), [255, 255, 255], 3)
        let e = pdf(["PIN 9026"]); let one = try XCTUnwrap(PDFWork.image(o.page(at: 0)!, side: 800)?.dataProvider?.data as Data?), two = try XCTUnwrap(PDFWork.image(PDFDocument(data: PDFWork.build([.init(file: 0, page: 0, covers: [box])], [e], .keep)!)!.page(at: 0)!, side: 800)?.dataProvider?.data as Data?); XCTAssertTrue(one == two)
        for k in [PDFWork.Kind.small, .flat] { let f = try XCTUnwrap(PDFDocument(data: PDFWork.build([.init(file: 0, page: 0)], [a], k)!)); XCTAssertTrue((f.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty); XCTAssertEqual(f.page(at: 0)!.bounds(for: .mediaBox).width, 595, accuracy: 1) }
    }
    func testLockedPDFsAndPhotosBecomePages() throws {
        let u = URL.temporaryDirectory.appending(path: UUID().uuidString + ".pdf"); defer { try? FileManager.default.removeItem(at: u) }; XCTAssertTrue(pdf(["x"]).write(to: u, withOptions: [.userPasswordOption: "abc", .ownerPasswordOption: "abc"])); let d = try Data(contentsOf: u)
        XCTAssertTrue(PDFWork.isLocked(d)); XCTAssertNil(PDFWork.open(d)); XCTAssertNil(PDFWork.open(d, password: "no")); let o = try XCTUnwrap(PDFWork.open(d, password: "abc")); XCTAssertFalse(PDFWork.isLocked(try XCTUnwrap(PDFWork.build([.init(file: 0, page: 0)], [o], .keep)))); XCTAssertNil(PDFWork.open(Data("no".utf8)))
        let p = try XCTUnwrap(PDFWork.pages(from: [MediaTools.encode(halves(400, 300, .red, .blue), quality: 0.9)!])), s = try XCTUnwrap(PDFDocument(data: p[0])?.page(at: 0)); XCTAssertGreaterThan(s.bounds(for: .mediaBox).width, s.bounds(for: .mediaBox).height); near(at(try XCTUnwrap(PDFWork.image(s, side: 800)), 0.25, 0.5), [255, 0, 0], 12); XCTAssertNil(PDFWork.pages(from: [Data("no".utf8)]))
    }

    // MARK: Video
    /// Three seconds of picture with a tone, and a place written into the file.
    func film(turned: Bool = false) async throws -> URL {
        let u = URL.temporaryDirectory.appending(path: UUID().uuidString + ".mov"), w = try AVAssetWriter(outputURL: u, fileType: .mov), m = AVMutableMetadataItem(); m.identifier = .quickTimeMetadataLocationISO6709; m.value = "+38.7223-009.1393/" as NSString; m.dataType = kCMMetadataBaseDataType_UTF8 as String; w.metadata = [m]
        let v = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 240]), p = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: v, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 240])
        let s = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 1]); if turned { v.transform = CGAffineTransform(rotationAngle: .pi / 2) }; w.add(v); w.add(s); w.startWriting(); w.startSession(atSourceTime: .zero)
        // Sound first. A writer can hold back pictures until it has the sound that belongs beside them.
        let f = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!, a = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: 132300)!; a.frameLength = 132300; for i in 0..<132300 { a.floatChannelData![0][i] = sinf(Float(i) * 0.06) * 0.3 }
        var c: CMSampleBuffer?, t = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 44100), presentationTimeStamp: .zero, decodeTimeStamp: .invalid); CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil, formatDescription: f.formatDescription, sampleCount: 132300, sampleTimingEntryCount: 1, sampleTimingArray: &t, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &c); CMSampleBufferSetDataBufferFromAudioBufferList(c!, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, bufferList: a.audioBufferList); s.append(c!); s.markAsFinished()
        for n in 0..<30 { var waits = 0; while !v.isReadyForMoreMediaData { waits += 1; guard waits < 2000, w.status == .writing else { throw w.error ?? VaultError.damaged }; try await Task.sleep(for: .milliseconds(5)) }; var b: CVPixelBuffer?; CVPixelBufferCreate(nil, 320, 240, kCVPixelFormatType_32BGRA, nil, &b); CVPixelBufferLockBaseAddress(b!, []); memset(CVPixelBufferGetBaseAddress(b!)!, Int32(n * 8), CVPixelBufferGetDataSize(b!)); CVPixelBufferUnlockBaseAddress(b!, []); p.append(b!, withPresentationTime: CMTime(value: Int64(n), timescale: 10)) }; v.markAsFinished()
        await w.finishWriting(); XCTAssertEqual(w.status, .completed); return u
    }
    /// The size a player shows: the stored size turned the way the file says.
    private func shown(_ u: URL) async throws -> CGSize {
        let tracks = try await AVURLAsset(url: u).loadTracks(withMediaType: .video), v = try XCTUnwrap(tracks.first), n = try await v.load(.naturalSize), t = try await v.load(.preferredTransform), o = CGRect(origin: .zero, size: n).applying(t).size
        return CGSize(width: abs(o.width), height: abs(o.height))
    }
    @MainActor func testVideoSpeedTurnFrameWordsAndSound() async throws {
        let u = try await film(), turnedFilm = try await film(turned: true), outs = (0..<5).map { _ in URL.temporaryDirectory.appending(path: UUID().uuidString + ".mp4") }; defer { for x in outs + [u, turnedFilm] { try? FileManager.default.removeItem(at: x) } }
        // Twice as fast is half as long, and the sound stays.
        try await VideoWork.export(u, to: outs[0], .init(speed: 2)); let fast = AVURLAsset(url: outs[0])
        let fastLength = try await fast.load(.duration).seconds; XCTAssertEqual(fastLength, 1.5, accuracy: 0.15); let fastSound = try await fast.loadTracks(withMediaType: .audio); XCTAssertEqual(fastSound.count, 1)
        // A quarter turn stands a wide video up; a square frame cuts it around the middle.
        try await VideoWork.export(u, to: outs[1], .init(turns: 1)); let up = try await shown(outs[1]); XCTAssertEqual(up.width, 240, accuracy: 2); XCTAssertEqual(up.height, 320, accuracy: 2)
        try await VideoWork.export(u, to: outs[2], .init(frame: .square, words: "Day one", style: .label)); let sq = try await shown(outs[2]); XCTAssertEqual(sq.width, sq.height, accuracy: 2)
        // A video filmed on its side keeps its turn under a look, and 9:16 is taller than wide.
        var looked = VideoWork.Change(frame: .story); looked.grade.look = .dusk
        try await VideoWork.export(turnedFilm, to: outs[3], looked); let story = try await shown(outs[3]); XCTAssertEqual(story.width / story.height, 9.0 / 16, accuracy: 0.03); XCTAssertEqual(story.height, 320, accuracy: 2)
        // Faded and quieter still has sound; no volume at all leaves none.
        try await VideoWork.export(u, to: outs[4], .init(volume: 0.4, fadeIn: true, fadeOut: true)); let soft = try await AVURLAsset(url: outs[4]).loadTracks(withMediaType: .audio); XCTAssertEqual(soft.count, 1)
        let none = VideoWork.Change(volume: 0); let mixed = await VideoWork.sound(AVURLAsset(url: u), none); XCTAssertNil(mixed)
        XCTAssertFalse(VideoWork.Change(speed: 2, volume: 0.5).redraws); XCTAssertTrue(VideoWork.Change(faces: true).redraws); XCTAssertFalse(VideoWork.Change(words: "  ").redraws)
    }
    /// A free crop keeps just that part of the turned picture, inside the frame, and a sliver is widened to a tenth.
    func testVideoFreeCrop() {
        var c = VideoWork.Change(); c.box = CGRect(x: 0, y: 0.25, width: 1, height: 0.5)
        XCTAssertEqual(VideoGrader.size(CGSize(width: 320, height: 240), c), CGSize(width: 320, height: 120)); XCTAssertTrue(c.redraws)
        XCTAssertEqual(VideoGrader.size(CGSize(width: 320, height: 240), c, whole: true), CGSize(width: 320, height: 240))
        c.turns = 1; XCTAssertEqual(VideoGrader.size(CGSize(width: 320, height: 240), c), CGSize(width: 240, height: 160))
        XCTAssertEqual(VideoGrader.clamp(CGRect(x: 0.95, y: -0.2, width: 0.01, height: 0.5)), CGRect(x: 0.9, y: 0, width: 0.1, height: 0.5))
        let g = VideoGrader(c, faces: { _ in [] }), source = CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: 320, height: 240))
        XCTAssertEqual(g.frame(source, at: 0).extent.size, CGSize(width: 240, height: 160))
        let moved = CropFrame.moved(CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8), .top, CGSize(width: 0, height: 0.85))
        XCTAssertEqual(moved.height, 0.1, accuracy: 0.0001); XCTAssertEqual(moved.maxY, 0.9, accuracy: 0.0001)
    }
    /// Every theme sets 2, 5 or 10 photos into its scene, inside the sheet, the same way every time.
    func testCollageScenes() throws {
        func photo(_ k: Int, _ w: Int, _ h: Int) -> CGImage { let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!; c.setFillColor(UIColor(hue: CGFloat(k) / 10, saturation: 0.8, brightness: 0.9, alpha: 1).cgColor); c.fill(CGRect(x: 0, y: 0, width: w, height: h)); return c.makeImage()! }
        for n in [2, 5, 10] {
            let photos = (0..<n).map { photo($0, $0 % 2 == 0 ? 400 : 300, $0 % 2 == 0 ? 300 : 400) }
            for scene in Collage.Scene.allCases {
                for shape in [Collage.Shape.square, .story, .wide] {
                    var c = Collage(cut: Cut.suggest(photos.map { Double($0.width) / Double($0.height) }, sheet: shape.ratio).first!, order: Array(0..<n), frames: photos.map { _ in .init() }, shape: shape)
                    c.scene = scene; c.caption = "Summer"; c.aspects = photos.map { Double($0.width) / Double($0.height) }
                    let size = c.size(600), spots = c.spots(size)
                    XCTAssertEqual(spots.count, n, "\(scene) \(n)")
                    for sp in spots { XCTAssertTrue(CGRect(origin: .zero, size: size).insetBy(dx: -1, dy: -1).contains(sp.center), "\(scene) keeps every photo on the sheet"); XCTAssertGreaterThan(sp.window.width, 8) }
                    let a = try XCTUnwrap(c.picture(600) { k, _ in photos[k] }), b = try XCTUnwrap(c.picture(600) { k, _ in photos[k] })
                    XCTAssertEqual(a.width, Int(size.width)); XCTAssertEqual(a.dataProvider?.data as Data?, b.dataProvider?.data as Data?, "\(scene) draws the same every time")
                }
            }
        }
    }
    /// A face stays hidden while it's found, and for a moment after it's lost, then shows again.
    func testFacesAreHiddenAndHeld() throws {
        final class Faces: @unchecked Sendable { let lock = NSLock(); var boxes: [CGRect] = []; func set(_ b: [CGRect]) { lock.withLock { boxes = b } }; func get() -> [CGRect] { lock.withLock { boxes } } }
        let f = Faces(), g = VideoGrader(.init(faces: true)) { _ in f.get() }, board = CIFilter.checkerboardGenerator(); board.width = 4; board.color0 = .white; board.color1 = .black
        let frame = try XCTUnwrap(board.outputImage).cropped(to: CGRect(x: 0, y: 0, width: 400, height: 300))
        func spread(_ i: CIImage, _ r: CGRect) -> Double {
            let c = CIContext(), w = Int(r.width), h = Int(r.height); var px = [UInt8](repeating: 0, count: w * h * 4)
            c.render(i, toBitmap: &px, rowBytes: w * 4, bounds: r, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
            let grey = stride(from: 0, to: px.count, by: 4).map { Double(px[$0]) }, mean = grey.reduce(0, +) / Double(grey.count)
            return (grey.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(grey.count)).squareRoot()
        }
        let face = CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2), middle = CGRect(x: 180, y: 130, width: 40, height: 40), corner = CGRect(x: 0, y: 0, width: 40, height: 40)
        XCTAssertGreaterThan(spread(g.frame(frame, at: 0), middle), 100, "nothing found, nothing hidden")
        f.set([face]); let found = g.frame(frame, at: 1)
        XCTAssertLessThan(spread(found, middle), 20, "the face is smoothed past recognising"); XCTAssertGreaterThan(spread(found, corner), 100, "the rest is left alone")
        f.set([]); XCTAssertLessThan(spread(g.frame(frame, at: 1 + VideoGrader.hold * 0.8), middle), 20, "still hidden just after it's lost")
        XCTAssertGreaterThan(spread(g.frame(frame, at: 1 + VideoGrader.hold * 3), middle), 100, "shown again once it's long gone")
    }
    @MainActor func testVideoTrimMuteAndNoPlace() async throws {
        let u = try await film(), out = URL.temporaryDirectory.appending(path: UUID().uuidString + ".mp4"), quiet = URL.temporaryDirectory.appending(path: UUID().uuidString + ".mp4"); defer { for x in [u, out, quiet] { try? FileManager.default.removeItem(at: x) } }
        let placed = try Data(contentsOf: u).range(of: Data("+38.7223".utf8)); XCTAssertNotNil(placed); try await VideoWork.export(u, to: out, .init(start: 1, end: 2)); let a = AVURLAsset(url: out), d = try await a.load(.duration).seconds, m = try await a.load(.metadata), s = try await a.loadTracks(withMediaType: .audio)
        XCTAssertEqual(d, 1, accuracy: 0.15); XCTAssertEqual(s.count, 1); XCTAssertNil(m.first { $0.identifier?.rawValue.lowercased().contains("location") == true }); XCTAssertNil(try Data(contentsOf: out).range(of: Data("38.7223".utf8)))
        try await VideoWork.export(u, to: quiet, .init(silent: true, size: .small)); let q = try await AVURLAsset(url: quiet).loadTracks(withMediaType: .audio); XCTAssertTrue(q.isEmpty); do { try await VideoWork.export(u, to: URL.temporaryDirectory.appending(path: UUID().uuidString), .init(start: 2, end: 1)); XCTFail() } catch {}
        // The readable working copy is gone afterwards, also when the work fails.
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString); defer { try? FileManager.default.removeItem(at: root) }; let k = KeyManager(root: root, iterations: 1000), id = try Identity(), (z, _) = try k.create(pin: "135790", inboxPublicKey: id.agreement().publicKey.rawRepresentation), v = try VaultStore(root: root, session: z, identity: id), i = try await v.add(.init(url: u, name: "v.mov", type: .quickTimeMovie, deleteAfter: false)), whole = try Data(contentsOf: u)
        let left = try await v.withCopy(of: i) { a, dir in XCTAssertEqual(try Data(contentsOf: a), whole); return dir }; XCTAssertFalse(FileManager.default.fileExists(atPath: left.path)); do { _ = try await v.withCopy(of: i) { _, _ in throw VaultError.damaged }; XCTFail() } catch {}; var given = i; given.restricted = true; do { _ = try await v.withCopy(of: given) { _, _ in 0 }; XCTFail() } catch {}
    }
    @MainActor func testCollageIsSavedIntoTheVault() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString); defer { try? FileManager.default.removeItem(at: root) }; let m = KeyManager(root: root, iterations: 1000), id = try Identity(), (s, _) = try m.create(pin: "135790", inboxPublicKey: id.agreement().publicKey.rawRepresentation), v = try VaultStore(root: root, session: s, identity: id)
        for (w, h) in [(300, 400), (400, 300), (300, 300)] { try await v.add(picture: MediaTools.encode(halves(w, h), quality: 0.9)!, name: "p.heic", type: .heic) }
        let c = CollageModel(v.index.items); try await c.load(v); XCTAssertTrue(c.ready); c.shape(.portrait); c.swap(0, 2); c.c.frames[0].edit[.exposure] = 0.5; let out = try await c.finish(v); XCTAssertEqual([out.width, out.height], [2560, 3200]); XCTAssertEqual(v.index.items.count, 4)
        v.close(); do { _ = try await c.finish(v); XCTFail("nothing may be saved after locking") } catch {}
    }
    @MainActor func testSavingKeepsTheOriginal() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString); defer { try? FileManager.default.removeItem(at: root) }; let m = KeyManager(root: root, iterations: 1000), id = try Identity(), (s, _) = try m.create(pin: "135790", inboxPublicKey: id.agreement().publicKey.rawRepresentation), v = try VaultStore(root: root, session: s, identity: id), d = MediaTools.encode(halves(), quality: 0.9)!
        let a = try v.createAlbum("x"), old = try await v.add(picture: d, name: "a.heic", type: .heic, to: a.id); try v.setFavorite([old.id], true); try v.setNote(old.id, "n")
        let copy = try await v.add(picture: d, name: "a edited.heic", type: .heic, from: v.item(old.id)); XCTAssertNil(v.item(old.id)?.trashedAt); XCTAssertEqual(copy.albumID, a.id); XCTAssertFalse(copy.favorite)
        let new = try await v.add(picture: d, name: "a.heic", type: .heic, from: v.item(old.id), replacing: true); XCTAssertNotNil(v.item(old.id)?.trashedAt); XCTAssertTrue(new.favorite); XCTAssertEqual(new.note, "n"); let back = try await v.data(v.item(old.id)!); XCTAssertEqual(back, d)
        var given = new; given.restricted = true; do { _ = try await v.add(picture: d, name: "x", type: .heic, from: given); XCTFail() } catch {}; do { _ = try await v.add(picture: Data("no".utf8), name: "x", type: .heic); XCTFail() } catch {}
        let n = v.index.items.count; v.close(); do { _ = try await v.add(picture: d, name: "x", type: .heic); XCTFail() } catch {}; XCTAssertEqual(v.index.items.count, n)
    }
}
