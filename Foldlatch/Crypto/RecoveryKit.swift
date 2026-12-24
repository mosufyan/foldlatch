import SwiftUI
import UIKit

/// A printable page with the recovery key, for people who would rather print or file it than copy it out by hand.
/// It is made only when asked, kept in the protected temporary folder, and removed once it has been saved or sent.
enum RecoveryKit {
    static let name = "Foldlatch Recovery Key.pdf"

    /// A branded page: the night-blue band and logo of the app, the key on cream paper, and plain advice.
    @MainActor static func pdf(_ key: RecoveryKey, made: Date = .now) -> Data {
        let page = CGRect(x: 0, y: 0, width: 612, height: 792), left: CGFloat = 56, width = page.width - left * 2
        let ink = UIColor(red: 0.11, green: 0.11, blue: 0.23, alpha: 1), soft = UIColor(red: 0.34, green: 0.35, blue: 0.47, alpha: 1)
        let night = UIColor(red: 0.10, green: 0.10, blue: 0.21, alpha: 1), dusk = UIColor(red: 0.17, green: 0.18, blue: 0.34, alpha: 1)
        let coral = UIColor(red: 0.82, green: 0.27, blue: 0.23, alpha: 1), peach = UIColor(red: 1.0, green: 0.62, blue: 0.50, alpha: 1), cream = UIColor(red: 0.97, green: 0.95, blue: 0.92, alpha: 1)
        func serif(_ size: CGFloat, _ w: UIFont.Weight = .semibold) -> UIFont { UIFont.systemFont(ofSize: size, weight: w).withDesign(.serif) }
        @discardableResult func text(_ s: String, _ font: UIFont, _ color: UIColor, x: CGFloat = left, at y: CGFloat, width w: CGFloat = width, spacing: CGFloat = 4, align: NSTextAlignment = .left) -> CGFloat {
            let style = NSMutableParagraphStyle(); style.lineSpacing = spacing; style.alignment = align
            let a = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
            let h = ceil(a.boundingRect(with: CGSize(width: w, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height)
            a.draw(with: CGRect(x: x, y: y, width: w, height: h), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil); return y + h
        }
        let mark: UIImage? = { let r = ImageRenderer(content: FoldMark(size: 64)); r.scale = 6; return r.uiImage }()
        let date = made.formatted(date: .long, time: .omitted)
        let format = UIGraphicsPDFRendererFormat(); format.documentInfo = [kCGPDFContextTitle as String: "Foldlatch recovery key", kCGPDFContextCreator as String: "Foldlatch"]
        return UIGraphicsPDFRenderer(bounds: page, format: format).pdfData { c in
            c.beginPage(); let g = c.cgContext
            // The band across the top, in the app's night blue, with a folded corner like the logo's sheet.
            let band = CGRect(x: 0, y: 0, width: page.width, height: 178)
            g.saveGState(); g.addRect(band); g.clip()
            g.drawLinearGradient(CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [dusk.cgColor, night.cgColor] as CFArray, locations: [0, 1])!, start: .zero, end: CGPoint(x: 0, y: band.maxY), options: [])
            g.restoreGState()
            let fold = UIBezierPath(); fold.move(to: CGPoint(x: page.width - 56, y: 0)); fold.addLine(to: CGPoint(x: page.width, y: 56)); fold.addLine(to: CGPoint(x: page.width - 56, y: 56)); fold.close(); peach.withAlphaComponent(0.9).setFill(); fold.fill()
            mark?.draw(in: CGRect(x: left, y: 44, width: 64, height: 64))
            text("Foldlatch", serif(30), .white, x: left + 82, at: 46, width: 300)
            text("Recovery key", .systemFont(ofSize: 15, weight: .medium), peach, x: left + 84, at: 86, width: 300)
            text("Highly restricted, highly confidential, highly secure, end-to-end encrypted, and completely private.", .systemFont(ofSize: 10.5), .white.withAlphaComponent(0.7), at: 136, width: width)
            // What this is.
            var y = text("Your way back in", serif(22), ink, at: 210) + 6
            y = text("Made on \(date). If you forget your PIN or lose your phone, this key is the only way back into your vault. Foldlatch has no copy and can’t make a new one for you.", .systemFont(ofSize: 12), soft, at: y, spacing: 4) + 22
            // The key itself, on cream paper with a coral edge.
            let style = NSMutableParagraphStyle(); style.lineSpacing = 12; style.alignment = .center
            let groups = key.text.split(separator: "-").map(String.init), lines = stride(from: 0, to: groups.count, by: 5).map { groups[$0..<min($0 + 5, groups.count)].joined(separator: "-") }
            let k = NSAttributedString(string: lines.joined(separator: "-\n"), attributes: [.font: UIFont.monospacedSystemFont(ofSize: 19, weight: .semibold), .foregroundColor: ink, .paragraphStyle: style, .kern: 1.2])
            let kh = ceil(k.boundingRect(with: CGSize(width: width - 64, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height)
            let card = CGRect(x: left, y: y, width: width, height: kh + 56)
            g.saveGState(); g.setShadow(offset: CGSize(width: 0, height: 3), blur: 10, color: UIColor.black.withAlphaComponent(0.12).cgColor); cream.setFill(); UIBezierPath(roundedRect: card, cornerRadius: 14).fill(); g.restoreGState()
            g.saveGState(); UIBezierPath(roundedRect: card, cornerRadius: 14).addClip(); coral.setFill(); UIRectFill(CGRect(x: card.minX, y: card.minY, width: 6, height: card.height)); g.restoreGState()
            k.draw(with: CGRect(x: left + 32, y: y + 28, width: width - 64, height: kh), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            y = card.maxY + 34
            // Advice, each with a coral dot.
            y = text("Keep it safe", serif(16), ink, at: y) + 10
            for line in ["Anyone who has this key can open your vault. Keep it where only you can reach it.",
                         "Print it and file it with your important papers, or keep it on a drive you hold. Don’t email it, message it, photograph it or keep it in cloud storage.",
                         "When you make a new recovery key in Settings, this one stops working. Destroy this page then.",
                         "To use it: on the lock screen tap Forgot PIN, then type the key. Upper or lower case both work."] {
                coral.setFill(); UIBezierPath(ovalIn: CGRect(x: left + 2, y: y + 5, width: 7, height: 7)).fill()
                y = text(line, .systemFont(ofSize: 11.5), ink, x: left + 20, at: y, width: width - 20, spacing: 3) + 9
            }
            y += 18; text("Where I keep this", .systemFont(ofSize: 11, weight: .medium), soft, at: y)
            soft.withAlphaComponent(0.5).setStroke(); let l = UIBezierPath(); l.move(to: CGPoint(x: left + 110, y: y + 13)); l.addLine(to: CGPoint(x: left + width, y: y + 13)); l.lineWidth = 0.8; l.stroke()
            // Footer.
            coral.setFill(); UIRectFill(CGRect(x: left, y: page.height - 62, width: 40, height: 3))
            text("Foldlatch keeps photos, videos, papers and passwords private, on your phone.", .systemFont(ofSize: 9.5), soft, at: page.height - 50, width: width - 150)
            text(Links.site.host() ?? "", .systemFont(ofSize: 9.5, weight: .semibold), coral, at: page.height - 50, align: .right)
        }
    }

    /// Writes the page under its own name in a folder that stays locked while the phone is locked.
    @MainActor static func file(_ key: RecoveryKey) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
        let u = dir.appending(path: name); try pdf(key).write(to: u, options: .completeFileProtection); return u
    }
    static func remove(_ u: URL) { try? FileManager.default.removeItem(at: u.deletingLastPathComponent()) }
}

private extension UIFont { func withDesign(_ d: UIFontDescriptor.SystemDesign) -> UIFont { fontDescriptor.withDesign(d).map { UIFont(descriptor: $0, size: pointSize) } ?? self } }
