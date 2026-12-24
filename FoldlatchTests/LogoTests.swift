import SwiftUI
import XCTest
@testable import Foldlatch

@MainActor final class LogoTests: XCTestCase {
    private func pixels(_ i: CGImage) -> [UInt8] { var d = [UInt8](repeating: 0, count: 512 * 512 * 4); let c = CGContext(data: &d, width: 512, height: 512, bitsPerComponent: 8, bytesPerRow: 2048, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!; c.interpolationQuality = .high; c.draw(i, in: CGRect(x: 0, y: 0, width: 512, height: 512)); return d }

    /// The logo in the app and the icon on the Home Screen are the same drawing, colours and proportions included.
    func testTheLogoIsTheAppIcon() throws {
        let file = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Foldlatch/Assets.xcassets/AppIcon.appiconset/icon.png")
        let icon = pixels(try XCTUnwrap(UIImage(contentsOfFile: file.path)?.cgImage)), k = 512.0 / 2048
        let r = ImageRenderer(content: ZStack { Color(.sRGB, red: 0.11, green: 0.12, blue: 0.24); FoldMark(size: 1252 * k).position(x: 1024 * k, y: 1060 * k) }.frame(width: 512, height: 512)); r.scale = 1; r.proposedSize = .init(width: 512, height: 512)
        let mine = pixels(try XCTUnwrap(r.cgImage)); var off = 0, all = 0
        for y in stride(from: 0, to: 512, by: 2) { for x in stride(from: 0, to: 512, by: 2) { let i = (y * 512 + x) * 4; all += 1; if (0..<3).contains(where: { abs(Int(icon[i + $0]) - Int(mine[i + $0])) > 48 }) { off += 1 } } }
        XCTAssertLessThan(Double(off) / Double(all), 0.01, "\(off) of \(all) points differ")
    }
    func testItKeepsItsShapeAtEverySizeAndInTightSpaces() throws {
        for s in [18.0, 20, 34, 54, 92, 150] {
            let tight = ImageRenderer(content: FoldMark(size: s).frame(width: s / 3, height: s * 2)), free = ImageRenderer(content: FoldMark(size: s)); free.scale = 3; tight.scale = 3
            let i = try XCTUnwrap(free.cgImage); XCTAssertEqual(Double(i.width) / Double(i.height), 1200 / 1252, accuracy: 0.04); XCTAssertNotNil(tight.cgImage)
        }
    }
}
