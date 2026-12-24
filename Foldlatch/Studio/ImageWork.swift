import CoreGraphics
import UniformTypeIdentifiers

/// Smaller, resized and converted photos, made on the phone. The new copy holds only the picture: no place, camera or date.
enum ImageWork {
    /// Longest side at most `side` points. Never made larger.
    static func scaled(_ i: CGImage, side: CGFloat) -> CGImage? {
        let k = min(1, side / CGFloat(max(i.width, i.height))); if k >= 1 { return i }
        let w = max(1, Int((CGFloat(i.width) * k).rounded())), h = max(1, Int((CGFloat(i.height) * k).rounded()))
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: i.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.interpolationQuality = .high; c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h)); return c.makeImage()
    }
    static func convert(_ i: CGImage, type: UTType, side: CGFloat? = nil, quality: Double = 0.85) -> Data? {
        guard let s = side.map({ scaled(i, side: $0) }) ?? i else { return nil }; return MediaTools.encode(s, type: type, quality: quality)
    }
    /// The best copy that is no bigger than `bytes`, for forms that limit the size. Quality goes down first, then the size.
    static func fit(_ i: CGImage, under bytes: Int, type: UTType) -> Data? {
        var picture = i
        for _ in 0..<12 {
            for q in type == .png ? [1.0] : [0.85, 0.72, 0.6, 0.48, 0.38] { if let d = MediaTools.encode(picture, type: type, quality: q), d.count <= bytes { return d } }
            let side = CGFloat(max(picture.width, picture.height)) * 0.78; guard side >= 240, let s = scaled(picture, side: side) else { return nil }; picture = s
        }
        return nil
    }
}
