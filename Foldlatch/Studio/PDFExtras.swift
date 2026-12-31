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
        private var typed: [String] { redact.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty } }
        var hides: [String] { typed.filter { $0.count >= 2 } }
        /// A single letter or digit would black out half the page, so it's never looked for. The person is told.
        var tooShort: [String] { typed.filter { $0.count < 2 } }
        /// Only what this kind of file shows a choice for, so nothing chosen earlier and now out of sight ends up in it.
        func fitted(to o: PDFOutput) -> Extras {
            var x = self; if o == .words { x.numbers = false; x.watermark = "" }; if !o.isPDF { x.password = "" }; return x
        }
        var decorates: Bool { clean || numbers || redactDetails || !hides.isEmpty || !watermark.trimmingCharacters(in: .whitespaces).isEmpty }
    }
    static let ink = UIColor(red: 0.07, green: 0.12, blue: 0.36, alpha: 1)

    /// What a person sees on a page, rather than what hides behind it: filled-in answers, typed notes, drawings, stamps and highlights.
    /// Comment bubbles, links, attachments and anything marked hidden aren't in the list.
    private static func shows(_ a: PDFAnnotation) -> Bool {
        let t = (a.type ?? "").replacingOccurrences(of: "/", with: "")
        return a.shouldDisplay && ["Widget", "FreeText", "Ink", "Stamp", "Highlight", "Underline", "StrikeOut", "Squiggly", "Line", "Square", "Circle", "Polygon", "PolyLine"].contains(t)
    }
    /// The page with its answers and notes made part of its text, so words in them can be searched for like any others.
    /// Made the way up it was written, whichever way it's turned now, because sideways text is read out of order.
    private static func settled(_ page: PDFPage) -> PDFDocument? {
        let turned = page.rotation; page.rotation = 0; defer { page.rotation = turned }
        let out = NSMutableData(); var box = CGRect(origin: .zero, size: page.bounds(for: .cropBox).size)
        guard let consumer = CGDataConsumer(data: out), let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        ctx.beginPage(mediaBox: &box); page.draw(with: .cropBox, to: ctx); ctx.endPage(); ctx.closePDF()
        let d = PDFDocument(data: out as Data); d?.page(at: 0)?.rotation = turned; return d
    }

    /// Draws each page again with what was added: crops, writing, signatures, page numbers and a watermark.
    /// Pages stay as they were underneath, so text that could be selected still can. Cropped pages, and pages with words blacked out,
    /// become pictures, so what was left out isn't in the file at all.
    static func decorate(_ d: Data, _ pages: [Page], _ x: Extras, _ kind: Kind = .keep) -> Data? { finish(d, pages, x, kind)?.data }
    /// Also says which words to black out weren't found on any page.
    static func finish(_ d: Data, _ pages: [Page], _ x: Extras, _ kind: Kind = .keep) -> (data: Data, missing: [String])? {
        guard x.decorates || pages.contains(where: { $0.crop != nil || !$0.marks.isEmpty }) else { return (d, x.tooShort) }
        var found: Set<String> = []; let hiding = !x.hides.isEmpty || x.redactDetails
        guard let doc = PDFDocument(data: d), doc.pageCount == pages.count else { return nil }
        let out = NSMutableData(); var box = CGRect.zero
        guard let consumer = CGDataConsumer(data: out), let ctx = CGContext(consumer: consumer, mediaBox: &box, [kCGPDFContextCreator: "Foldlatch"] as CFDictionary) else { return nil }
        for (n, p) in pages.enumerated() { let ok: Bool = autoreleasepool {
            guard let page = doc.page(at: n) else { return false }
            // Comments and links go. Answers and drawings stay, as part of the page: only what they look like is drawn again, never the data behind them.
            if x.clean || hiding { for a in page.annotations where !shows(a) { page.removeAnnotation(a) } }
            let b = page.bounds(for: .cropBox), full = page.rotation % 180 == 0 ? b.size : CGSize(width: b.height, height: b.width)
            let c = (p.crop ?? CGRect(x: 0, y: 0, width: 1, height: 1)).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            let cut = CGRect(x: c.minX * full.width, y: c.minY * full.height, width: c.width * full.width, height: c.height * full.height)
            guard cut.width >= 1, cut.height >= 1 else { return false }
            var media = CGRect(origin: .zero, size: cut.size); ctx.beginPage(mediaBox: &media)
            ctx.saveGState(); ctx.translateBy(x: -cut.minX, y: -(full.height - cut.maxY))
            let hide = hiding ? secrets(page, full, x.hides, details: x.redactDetails) : (boxes: [], found: []); found.formUnion(hide.found)
            if hide.boxes.isEmpty, p.crop == nil { page.draw(with: .cropBox, to: ctx) }
            else {
                let part = CGRect(x: cut.minX, y: full.height - cut.maxY, width: cut.width, height: cut.height)
                guard let flat = blackedOut(page, part, hide.boxes, kind) else { return false }; ctx.interpolationQuality = .high; ctx.draw(flat, in: part)
            }
            ctx.restoreGState()
            ctx.saveGState(); ctx.translateBy(x: 0, y: cut.height); ctx.scaleBy(x: 1, y: -1); ctx.translateBy(x: -cut.minX, y: -cut.minY); UIGraphicsPushContext(ctx)
            for m in p.marks { let r = CGRect(x: m.frame.minX * full.width, y: m.frame.minY * full.height, width: m.frame.width * full.width, height: m.frame.height * full.height); draw(m, in: r) }
            let w = x.watermark.trimmingCharacters(in: .whitespacesAndNewlines); if !w.isEmpty { watermark(w, over: cut) }
            if x.numbers { number(n + 1, of: pages.count, under: cut) }
            UIGraphicsPopContext(); ctx.restoreGState(); ctx.endPage(); return true
        }; if !ok { return nil } }
        ctx.closePDF(); return (out as Data, x.hides.filter { !found.contains($0) } + x.tooShort)
    }
    /// Text made plain for searching: no accents or capitals, one kind of apostrophe and one kind of dash. `at` gives each letter's place in the original.
    static func plain(_ s: String) -> (text: String, at: [NSRange]) {
        var text = "", at: [NSRange] = [], n = 0
        for c in s {
            let whole = String(c), size = whole.utf16.count; var one = whole
            if let u = c.unicodeScalars.first {
                switch u.value {
                case 0x27, 0x60, 0xB4, 0x2018, 0x2019, 0x201B, 0x02BC, 0x2032: one = "'"
                case 0x2D, 0xAD, 0x2010...0x2015, 0x2212: one = "-"
                case 0xA0, 0x2000...0x200A, 0x202F: one = " "
                // Accents are optional in Latin, Greek and Cyrillic. In other scripts the marks are letters.
                case 0..<0x530, 0x1E00...0x1FFF, 0xFB00...0xFB06: one = whole.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
                default: one = whole.folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)
                }
            }
            text += one; at += Array(repeating: NSRange(location: n, length: size), count: one.utf16.count); n += size
        }
        return (text, at)
    }
    /// Finds a word however it was typed. Any spacing or line break between words still matches, so "Ana Lima" is found when the page breaks it over two lines,
    /// and so does a word split by a hyphen at the end of a line.
    static func places(of word: String, in s: (text: String, at: [NSRange])) -> [NSRange] {
        let pattern = plain(word).text.split(whereSeparator: \.isWhitespace).map { w in w.map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: #"(?:-\s*)?"#) }.joined(separator: #"[\s\-]*"#)
        guard !pattern.isEmpty, let r = try? NSRegularExpression(pattern: pattern) else { return [] }
        return r.matches(in: s.text, range: NSRange(location: 0, length: s.at.count)).compactMap { m in m.range.length > 0 ? NSUnionRange(s.at[m.range.location], s.at[m.range.location + m.range.length - 1]) : nil }
    }
    /// Where the words to hide sit on a page, in the page as drawn (from the bottom left), and which of them were there. Pages that are only a picture, such as scans, are read on the phone.
    static func secrets(_ page: PDFPage, _ full: CGSize, _ words: [String], details: Bool) -> (boxes: [CGRect], found: Set<String>) {
        var out: [CGRect] = [], found: Set<String> = []
        let detector = details ? try? NSDataDetector(types: NSTextCheckingResult.CheckingType.phoneNumber.rawValue | NSTextCheckingResult.CheckingType.link.rawValue) : nil
        let long = details ? try? NSRegularExpression(pattern: #"\b(?:\d[ .\-\u00A0\u2010-\u2013]?){6,}\d\b"#) : nil
        func ranges(_ s: String) -> [NSRange] {
            let ns = s as NSString; var r: [NSRange] = []
            let easy = plain(s); for w in words { let p = places(of: w, in: easy); if !p.isEmpty { found.insert(w); r += p } }
            let all = NSRange(location: 0, length: ns.length)
            detector?.enumerateMatches(in: s, range: all) { m, _, _ in if let m { r.append(m.range) } }
            long?.enumerateMatches(in: s, range: all) { m, _, _ in if let m { r.append(m.range) } }
            return r
        }
        func search(_ page: PDFPage) {
            let t = page.transform(for: .cropBox)
            for r in ranges(page.string ?? "") { guard let sel = page.selection(for: r) else { continue }
                for line in sel.selectionsByLine() { let b = line.bounds(for: page); if !b.isEmpty { out.append(b.applying(t)) } } }
        }
        search(page); if !page.annotations.isEmpty, let whole = settled(page) { withExtendedLifetime(whole) { whole.page(at: 0).map(search) } }
        // The picture of the page is read too, so scanned parts and pictures of text are found even when the page also has typed words.
        if let i = image(page, side: 2400) {
            let q = VNRecognizeTextRequest(); q.recognitionLevel = .accurate; q.usesLanguageCorrection = false; try? VNImageRequestHandler(cgImage: i).perform([q])
            // Read as one text, line after line, so a name that runs on to the next line of a scan is found too.
            var text = "", lines: [(from: Int, words: VNRecognizedText)] = []
            for o in q.results ?? [] { if let c = o.topCandidates(1).first { lines.append((text.utf16.count, c)); text += c.string + "\n" } }
            for r in ranges(text) { for l in lines {
                let part = NSIntersectionRange(r, NSRange(location: l.from, length: l.words.string.utf16.count)); guard part.length > 0 else { continue }
                guard let range = Range(NSRange(location: part.location - l.from, length: part.length), in: l.words.string), let box = try? l.words.boundingBox(for: range)?.boundingBox else { continue }
                out.append(CGRect(x: box.minX * full.width, y: box.minY * full.height, width: box.width * full.width, height: box.height * full.height))
            } }
        }
        return (out, found)
    }
    /// Part of the page (from the bottom left) turned into a picture with the boxes painted over, so the hidden words are gone from the file, not just covered.
    /// Only that part is ever drawn, so nothing outside a crop can be in the picture either.
    static func blackedOut(_ page: PDFPage, _ part: CGRect, _ boxes: [CGRect], _ kind: Kind = .keep) -> CGImage? {
        // About 220 dots per inch, but never more than 24 million pixels, so a poster-sized page can't run the phone out of memory.
        let k: CGFloat = min((kind == .small ? 120 : 220) / 72, sqrt(24_000_000 / max(1, part.width * part.height))), w = max(1, Int(part.width * k)), h = max(1, Int(part.height * k))
        guard w > 0, h > 0, let g = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        g.setFillColor(UIColor.white.cgColor); g.fill(CGRect(x: 0, y: 0, width: w, height: h)); g.scaleBy(x: k, y: k); g.translateBy(x: -part.minX, y: -part.minY)
        page.draw(with: .cropBox, to: g)
        g.setFillColor(UIColor.black.cgColor); for b in boxes { g.fill(b.insetBy(dx: -1.5, dy: -1.5)) }
        // Kept as a JPEG inside the file, which is many times smaller than raw pixels.
        guard let i = g.makeImage() else { return nil }
        return MediaTools.encode(i, type: .jpeg, quality: kind == .small ? 0.55 : 0.9).flatMap { UIImage(data: $0)?.cgImage } ?? i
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
        guard let rules = try await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "foldlatch-offline", encodedContentRuleList: offline) else { throw VaultError.unsupported }
        let c = WKWebViewConfiguration(); c.websiteDataStore = .nonPersistent(); c.defaultWebpagePreferences.allowsContentJavaScript = false; c.userContentController.add(rules)
        let page = CGSize(width: 595, height: 842), w = WKWebView(frame: CGRect(origin: .zero, size: page), configuration: c), me = OfficePrinter(); w.navigationDelegate = me
        try await withCheckedThrowingContinuation { (k: CheckedContinuation<Void, Error>) in
            me.done = k; w.loadFileURL(file, allowingReadAccessTo: file)
            // A file the viewer gets stuck on must not keep a readable copy, or the vault, open.
            Task { try? await Task.sleep(for: .seconds(45)); me.done?.resume(throwing: VaultError.unsupported); me.done = nil }
        }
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
    nonisolated func webViewWebContentProcessDidTerminate(_ w: WKWebView) { Task { @MainActor in done?.resume(throwing: VaultError.damaged); done = nil } }
    private final class Pages: UIPrintPageRenderer {
        let paper: CGRect
        init(paper: CGRect) { self.paper = paper }
        override var paperRect: CGRect { paper }
        override var printableRect: CGRect { paper.insetBy(dx: 40, dy: 44) }
    }
}
