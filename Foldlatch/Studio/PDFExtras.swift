import PDFKit
import UIKit
import UniformTypeIdentifiers
import Vision
import WebKit

/// Signing, cropping, numbering, marking, splitting, reading and locking PDFs. Everything runs on the phone.
extension PDFWork {
    /// Something added on top of a page: typed words, a date, or a signature. The frame is a share of the page as shown, from the top left.
    struct Mark: Identifiable, Equatable, Sendable { var id = UUID(); var frame: CGRect; var text: String?; var ink: Data? }
    /// Choices for the whole file.
    struct Extras: Equatable, Sendable {
        var numbers = false, watermark = "", password = ""
        /// Words to black out, separated by commas, and whether to black out every email address, phone number and long number too.
        var redact = "", redactDetails = false
        /// Draw every page again so the file keeps no author, form fields, comments, attachments or scripts.
        var clean = true
        var hides: [String] { redact.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { $0.count >= 2 } }
        var decorates: Bool { clean || numbers || redactDetails || !hides.isEmpty || !watermark.trimmingCharacters(in: .whitespaces).isEmpty }
    }
    static let ink = UIColor(red: 0.07, green: 0.12, blue: 0.36, alpha: 1)

    /// Draws each page again with what was added: crops, writing, signatures, page numbers and a watermark.
    /// Pages stay as they were underneath, so text that could be selected still can.
    static func decorate(_ d: Data, _ pages: [Page], _ x: Extras) -> Data? {
        guard x.decorates || pages.contains(where: { $0.crop != nil || !$0.marks.isEmpty }) else { return d }
        guard let doc = PDFDocument(data: d), doc.pageCount == pages.count else { return nil }
        let out = NSMutableData(); var box = CGRect.zero
        guard let consumer = CGDataConsumer(data: out), let ctx = CGContext(consumer: consumer, mediaBox: &box, [kCGPDFContextCreator: "Foldlatch"] as CFDictionary) else { return nil }
        for (n, p) in pages.enumerated() { let ok: Bool = autoreleasepool {
            guard let page = doc.page(at: n) else { return false }
            // Comments, stamps and form fields go: they could hold the very words being hidden, and they're hidden data too.
            if x.clean || !x.hides.isEmpty || x.redactDetails { for a in page.annotations { page.removeAnnotation(a) } }
            let b = page.bounds(for: .cropBox), full = page.rotation % 180 == 0 ? b.size : CGSize(width: b.height, height: b.width)
            let c = (p.crop ?? CGRect(x: 0, y: 0, width: 1, height: 1)).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            let cut = CGRect(x: c.minX * full.width, y: c.minY * full.height, width: c.width * full.width, height: c.height * full.height)
            guard cut.width >= 1, cut.height >= 1 else { return false }
            var media = CGRect(origin: .zero, size: cut.size); ctx.beginPage(mediaBox: &media)
            ctx.saveGState(); ctx.translateBy(x: -cut.minX, y: -(full.height - cut.maxY))
            let hide = (x.hides.isEmpty && !x.redactDetails) ? [] : secrets(page, full, x.hides, details: x.redactDetails)
            if hide.isEmpty { page.draw(with: .cropBox, to: ctx) }
            else { guard let flat = blackedOut(page, full, hide) else { return false }; ctx.interpolationQuality = .high; ctx.draw(flat, in: CGRect(origin: .zero, size: full)) }
            ctx.restoreGState()
            ctx.saveGState(); ctx.translateBy(x: 0, y: cut.height); ctx.scaleBy(x: 1, y: -1); ctx.translateBy(x: -cut.minX, y: -cut.minY); UIGraphicsPushContext(ctx)
            for m in p.marks { let r = CGRect(x: m.frame.minX * full.width, y: m.frame.minY * full.height, width: m.frame.width * full.width, height: m.frame.height * full.height); draw(m, in: r) }
            let w = x.watermark.trimmingCharacters(in: .whitespacesAndNewlines); if !w.isEmpty { watermark(w, over: cut) }
            if x.numbers { number(n + 1, of: pages.count, under: cut) }
            UIGraphicsPopContext(); ctx.restoreGState(); ctx.endPage(); return true
        }; if !ok { return nil } }
        ctx.closePDF(); return out as Data
    }
    /// Where the words to hide sit on a page, in the page as drawn (from the bottom left). Pages that are only a picture, such as scans, are read on the phone.
    static func secrets(_ page: PDFPage, _ full: CGSize, _ words: [String], details: Bool) -> [CGRect] {
        var out: [CGRect] = []
        let detector = details ? try? NSDataDetector(types: NSTextCheckingResult.CheckingType.phoneNumber.rawValue | NSTextCheckingResult.CheckingType.link.rawValue) : nil
        let long = details ? try? NSRegularExpression(pattern: #"\b(?:\d[ -]?){6,}\d\b"#) : nil
        func ranges(_ s: String) -> [NSRange] {
            let ns = s as NSString; var r: [NSRange] = []
            for w in words {
                // Any spacing or line break between words still matches, so "Ana Lima" is found when the page breaks it over two lines.
                let pattern = w.split(whereSeparator: \.isWhitespace).map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: #"[\s\-]*"#)
                (try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]))?.enumerateMatches(in: s, range: NSRange(location: 0, length: ns.length)) { m, _, _ in if let m { r.append(m.range) } }
            }
            let all = NSRange(location: 0, length: ns.length)
            detector?.enumerateMatches(in: s, range: all) { m, _, _ in if let m { r.append(m.range) } }
            long?.enumerateMatches(in: s, range: all) { m, _, _ in if let m { r.append(m.range) } }
            return r
        }
        let text = page.string ?? "", t = page.transform(for: .cropBox)
        for r in ranges(text) { guard let sel = page.selection(for: r) else { continue }
            for line in sel.selectionsByLine() { let b = line.bounds(for: page); if !b.isEmpty { out.append(b.applying(t)) } } }
        // The picture of the page is read too, so scanned parts and pictures of text are found even when the page also has typed words.
        if let i = image(page, side: 2400) {
            let q = VNRecognizeTextRequest(); q.recognitionLevel = .accurate; q.usesLanguageCorrection = false; try? VNImageRequestHandler(cgImage: i).perform([q])
            for o in q.results ?? [] { guard let c = o.topCandidates(1).first else { continue }
                for r in ranges(c.string) { guard let range = Range(r, in: c.string), let box = try? c.boundingBox(for: range)?.boundingBox else { continue }
                    out.append(CGRect(x: box.minX * full.width, y: box.minY * full.height, width: box.width * full.width, height: box.height * full.height)) } }
        }
        return out
    }
    /// The page turned into a picture with the boxes painted over, so the hidden words are gone from the file, not just covered.
    static func blackedOut(_ page: PDFPage, _ full: CGSize, _ boxes: [CGRect]) -> CGImage? {
        // About 220 dots per inch, but never more than 24 million pixels, so a poster-sized page can't run the phone out of memory.
        let k: CGFloat = min(220 / 72, sqrt(24_000_000 / max(1, full.width * full.height))), w = Int(full.width * k), h = Int(full.height * k)
        guard w > 0, h > 0, let g = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        g.setFillColor(UIColor.white.cgColor); g.fill(CGRect(x: 0, y: 0, width: w, height: h)); g.scaleBy(x: k, y: k)
        page.draw(with: .cropBox, to: g)
        g.setFillColor(UIColor.black.cgColor); for b in boxes { g.fill(b.insetBy(dx: -1.5, dy: -1.5)) }
        return g.makeImage()
    }
    private static func draw(_ m: Mark, in r: CGRect) {
        if let ink = m.ink, let i = UIImage(data: ink) { i.draw(in: r); return }
        guard let t = m.text, !t.isEmpty else { return }
        (t as NSString).draw(in: r.insetBy(dx: 0, dy: -r.height * 0.2), withAttributes: [.font: UIFont.systemFont(ofSize: r.height * 0.78), .foregroundColor: ink])
    }
    /// Says across the whole page what a copy is for, so it can't simply be cropped away.
    private static func watermark(_ w: String, over r: CGRect) {
        let size = max(12, min(r.width, r.height) / 11), a: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: size, weight: .semibold), .foregroundColor: UIColor(white: 0.35, alpha: 0.22)]
        let s = (w as NSString).size(withAttributes: a), step = CGSize(width: s.width + size * 2, height: size * 3.2), g = UIGraphicsGetCurrentContext()
        g?.saveGState(); g?.clip(to: r); g?.translateBy(x: r.midX, y: r.midY); g?.rotate(by: -.pi / 6)
        let reach = hypot(r.width, r.height) / 2 + step.width
        var y = -reach, row = 0; while y < reach { var x = -reach + (row % 2 == 0 ? 0 : step.width / 2); while x < reach { (w as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: a); x += step.width }; y += step.height; row += 1 }
        g?.restoreGState()
    }
    private static func number(_ n: Int, of all: Int, under r: CGRect) {
        let size = max(8, min(11, r.width / 50)), a: [NSAttributedString.Key: Any] = [.font: UIFont.monospacedDigitSystemFont(ofSize: size, weight: .regular), .foregroundColor: UIColor(white: 0.25, alpha: 1)]
        let t = "\(n) of \(all)" as NSString, s = t.size(withAttributes: a); t.draw(at: CGPoint(x: r.midX - s.width / 2, y: r.maxY - s.height - max(10, r.height * 0.025)), withAttributes: a)
    }

    /// Locks the file with a password, using AES-256 (PDF 2.0). Whoever receives it needs the password to open it.
    /// Never falls back to a weaker lock: if the file can't be locked properly, nothing is saved.
    /// Characters every PDF reader turns into the same bytes. Apple's reader handles accents and emoji differently from the standard.
    static func readable(_ password: String) -> Bool { !password.isEmpty && password.unicodeScalars.allSatisfy { (0x20...0x7E).contains($0.value) } }
    static func protect(_ d: Data, password: String) -> Data? {
        guard readable(password), let p = PDFDocument(data: d) else { return nil }
        p.documentAttributes = [:]
        guard let plain = p.dataRepresentation(), let locked = try? PDFLock256.lock(plain, password: password), PDFDocument(data: locked)?.isLocked == true else { return nil }
        return locked
    }
    /// One file per page.
    static func split(_ d: Data) -> [Data]? {
        guard let p = PDFDocument(data: d) else { return nil }
        return (0..<p.pageCount).compactMap { n in autoreleasepool { guard let q = p.page(at: n)?.copy() as? PDFPage else { return nil }; let one = PDFDocument(); one.insert(q, at: 0); one.documentAttributes = [:]; return one.dataRepresentation() } }
    }
    /// One picture per page.
    static func pictures(_ d: Data, side: CGFloat = 2400) -> [Data]? {
        guard let p = PDFDocument(data: d) else { return nil }
        let all = (0..<p.pageCount).compactMap { n in autoreleasepool { p.page(at: n).flatMap { image($0, side: side) }.flatMap { MediaTools.encode($0, type: .jpeg, quality: 0.9) } } }
        return all.count == p.pageCount ? all : nil
    }
    /// The words on every page. Pages that are only a picture, such as scans, are read on the phone.
    static func text(_ d: Data) -> String {
        guard let p = PDFDocument(data: d) else { return "" }
        return (0..<p.pageCount).map { n -> String in autoreleasepool {
            guard let page = p.page(at: n) else { return "" }
            let s = (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines); if s.count >= 20 { return s }
            guard let i = image(page, side: 2400) else { return s }
            let r = VNRecognizeTextRequest(); r.recognitionLevel = .accurate; r.usesLanguageCorrection = true; r.automaticallyDetectsLanguage = true
            try? VNImageRequestHandler(cgImage: i).perform([r])
            let read = (r.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n"); return read.isEmpty ? s : read
        } }.enumerated().filter { !$0.element.isEmpty }.map { p.pageCount > 1 ? "Page \($0.offset + 1)\n\($0.element)" : $0.element }.joined(separator: "\n\n")
    }

    // MARK: Office files

    static let office: [UTType] = ["org.openxmlformats.wordprocessingml.document", "com.microsoft.word.doc", "org.openxmlformats.spreadsheetml.sheet", "com.microsoft.excel.xls",
                                   "org.openxmlformats.presentationml.presentation", "com.microsoft.powerpoint.ppt", "public.rtf"].compactMap { UTType($0) }
    static func isOffice(_ t: UTType) -> Bool { office.contains { t.conforms(to: $0) } }
}

/// Turns Word, Excel, PowerPoint and RTF files into PDF with the phone's own viewer. Nothing is fetched from anywhere:
/// every address except the file itself is blocked, and no script runs.
@MainActor final class OfficePrinter: NSObject, WKNavigationDelegate {
    private var done: CheckedContinuation<Void, Error>?
    private static let offline = #"[{"trigger":{"url-filter":".*"},"action":{"type":"block"}},{"trigger":{"url-filter":"^file:"},"action":{"type":"ignore-previous-rules"}}]"#

    static func pdf(_ file: URL) async throws -> Data {
        let rules = try await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "foldlatch-offline", encodedContentRuleList: offline)
        let c = WKWebViewConfiguration(); c.websiteDataStore = .nonPersistent(); c.defaultWebpagePreferences.allowsContentJavaScript = false; if let rules { c.userContentController.add(rules) }
        let page = CGSize(width: 595, height: 842), w = WKWebView(frame: CGRect(origin: .zero, size: page), configuration: c), me = OfficePrinter(); w.navigationDelegate = me
        try await withCheckedThrowingContinuation { (k: CheckedContinuation<Void, Error>) in me.done = k; w.loadFileURL(file, allowingReadAccessTo: file) }
        try await Task.sleep(for: .milliseconds(600))
        let r = Pages(paper: CGRect(origin: .zero, size: page)); r.addPrintFormatter(w.viewPrintFormatter(), startingAtPageAt: 0)
        let out = NSMutableData(); UIGraphicsBeginPDFContextToData(out, r.paperRect, [kCGPDFContextCreator as String: "Foldlatch"])
        for n in 0..<r.numberOfPages { UIGraphicsBeginPDFPage(); r.drawPage(at: n, in: UIGraphicsGetPDFContextBounds()) }
        UIGraphicsEndPDFContext(); w.stopLoading()
        guard r.numberOfPages > 0, PDFDocument(data: out as Data)?.pageCount ?? 0 > 0 else { throw VaultError.unsupported }
        return out as Data
    }
    nonisolated func webView(_ w: WKWebView, didFinish n: WKNavigation!) { Task { @MainActor in done?.resume(); done = nil } }
    nonisolated func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { Task { @MainActor in done?.resume(throwing: e); done = nil } }
    nonisolated func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { Task { @MainActor in done?.resume(throwing: e); done = nil } }
    private final class Pages: UIPrintPageRenderer {
        let paper: CGRect
        init(paper: CGRect) { self.paper = paper }
        override var paperRect: CGRect { paper }
        override var printableRect: CGRect { paper.insetBy(dx: 40, dy: 44) }
    }
}
