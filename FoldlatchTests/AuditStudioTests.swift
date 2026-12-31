import AVFoundation
import PDFKit
import UIKit
import Vision
import XCTest
@testable import Foldlatch

/// Defects found in the December audit of the photo, video, PDF and voice tools. Each has a test for what must happen and one for what mustn't.
final class AuditStudioTests: XCTestCase {
    // MARK: Helpers
    private func plain(_ c: UIColor, _ w: Int, _ h: Int, _ draw: ((CGContext) -> Void)? = nil) -> CGImage {
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true; f.preferredRange = .standard
        return UIGraphicsImageRenderer(size: .init(width: w, height: h), format: f).image { x in c.setFill(); x.fill(.init(x: 0, y: 0, width: w, height: h)); draw?(x.cgContext) }.cgImage!
    }
    /// A pixel by its place, from 0 to 1 from the top left.
    private func pixel(_ i: CGImage, _ x: Double, _ y: Double) -> [Int] {
        var p = [UInt8](repeating: 0, count: 4); let c = CGContext(data: &p, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.interpolationQuality = .none; c.draw(i, in: CGRect(x: -Int(x * Double(i.width)), y: -(i.height - 1 - Int(y * Double(i.height))), width: i.width, height: i.height)); return p.prefix(3).map(Int.init)
    }
    private func read(_ i: CGImage) -> String {
        let q = VNRecognizeTextRequest(); q.recognitionLevel = .accurate; q.usesLanguageCorrection = false; try? VNImageRequestHandler(cgImage: i).perform([q])
        return (q.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
    }
    private func page(_ lines: [(String, CGFloat)]) -> PDFDocument {
        PDFDocument(data: UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792)).pdfData { c in c.beginPage(); for (s, y) in lines { (s as NSString).draw(at: CGPoint(x: 60, y: y), withAttributes: [.font: UIFont(name: "Helvetica", size: 18)!]) } })!
    }
    private func made(_ d: PDFDocument, _ x: PDFWork.Extras, crop: CGRect? = nil, kind: PDFWork.Kind = .keep) throws -> (doc: PDFDocument, missing: [String], data: Data) {
        var p = PDFWork.Page(file: 0, page: 0); p.crop = crop
        let o = try XCTUnwrap(PDFWork.finish(try XCTUnwrap(PDFWork.build([p], [d], kind)), [p], x, kind)); return (try XCTUnwrap(PDFDocument(data: o.data)), o.missing, o.data)
    }
    private func seen(_ d: PDFDocument) throws -> String { read(try XCTUnwrap(PDFWork.image(try XCTUnwrap(d.page(at: 0)), side: 1800))) }

    // MARK: PDF: crop
    func testWhatACropLeavesOutIsGoneFromTheFile() throws {
        for kind in PDFWork.Kind.allCases { for hide in ["", "KEEP"] {
            var x = PDFWork.Extras(); x.redact = hide
            let o = try made(page([("KEEP THIS LINE", 80), ("SECRET SALARY 98765", 600)]), x, crop: CGRect(x: 0, y: 0, width: 1, height: 0.4), kind: kind)
            XCTAssertTrue(try seen(o.doc).contains("THIS"), "the kept part still shows"); XCTAssertFalse(o.doc.string?.contains("98765") ?? false)
            // Open the page out again, as anyone with a PDF editor could.
            let p = try XCTUnwrap(o.doc.page(at: 0)), wide = CGRect(x: 0, y: -500, width: 612, height: 900); p.setBounds(wide, for: .mediaBox); p.setBounds(wide, for: .cropBox)
            let again = try XCTUnwrap(PDFDocument(data: try XCTUnwrap(o.doc.dataRepresentation()))); XCTAssertFalse(again.string?.contains("98765") ?? false)
            let all = try seen(again); XCTAssertTrue(all.contains("THIS"), "the check looks at the right place"); XCTAssertFalse(all.contains("98765") || all.contains("SECRET"), "\(kind): \(all)")
        } }
    }
    func testAPageThatIsNotCroppedKeepsSharpText() throws { XCTAssertTrue(try made(page([("Plain words", 80)]), .init()).doc.string?.contains("Plain words") ?? false) }

    // MARK: PDF: answers and notes
    private func form() throws -> PDFDocument {
        let d = page([("Application form. Name:", 80)]), p = try XCTUnwrap(d.page(at: 0))
        let f = PDFAnnotation(bounds: CGRect(x: 300, y: 690, width: 220, height: 24), forType: .widget, withProperties: nil); f.widgetFieldType = .text; f.fieldName = "name"; f.widgetStringValue = "MARIA GOMEZ"; f.font = .systemFont(ofSize: 16); p.addAnnotation(f)
        let t = PDFAnnotation(bounds: CGRect(x: 60, y: 500, width: 300, height: 30), forType: .freeText, withProperties: nil); t.contents = "TYPED NOTE"; t.font = .systemFont(ofSize: 18); t.color = .clear; p.addAnnotation(t)
        let n = PDFAnnotation(bounds: CGRect(x: 10, y: 10, width: 40, height: 40), forType: .text, withProperties: nil); n.contents = "HIDDENCOMMENT"; p.addAnnotation(n)
        return try XCTUnwrap(PDFDocument(data: try XCTUnwrap(d.dataRepresentation())))
    }
    func testFilledInAnswersStayAndCommentsGo() throws {
        let o = try made(try form(), .init()), text = try seen(o.doc)
        XCTAssertTrue(text.contains("MARIA GOMEZ"), text); XCTAssertTrue(text.contains("TYPED NOTE"), text); XCTAssertTrue(o.doc.page(at: 0)?.annotations.isEmpty ?? false, "nothing is left to edit or read behind the page")
        XCTAssertTrue(o.doc.string?.contains("Application form") ?? false, "text stays sharp"); XCTAssertFalse(String(data: o.data, encoding: .isoLatin1)?.contains("HIDDENCOMMENT") ?? true)
    }
    func testWordsInAnAnswerCanBeBlackedOut() throws {
        var x = PDFWork.Extras(); x.redact = "gomez"; let o = try made(try form(), x), text = try seen(o.doc)
        XCTAssertEqual(o.missing, []); XCTAssertFalse(text.contains("GOMEZ"), text); XCTAssertTrue(text.contains("Application"), text); XCTAssertFalse(o.doc.string?.contains("GOMEZ") ?? false)
    }

    // MARK: PDF: finding words
    func testWordsAreFoundHoweverTheyAreWritten() throws {
        func hits(_ w: String, _ s: String) -> [String] { PDFWork.places(of: w, in: PDFWork.plain(s)).map { (s as NSString).substring(with: $0) } }
        XCTAssertEqual(hits("O’Brien", "Sean O'Brien of Cork"), ["O'Brien"]); XCTAssertEqual(hits("O'Brien", "Sean O’Brien"), ["O’Brien"])
        XCTAssertEqual(hits("jose nunez", "👋 José Núñez paid"), ["José Núñez"], "the place is right after an emoji and with accents"); XCTAssertEqual(hits("José", "JOSE"), ["JOSE"]); XCTAssertEqual(hits("Jose\u{301}", "José"), ["José"])
        XCTAssertEqual(hits("Christopher", "by Christo-\npher Maddox"), ["Christo-\npher"]); XCTAssertEqual(hits("Ana Lima", "Ana\nLima"), ["Ana\nLima"])
        XCTAssertEqual(hits("Christopher", "Christo pher"), []); XCTAssertEqual(hits("a.b", "axb"), [], "a dot is only a dot"); XCTAssertEqual(hits("(", "(1)"), ["("]); XCTAssertEqual(hits(" ", "a b"), [])
        XCTAssertEqual(hits("की", "कु की"), ["की"], "vowel signs are letters, not accents")
    }
    func testAWordThatIsNotThereIsReported() throws {
        let d = page([("Signed by Christo-", 120), ("pher Maddox today", 145), ("CPF 123.456.789-09 kept", 260)])
        var x = PDFWork.Extras(); x.redact = "Christopher, Zebra, 7"; let o = try made(d, x); XCTAssertEqual(o.missing, ["Zebra", "7"], "missing and too short are both told")
        let text = try seen(o.doc); XCTAssertFalse(text.contains("Christo")); XCTAssertFalse(text.contains("pher")); XCTAssertTrue(text.contains("Maddox"))
        x.redact = ""; x.redactDetails = true; let n = try made(d, x); XCTAssertEqual(n.missing, []); XCTAssertFalse(try seen(n.doc).contains("456"), "long numbers with dots go too")
        x = .init(clean: false); x.redact = "7"; XCTAssertEqual(try made(d, x).missing, ["7"], "told even when nothing else is asked for")
    }
    func testOnlyTheWordsTakesNoNumbersOrWatermark() {
        let x = PDFWork.Extras(numbers: true, watermark: "For the lease", password: "p", redact: "Ana"), w = x.fitted(to: .words)
        XCTAssertFalse(w.numbers); XCTAssertEqual(w.watermark, ""); XCTAssertEqual(w.password, ""); XCTAssertEqual(w.redact, "Ana", "words to hide are never dropped"); XCTAssertEqual(x.fitted(to: .one), x)
    }

    // MARK: Photos
    func testWordsReadTheRightWayUpOnATurnedPhoto() throws {
        let r = PhotoRenderer(plain(.gray, 1200, 900))
        for turns in 0..<4 { for flip in [false, true] { for tilt in [0.0, 10] {
            var e = PhotoEdit(); e.shape.turns = turns; e.shape.flip = flip; e.shape.straighten = tilt
            e.marks = [Mark(kind: .text("HELLO WORLD"), points: [.init(x: 0.5, y: 0.5)], width: 0.012, colour: 0xFFFFFF, upright: e.shape)]
            XCTAssertEqual(read(try XCTUnwrap(r.picture(e))), "HELLO WORLD", "turned \(turns), mirrored \(flip), tilted \(tilt)")
        } } }
    }
    func testWordsStillTurnWithThePhotoAfterwards() throws {
        let r = PhotoRenderer(plain(.gray, 1200, 900)); var e = PhotoEdit(); e.marks = [Mark(kind: .text("HELLO WORLD"), points: [.init(x: 0.5, y: 0.5)], width: 0.012, colour: 0xFFFFFF)]
        XCTAssertEqual(read(try XCTUnwrap(r.picture(e))), "HELLO WORLD"); e.shape.mirror(); XCTAssertNotEqual(read(try XCTUnwrap(r.picture(e))), "HELLO WORLD", "mirroring a photo mirrors what was already on it")
    }
    func testSmallerCopiesAreSmooth() throws {
        // Stripes far too fine to survive. A good copy is an even grey; skipping pixels makes bold false stripes.
        let n = 6400, i = plain(.white, n, 800) { g in UIColor.black.setFill(); var x = 0.0; while x < Double(n) { let f = 5 + x / Double(n) * 3; g.fill(CGRect(x: x, y: 0, width: f / 2, height: 800)); x += f } }
        let o = try XCTUnwrap(PhotoRenderer(i).picture(.init(), max: 1000)); XCTAssertEqual([o.width, o.height], [1000, 125])
        let v = (10..<990).map { Double(pixel(o, (Double($0) + 0.5) / 1000, 0.5)[0]) }, m = v.reduce(0, +) / Double(v.count)
        XCTAssertLessThan((v.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(v.count)).squareRoot(), 10)
        let edge = try XCTUnwrap(PhotoRenderer(plain(.red, 3000, 2000)).picture(.init(), max: 700)); for (x, y) in [(0.0, 0.0), (0.999, 0.999), (0.0, 0.999)] { XCTAssertGreaterThan(pixel(edge, x, y)[0], 245, "no dark or clear edge") }
    }
    @MainActor func testOriginalSizeMeansOriginal() {
        XCTAssertGreaterThanOrEqual(ShrinkView.side(100_000, .init(width: 16_000, height: 4_000)), 15_999); XCTAssertEqual(ShrinkView.side(1600, .init(width: 16_000, height: 4_000)), 1600)
        let s = ShrinkView.side(100_000, .init(width: 16_000, height: 12_000)); XCTAssertLessThanOrEqual(s * s * 0.75, 80_000_000, "a giant photo is held to what the phone can take")
    }

    // MARK: Collage and clips
    func testFilmRunsAlongItsPhotosOnAWideSheet() throws {
        let photos = [UIColor.red, .green, .blue, .orange].map { plain($0, 400, 300) }
        for shape in [Collage.Shape.wide, .landscape, .story] {
            var c = Collage(cut: try XCTUnwrap(Cut.suggest([1.33, 1.33, 1.33, 1.33], sheet: shape.ratio).first), order: [0, 1, 2, 3], frames: .init(repeating: .init(), count: 4), shape: shape); c.scene = .film; c.aspects = [1.33, 1.33, 1.33, 1.33]
            let i = try XCTUnwrap(c.picture(1000) { k, _ in photos[k] }), wide = shape != .story
            // Film is a warm brown; the table under it is a cool grey.
            func film(_ x: Double, _ y: Double) -> Bool { let p = pixel(i, x, y); return p[0] > p[2] }
            XCTAssertEqual(film(0.08, 0.5), wide, "\(shape)"); XCTAssertEqual(film(0.92, 0.5), wide, "\(shape)"); XCTAssertEqual(film(0.5, 0.08), !wide, "\(shape)")
        }
    }
    func testAMovingCollageHasTheSoftBackgroundItShows() throws {
        let photos = [plain(.red, 400, 400), plain(.blue, 400, 400)]
        var c = Collage(cut: .side(0.5, .photo(0), .photo(1)), order: [0, 1], frames: [.init(), .init()]); c.gap = 0.05
        func edge(_ c: Collage) throws -> [Int] {
            let f = try XCTUnwrap(ClipPainter(Clip(pieces: [.init(item: 0), .init(item: 1)], sheet: c), CGSize(width: 600, height: 600)).frame(0) { k, _ in CIImage(cgImage: photos[k]) })
            return pixel(try XCTUnwrap(PhotoRenderer.context.createCGImage(f, from: CGRect(x: 0, y: 0, width: 600, height: 600))), 0.01, 0.5)
        }
        XCTAssertGreaterThan(try edge(c)[2], 240, "plain paper stays plain"); c.soft = true
        let still = pixel(try XCTUnwrap(c.picture(600) { k, _ in photos[k] }), 0.01, 0.5), moving = try edge(c); for k in 0..<3 { XCTAssertEqual(still[k], moving[k], accuracy: 12, "the same as the still collage") }
    }

    // MARK: Faces
    private let a = CGRect(x: 0.1, y: 0.4, width: 0.15, height: 0.2), b = CGRect(x: 0.7, y: 0.4, width: 0.15, height: 0.2)
    func testALostFaceStaysHiddenWhileAnotherIsInView() {
        var s = VideoGrader.follow([], [a, b], at: 1); s = VideoGrader.follow(s, [b], at: 1.033); XCTAssertEqual(s.map(\.box), [b, a])
        s = VideoGrader.follow(s, [b.offsetBy(dx: 0.02, dy: 0)], at: 1 + VideoGrader.hold * 0.9); XCTAssertEqual(s.count, 2, "one moves, the other is still held")
        s = VideoGrader.follow(s, [b], at: 1 + VideoGrader.hold * 1.2); XCTAssertEqual(s.map(\.box), [b], "and let go in time")
    }
    func testAMovingFaceLeavesNoTrail() {
        var s: [VideoGrader.Face] = []; for k in 0..<20 { s = VideoGrader.follow(s, [a.offsetBy(dx: Double(k) * 0.02, dy: 0)], at: Double(k) / 30) }; XCTAssertEqual(s.count, 1)
        XCTAssertEqual(VideoGrader.follow(s, [b, a], at: 0.65).count, 3, "a face that seems to jump is treated as a new one, and the old place stays hidden")
    }
    func testASavedFrameKeepsTheHeldFaceAndTheCrop() throws {
        final class Faces: @unchecked Sendable { var boxes: [CGRect] = [] }
        let f = Faces(); var c = VideoWork.Change(faces: true); c.frame = .square
        let g = VideoGrader(c) { _ in f.boxes }; g.showWhole(true); let i = CIImage(cgImage: plain(.white, 400, 300) { g in UIColor.black.setFill(); for x in stride(from: 0, to: 400, by: 8) { g.fill(CGRect(x: x, y: 0, width: 4, height: 300)) } })
        f.boxes = [CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.25)]; XCTAssertEqual(g.frame(i, at: 1).extent.width, 400, "while cropping, all of it shows")
        f.boxes = []; let still = g.twin(c).frame(i, at: 1.1); XCTAssertEqual(still.extent.size, CGSize(width: 300, height: 300), "the saved frame is cropped")
        let p = pixel(try XCTUnwrap(PhotoRenderer.context.createCGImage(still, from: still.extent)), 0.5, 0.5); XCTAssertTrue((40...215).contains(p[0]), "the face is still smoothed over: \(p)")
    }

    // MARK: Voice notes and check-up
    func testOnlyTheStartOfAnInterruptionPausesARecording() {
        func note(_ v: UInt?) -> Notification { .init(name: AVAudioSession.interruptionNotification, userInfo: v.map { [AVAudioSessionInterruptionTypeKey: $0] }) }
        XCTAssertTrue(VoiceNoteView.began(note(AVAudioSession.InterruptionType.began.rawValue))); XCTAssertFalse(VoiceNoteView.began(note(AVAudioSession.InterruptionType.ended.rawValue))); XCTAssertFalse(VoiceNoteView.began(note(nil)))
    }
    /// What the recorder relies on: a vault that locks while a recording is open waits for it to be sealed, and only then closes.
    @MainActor func testAVaultThatLocksWaitsForTheRecording() async throws {
        let root = URL.cachesDirectory.appending(path: "t-\(UUID().uuidString)"); try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: root) }
        let id = try Identity(), m = KeyManager(root: root, iterations: 1000), (s, _) = try m.create(pin: "135790", inboxPublicKey: id.agreement().publicKey.rawRepresentation), v = try VaultStore(root: m.root, session: s, identity: id)
        let u = root.appending(path: "voice.m4a"); try Data(repeating: 7, count: 5000).write(to: u)
        v.beginWork(); v.finishAndClose(); XCTAssertFalse(v.isClosed)
        let i = try await v.add(.init(url: u, name: "Voice note.m4a", type: .mpeg4Audio)); XCTAssertFalse(v.isClosed); v.endWork(); XCTAssertTrue(v.isClosed)
        let again = try VaultStore(root: m.root, session: m.unlock(pin: "135790")); XCTAssertEqual(again.item(i.id)?.filename, "Voice note.m4a")
        do { _ = try await v.add(.init(url: u, name: "late.m4a", type: .mpeg4Audio)); XCTFail("a closed vault takes nothing") } catch { XCTAssertEqual(error as? VaultError, .closed) }
    }
    @MainActor func testToolsAreFoundByWhatTheyDo() {
        func found(_ q: String) -> [String] { ToolsView.all.filter { ToolsView.matches(q, $0.0, $0.1) }.map(\.0) }
        for q in ["captions", "subtitles", "blur faces", "slow motion"] { XCTAssertTrue(found(q).contains("Video"), q) }; for q in ["word", "Excel", "convert", "redact", "black out"] { XCTAssertTrue(found(q).contains("PDF"), q) }
        XCTAssertFalse(found("captions").contains("PDF")); XCTAssertFalse(found("excel").contains("Video"))
    }
}
