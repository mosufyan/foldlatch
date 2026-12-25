import XCTest
import SwiftUI
@testable import Foldlatch

/// Draws every Guide demo on a phone-tall stage, so each can be looked at. Writes pictures only when DEMO_SHEETS names a folder.
@MainActor final class DemoSheetTests: XCTestCase {
    func testEveryDemoDrawsTall() throws {
        let out = ProcessInfo.processInfo.environment["DEMO_SHEETS"]
        for f in Feature.all { for step in 0..<f.steps.count { for (k, p) in [0.3, 0.95].enumerated() {
            let r = ImageRenderer(content: DemoStage(f: f, step: step, p: p, full: true, tall: 413, above: 29, below: 16).environment(\.colorScheme, .light)); r.scale = 2
            let image = try XCTUnwrap(r.uiImage, "\(f.id) step \(step)")
            XCTAssertEqual(image.size.width, 190, accuracy: 1); XCTAssertEqual(image.size.height, 413, accuracy: 1)
            if let out { try image.pngData()?.write(to: URL(fileURLWithPath: out).appendingPathComponent("\(f.id)-\(step)-\(k).png")) }
        } } }
    }
}
