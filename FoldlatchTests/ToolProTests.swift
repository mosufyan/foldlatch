import CoreImage
import Vision
import UIKit
import XCTest
@testable import Foldlatch

/// The deeper tool features: levelling, the brightness spread, and covering ID numbers.
final class ToolProTests: XCTestCase {
    private func scene(tilt degrees: Double) -> CGImage {
        let r = UIGraphicsImageRenderer(size: CGSize(width: 1200, height: 800), format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }())
        return r.image { c in
            let g = c.cgContext; g.translateBy(x: 600, y: 400); g.rotate(by: degrees * .pi / 180)
            UIColor(red: 0.55, green: 0.75, blue: 0.95, alpha: 1).setFill(); g.fill(CGRect(x: -1200, y: -1200, width: 2400, height: 1200))
            UIColor(red: 0.12, green: 0.25, blue: 0.4, alpha: 1).setFill(); g.fill(CGRect(x: -1200, y: 0, width: 2400, height: 1200))
            UIColor.white.setFill(); for k in 0..<12 { g.fill(CGRect(x: -900 + k * 160, y: -30, width: 90, height: 30)) }
        }.cgImage!
    }
    func testLevelFindsTheTiltAndFixesIt() throws {
        let a = try XCTUnwrap(EditorModel.horizon(scene(tilt: 7)), "a tilted horizon is found")
        XCTAssertEqual(abs(a), 7, accuracy: 1.5)
        var e = PhotoEdit(); e.shape.straighten = -a
        let fixed = try XCTUnwrap(PhotoRenderer(scene(tilt: 7)).picture(e, max: 1024))
        XCTAssertLessThan(abs(EditorModel.horizon(fixed) ?? 0), 1.2, "after levelling the horizon is flat")
    }
    func testHistogramShowsClipping() {
        let i = UIGraphicsImageRenderer(size: CGSize(width: 200, height: 100), format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }()).image { c in UIColor.black.setFill(); c.fill(CGRect(x: 0, y: 0, width: 100, height: 100)); UIColor.white.setFill(); c.fill(CGRect(x: 100, y: 0, width: 100, height: 100)) }.cgImage!
        let h = EditorModel.histogram(i)
        XCTAssertEqual(h.count, 64); XCTAssertGreaterThan(h.first!, 0.9); XCTAssertGreaterThan(h.last!, 0.9); XCTAssertEqual(h[32], 0)
    }
    func testIDNumbersCoveredButLastFourShow() throws {
        let i = UIGraphicsImageRenderer(size: CGSize(width: 1400, height: 500), format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }()).image { c in
            UIColor.white.setFill(); c.fill(CGRect(x: 0, y: 0, width: 1400, height: 500))
            ("Card 4111 2222 3333 9876" as NSString).draw(at: CGPoint(x: 60, y: 180), withAttributes: [.font: UIFont.monospacedSystemFont(ofSize: 72, weight: .bold), .foregroundColor: UIColor.black])
        }.cgImage!
        let boxes = CopyMark.sensitive(in: i, numbers: true, faces: false)
        XCTAssertEqual(boxes.count, 1, "one long number found")
        // "4111" starts about a fifth of the way across and "9876" about two thirds: the box covers the first and stops before the last.
        let b = try XCTUnwrap(boxes.first); XCTAssertLessThan(b.minX, 0.22); XCTAssertGreaterThan(b.maxX, 0.55); let q = VNRecognizeTextRequest(); q.recognitionLevel = .accurate; try VNImageRequestHandler(cgImage: i).perform([q])
        let c = try XCTUnwrap(q.results?.first?.topCandidates(1).first), r = try XCTUnwrap(c.string.range(of: "9876")), last = try XCTUnwrap(c.boundingBox(for: r)?.boundingBox)
        XCTAssertLessThanOrEqual(b.maxX, last.minX + 0.006, "the last four stay visible: \(b) \(last)")
        var m = CopyMark(); m.covers = boxes; XCTAssertNotNil(m.draw(on: i, seed: 1))
        m.reference = "ABC234"; XCTAssertTrue(m.line.hasSuffix("ref ABC234"))
    }
    static func read(_ i: CGImage) -> String {
        let r = VNRecognizeTextRequestShim.make(); try? VNImageRequestHandlerShim.perform(r, i); return r.text
    }
}

import Vision
enum VNRecognizeTextRequestShim { static func make() -> Box { Box() } }
final class Box { let q = VNRecognizeTextRequest(); var text: String { (q.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ") } }
enum VNImageRequestHandlerShim { static func perform(_ b: Box, _ i: CGImage) throws { b.q.recognitionLevel = .accurate; b.q.usesLanguageCorrection = false; try VNImageRequestHandler(cgImage: i).perform([b.q]) } }
