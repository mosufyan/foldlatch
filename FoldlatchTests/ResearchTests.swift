import CoreImage
import UIKit
import XCTest
@testable import Foldlatch

/// Captions, the clip's aimed zoom, the collage's soft background and the editor's subject areas.
final class ResearchTests: XCTestCase {
    private func image(_ w: Int, _ h: Int, _ draw: (CGContext) -> Void) -> CGImage {
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!; draw(c); return c.makeImage()!
    }
    private func pixel(_ i: CGImage, _ x: Int, _ y: Int) -> [Int] {
        let c = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.draw(i, in: CGRect(x: -x, y: -(i.height - 1 - y), width: i.width, height: i.height)); let d = c.data!.assumingMemoryBound(to: UInt8.self); return [Int(d[0]), Int(d[1]), Int(d[2])]
    }

    func testCaptionLinesAreShortAndTimed() {
        let said = "Hi there. This is the lease for the flat on Oak Street and it starts in March".split(separator: " ").enumerated().map { (text: String($0.element), at: Double($0.offset) * 0.35, length: 0.3) }
        let lines = Captions.lines(said)
        XCTAssertEqual(lines.first?.text, "Hi there.", "a sentence ends a line")
        XCTAssertTrue(lines.allSatisfy { $0.text.split(separator: " ").count <= 7 && $0.end - $0.start <= 3.4 }, "\(lines)")
        XCTAssertEqual(lines.map(\.text).joined(separator: " "), said.map(\.text).joined(separator: " "), "no word lost or repeated")
        for (a, b) in zip(lines, lines.dropFirst()) { XCTAssertLessThanOrEqual(a.end, b.start + 0.0001, "lines don't overlap") }
        // A long pause starts a new line.
        let gap = Captions.lines([("one", 0, 0.3), ("two", 0.4, 0.3), ("three", 3, 0.3)]); XCTAssertEqual(gap.map(\.text), ["one two", "three"])
        XCTAssertTrue(Captions.lines([]).isEmpty)
    }

    func testCaptionsAreDrawnOnlyWhileSaid() {
        var c = VideoWork.Change(); c.captions = [.init(start: 1, end: 2, text: "Hello")]; XCTAssertTrue(c.redraws)
        let g = VideoGrader(c, faces: { _ in [] }), frame = CIImage(color: .init(red: 0.2, green: 0.6, blue: 0.3)).cropped(to: CGRect(x: 0, y: 0, width: 640, height: 360))
        func band(_ t: Double) -> CIImage { g.frame(frame, at: t).cropped(to: CGRect(x: 0, y: 0, width: 640, height: 80)) }
        let ctx = CIContext(); func dark(_ i: CIImage) -> Bool { var p = [UInt8](repeating: 0, count: 4); let f = CIFilter(name: "CIAreaMinimum", parameters: [kCIInputImageKey: i, kCIInputExtentKey: CIVector(cgRect: i.extent)])!.outputImage!; ctx.render(f, toBitmap: &p, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil); return Int(p[1]) < 55 }
        XCTAssertFalse(dark(band(0.5)), "nothing before the words are said"); XCTAssertTrue(dark(band(1.5)), "the caption shows while it's said"); XCTAssertFalse(dark(band(2.5)))
        // A saved film starts at the trim, so its clock is shifted.
        c.start = 1; let saved = VideoGrader(c, faces: { _ in [] }, trimmed: true); XCTAssertTrue(dark(saved.frame(frame, at: 0.5).cropped(to: CGRect(x: 0, y: 0, width: 640, height: 80))))
    }

    func testClipZoomAimsAtTheSubject() throws {
        // A bright object on the right of a plain picture.
        let i = image(800, 600) { c in c.setFillColor(gray: 0.35, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: 800, height: 600)); c.setFillColor(red: 0.95, green: 0.2, blue: 0.2, alpha: 1); c.fillEllipse(in: CGRect(x: 560, y: 250, width: 140, height: 140)) }
        guard let f = ClipPainter.focus(i) else { throw XCTSkip("Saliency isn't available here") }
        XCTAssertGreaterThan(f.x, 0.55, "\(f)"); XCTAssertTrue((0.2...0.8).contains(f.y))
        XCTAssertNil(ClipPainter.focus(image(400, 300) { c in c.setFillColor(gray: 0.5, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: 400, height: 300)) }).flatMap { $0 == CGPoint(x: 0.5, y: 0.5) ? $0 : nil } ?? nil)
    }

    func testCollageSoftBackground() throws {
        let red = image(300, 300) { c in c.setFillColor(red: 0.9, green: 0.1, blue: 0.1, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: 300, height: 300)) }
        let blue = image(300, 300) { c in c.setFillColor(red: 0.1, green: 0.2, blue: 0.9, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: 300, height: 300)) }
        var c = Collage(cut: Cut.suggest([1, 1], sheet: 1).first!, order: [0, 1], frames: [.init(), .init()], shape: .square); c.gap = 0.08; c.paper = 0xFFFFFF; c.soft = true
        XCTAssertFalse(c.isLight, "words on a photo background are light")
        let out = try XCTUnwrap(c.picture(400) { k, _ in [red, blue][k] }), corner = pixel(out, 3, 3)
        XCTAssertGreaterThan(corner[0], corner[2], "the gap shows the first photo, softened: \(corner)"); XCTAssertLessThan(corner[0], 230, "and dimmed")
        c.soft = false; let plain = try XCTUnwrap(c.picture(400) { k, _ in [red, blue][k] }); near(pixel(plain, 3, 3), [255, 255, 255])
    }
    private func near(_ a: [Int], _ b: [Int], line: UInt = #line) { XCTAssertTrue(zip(a, b).allSatisfy { abs($0 - $1) <= 6 }, "\(a) is not \(b)", line: line) }

    func testEmptyMaskMeansNothingFound() {
        XCTAssertTrue(PhotoRenderer.empty(CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 64, height: 64))))
        let some = CIImage(color: .white).cropped(to: CGRect(x: 10, y: 10, width: 8, height: 8)).composited(over: CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 64, height: 64)))
        XCTAssertFalse(PhotoRenderer.empty(some))
    }
    func testCaptionSitsAboveABottomTitle() {
        var c = VideoWork.Change(); c.words = "Lisbon, June"; c.place = .bottom; c.captions = [.init(start: 0, end: 5, text: "Hello there")]
        let frame = CIImage(color: .init(red: 0.2, green: 0.6, blue: 0.3)).cropped(to: CGRect(x: 0, y: 0, width: 640, height: 360))
        let both = VideoGrader(c, faces: { _ in [] }).frame(frame, at: 1); c.captions = []; let title = VideoGrader(c, faces: { _ in [] }).frame(frame, at: 1)
        // Where the two differ is the caption; it must start above where the title ends.
        let ctx = CIContext(); func rows(_ i: CIImage) -> [Bool] { (0..<360).map { y in var p = [UInt8](repeating: 0, count: 4); ctx.render(i, toBitmap: &p, rowBytes: 4, bounds: CGRect(x: 320, y: y, width: 1, height: 1), format: .RGBA8, colorSpace: nil); return p[1] < 55 } }
        let a = rows(both), b = rows(title), firstCaption = (0..<360).first { a[$0] && !b[$0] } ?? 0, lastTitle = (0..<360).last { b[$0] } ?? 0
        XCTAssertGreaterThan(firstCaption, 0); XCTAssertGreaterThanOrEqual(firstCaption, lastTitle - 2, "caption from \(firstCaption), title up to \(lastTitle)")
    }
    func testBlurAreaAndSubjectThatIsntFound() throws {
        // Stripes, so a blur shows.
        let i = image(400, 300) { c in for x in stride(from: 0, to: 400, by: 8) { c.setFillColor(gray: (x / 8) % 2 == 0 ? 0 : 1, alpha: 1); c.fill(CGRect(x: x, y: 0, width: 8, height: 300)) } }
        let r = PhotoRenderer(i); var e = PhotoEdit(); var a = Area(radius: 0.8); a.blur = 1; e.areas = [a]
        let soft = try XCTUnwrap(PhotoRenderer.context.createCGImage(r.render(e), from: CGRect(x: 0, y: 0, width: 400, height: 300)))
        let p = pixel(soft, 200, 150)[0]; XCTAssertTrue((40...215).contains(p), "the middle is blurred to grey: \(p)")
        // A plain picture has no subject: nothing changes rather than everything.
        let flat = image(200, 200) { c in c.setFillColor(gray: 0.5, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: 200, height: 200)) }
        var s = Area(light: 1); s.subject = true; var f = PhotoEdit(); f.areas = [s]
        let out = try XCTUnwrap(PhotoRenderer.context.createCGImage(PhotoRenderer(flat).render(f), from: CGRect(x: 0, y: 0, width: 200, height: 200)))
        let same = try XCTUnwrap(PhotoRenderer.context.createCGImage(PhotoRenderer(flat).render(PhotoEdit()), from: CGRect(x: 0, y: 0, width: 200, height: 200)))
        XCTAssertLessThanOrEqual(abs(pixel(out, 100, 100)[0] - pixel(same, 100, 100)[0]), 3)
    }
}
