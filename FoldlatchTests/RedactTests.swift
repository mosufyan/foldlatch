import PDFKit
import UIKit
import Vision
import XCTest
@testable import Foldlatch

/// Blacked-out words must be gone from the saved file, not just covered.
final class RedactTests: XCTestCase {
    private func letter(_ lines: [String], author: String = "Jane Q Example") -> Data {
        let r = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792), format: { let f = UIGraphicsPDFRendererFormat(); f.documentInfo = [kCGPDFContextAuthor as String: author]; return f }())
        let d = r.pdfData { c in for (i, l) in lines.enumerated() { if i % 3 == 0 { c.beginPage() }; (l as NSString).draw(at: CGPoint(x: 60, y: 80 + CGFloat(i % 3) * 40), withAttributes: [.font: UIFont.systemFont(ofSize: 16)]) } }
        let p = PDFDocument(data: d)!; let note = PDFAnnotation(bounds: CGRect(x: 10, y: 10, width: 40, height: 40), forType: .text, withProperties: nil); note.contents = "hidden comment"; p.page(at: 0)!.addAnnotation(note)
        return p.dataRepresentation()!
    }
    private func pages(_ d: Data) -> [PDFWork.Page] { (0..<(PDFDocument(data: d)?.pageCount ?? 0)).map { PDFWork.Page(file: 0, page: $0) } }
    private func text(_ d: Data) -> String { let p = PDFDocument(data: d)!; return (0..<p.pageCount).map { p.page(at: $0)?.string ?? "" }.joined(separator: "\n") }

    func testBlackedOutWordsLeaveTheFile() throws {
        let d = letter(["Account holder Alice Smith", "Balance is fine this month", "Nothing else to say here", "Second page is untouched", "It mentions nothing private", "Just ordinary words"])
        var x = PDFWork.Extras(); x.redact = "alice smith"
        let out = try XCTUnwrap(PDFWork.decorate(d, pages(d), x)), all = text(out)
        XCTAssertFalse(all.localizedCaseInsensitiveContains("Alice"), "the name is gone from the file")
        XCTAssertTrue(all.contains("Second page is untouched"), "pages with nothing to hide keep their text")
        XCTAssertEqual(PDFDocument(data: out)?.pageCount, 2)
    }
    /// What a reader would see on the saved page, read back from its picture.
    private func seen(_ d: Data, _ n: Int = 0) -> String {
        guard let p = PDFDocument(data: d)?.page(at: n), let i = PDFWork.image(p, side: 2000) else { return "" }
        let q = VNRecognizeTextRequest(); q.recognitionLevel = .accurate; q.usesLanguageCorrection = false; try? VNImageRequestHandler(cgImage: i).perform([q])
        return (q.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
    }
    func testTurnedPageScanAndLineBreak() throws {
        // A typed page with a picture of text on it (as a scan would be), turned a quarter, with a name broken over two lines and a comment box.
        let pic = UIGraphicsImageRenderer(size: CGSize(width: 900, height: 160), format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }()).image { c in UIColor.white.setFill(); c.fill(CGRect(x: 0, y: 0, width: 900, height: 160)); ("PASSPORT X7734921" as NSString).draw(at: CGPoint(x: 30, y: 40), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 64), .foregroundColor: UIColor.black]) }
        let d = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792)).pdfData { c in
            c.beginPage(); let a: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 22)]
            ("Tenant: Ana" as NSString).draw(at: CGPoint(x: 60, y: 80), withAttributes: a); ("Lima signed the lease" as NSString).draw(at: CGPoint(x: 60, y: 112), withAttributes: a)
            ("Landlord copy kept on file" as NSString).draw(at: CGPoint(x: 60, y: 600), withAttributes: a); pic.draw(in: CGRect(x: 60, y: 300, width: 450, height: 80))
        }
        let doc = try XCTUnwrap(PDFDocument(data: d)), page = try XCTUnwrap(doc.page(at: 0)); page.rotation = 90
        let box = PDFAnnotation(bounds: CGRect(x: 300, y: 700, width: 250, height: 40), forType: .freeText, withProperties: nil); box.contents = "Ana Lima private note"; box.font = .systemFont(ofSize: 16); page.addAnnotation(box)
        let turned = try XCTUnwrap(doc.dataRepresentation())
        var x = PDFWork.Extras(); x.redact = "Ana Lima, X7734921"
        let out = try XCTUnwrap(PDFWork.decorate(turned, pages(turned), x)), read = seen(out)
        XCTAssertTrue(read.localizedCaseInsensitiveContains("Landlord"), "the rest of the page still shows: \(read)")
        XCTAssertTrue(read.localizedCaseInsensitiveContains("note"), "a typed note is part of the page; only the name in it goes: \(read)")
        for gone in ["Ana", "X7734921"] { XCTAssertFalse(read.localizedCaseInsensitiveContains(gone), "\(gone) is still visible: \(read)") }
        XCTAssertFalse(text(out).localizedCaseInsensitiveContains("Ana"))
    }
    func testDetailsAndHiddenData() throws {
        let d = letter(["Write to alice@example.com today please", "Or call +1 415 555 0134 after six", "Card 4111 1111 1111 1111 on file"])
        var x = PDFWork.Extras(); x.redactDetails = true
        let out = try XCTUnwrap(PDFWork.decorate(d, pages(d), x)), all = text(out), doc = try XCTUnwrap(PDFDocument(data: out))
        for s in ["alice@example.com", "555", "4111"] { XCTAssertFalse(all.contains(s), s) }
        XCTAssertNil(doc.documentAttributes?[PDFDocumentAttribute.authorAttribute], "the author is removed")
        XCTAssertTrue(doc.page(at: 0)?.annotations.isEmpty ?? false, "comments are removed")
    }
    func testCleanOnlyKeepsTextSelectable() throws {
        let d = letter(["Plain words that stay", "Nothing hidden here at all", "Still searchable afterwards"])
        let out = try XCTUnwrap(PDFWork.decorate(d, pages(d), PDFWork.Extras()))
        XCTAssertTrue(text(out).contains("Still searchable afterwards")); XCTAssertNil(PDFDocument(data: out)?.documentAttributes?[PDFDocumentAttribute.authorAttribute])
        var off = PDFWork.Extras(); off.clean = false; XCTAssertEqual(PDFWork.decorate(d, pages(d), off), d, "nothing asked, nothing changed")
    }
}

/// The activity record notices a removed or changed entry, and the check-up counts what's done.
final class ActivityTests: XCTestCase {
    func testChainShowsTampering() {
        var log: [VaultEvent] = []; let t = Date(timeIntervalSince1970: 1_800_000_000)
        for (n, k) in [VaultEvent.Kind.opened, .screenshot, .exported, .deleted].enumerated() { log = VaultEvent.adding(k, "x\(n)", to: log, at: t.addingTimeInterval(Double(n))) }
        XCTAssertNil(VaultEvent.broken(log))
        var cut = log; cut.remove(at: 2); XCTAssertEqual(VaultEvent.broken(cut), 2, "a removed entry shows")
        var edited = log; edited[1] = VaultEvent(id: edited[1].id, date: edited[1].date, kind: .opened, detail: edited[1].detail, link: edited[1].link); XCTAssertEqual(VaultEvent.broken(edited), 1, "a changed entry shows")
        var long: [VaultEvent] = []; for n in 0..<(VaultEvent.kept + 20) { long = VaultEvent.adding(.opened, "\(n)", to: long, at: t.addingTimeInterval(Double(n))) }
        XCTAssertEqual(long.count, VaultEvent.kept); XCTAssertNil(VaultEvent.broken(long), "trimming the oldest keeps the rest whole")
    }
    func testCheckUp() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var x = VaultIndex(identity: try! Identity())
        var items = CheckUp.items(x, passcode: false, breakIn: false, faceDown: false, problems: 2, now: now)
        XCTAssertEqual(CheckUp.score(items), 0); XCTAssertEqual(items.first { $0.fix == .passwords }?.title, "2 passwords to fix")
        x.recoveryChecked = now.addingTimeInterval(-86_400); x.lastBackup = now.addingTimeInterval(-40 * 86_400); x.eraseSet = true
        items = CheckUp.items(x, passcode: true, breakIn: true, faceDown: true, problems: 0, now: now)
        XCTAssertEqual(items.filter { !$0.ok }.map(\.fix), [.backup, .decoy]); XCTAssertEqual(CheckUp.score(items), 75)
    }
}
