import PDFKit
import UIKit
import XCTest
@testable import Foldlatch

/// Apple's own PDF reader is an independent implementation of the standard, so every check opens the locked file with it.
final class PDFLockTests: XCTestCase {
    private func sample(pages: Int = 2, picture: Bool = true) -> Data {
        let r = UIGraphicsPDFRenderer(bounds: .init(x: 0, y: 0, width: 612, height: 792), format: { let f = UIGraphicsPDFRendererFormat(); f.documentInfo = [kCGPDFContextTitle as String: "Bank statement"]; return f }())
        return r.pdfData { c in
            for n in 0..<pages {
                c.beginPage()
                ("Confidential 4417 page \(n + 1) (with brackets) \\ and ünïcode" as NSString).draw(at: .init(x: 72, y: 72), withAttributes: [.font: UIFont.systemFont(ofSize: 18)])
                if picture { UIGraphicsImageRenderer(size: .init(width: 64, height: 64)).image { i in UIColor.orange.setFill(); i.fill(.init(x: 0, y: 0, width: 64, height: 64)) }.draw(in: .init(x: 72, y: 200, width: 128, height: 128)) }
            }
        }
    }

    func testLockedWithAES256AndOpensOnlyWithThePassword() throws {
        let pw = "correct horse battery staple"
        let locked = try XCTUnwrap(PDFWork.protect(sample(), password: pw))
        let raw = String(decoding: locked, as: UTF8.self)
        XCTAssertTrue(raw.hasPrefix("%PDF-2.0")); XCTAssertTrue(raw.contains("/V 5 /R 6")); XCTAssertTrue(raw.contains("/CFM /AESV3")); XCTAssertTrue(raw.contains("/Length 256"))
        XCTAssertFalse(raw.contains("Confidential")); XCTAssertFalse(raw.contains("Bank statement"), "the title is gone, not just hidden")
        let d = try XCTUnwrap(PDFDocument(data: locked))
        XCTAssertTrue(d.isEncrypted); XCTAssertTrue(d.isLocked)
        XCTAssertFalse(d.unlock(withPassword: "")); XCTAssertFalse(d.unlock(withPassword: "correct horse battery stapl")); XCTAssertFalse(d.unlock(withPassword: "Correct horse battery staple"))
        XCTAssertTrue(d.unlock(withPassword: pw))
        XCTAssertEqual(d.pageCount, 2)
        let text = try XCTUnwrap(d.page(at: 1)?.string)
        XCTAssertTrue(text.contains("Confidential 4417 page 2"), text); XCTAssertTrue(text.contains("(with brackets)"), text)
    }

    /// Apple's reader can't open AES-256 files with accented or emoji passwords, so those are refused before anything is locked.
    func testOnlyPasswordsEveryReaderOpensAreAccepted() throws {
        for pw in ["pässwörd long one", "emoji 🔐 long enough", "密码 long enough pass"] { XCTAssertFalse(PDFWork.readable(pw), pw); XCTAssertNil(PDFWork.protect(sample(pages: 1), password: pw)) }
        let pw = #"Symbols ~!@#$%^&*()_+{}|:"<>?`-=[]\;',./ 123"#
        XCTAssertTrue(PDFWork.readable(pw))
        let d = try XCTUnwrap(PDFDocument(data: XCTUnwrap(PDFWork.protect(sample(pages: 1, picture: false), password: pw))))
        XCTAssertFalse(d.unlock(withPassword: "Symbols")); XCTAssertTrue(d.unlock(withPassword: pw)); XCTAssertEqual(d.pageCount, 1)
    }

    func testEachLockIsDifferentAndRelockingWorks() throws {
        let s = sample(), a = try XCTUnwrap(PDFWork.protect(s, password: "same password here")), b = try XCTUnwrap(PDFWork.protect(s, password: "same password here"))
        XCTAssertNotEqual(a, b, "a fresh key and salts every time")
        // A file made from Foldlatch's own pages (split, joined) locks too.
        let joined = PDFDocument(); for (n, p) in [s, s].enumerated() { joined.insert(PDFDocument(data: p)!.page(at: 0)!.copy() as! PDFPage, at: n) }
        let j = try XCTUnwrap(PDFWork.protect(XCTUnwrap(joined.dataRepresentation()), password: "joined pages pw"))
        XCTAssertTrue(try XCTUnwrap(PDFDocument(data: j)).unlock(withPassword: "joined pages pw"))
    }

    func testWeirdFilesAreRefusedNotHalfLocked() {
        XCTAssertThrowsError(try PDFLock256.lock(Data("not a pdf".utf8), password: "abcdefghijk"))
        XCTAssertNil(PDFWork.protect(Data("%PDF-1.4 broken".utf8), password: "abcdefghijk"))
    }

    func testStringsAreReadLikeAReaderWould() throws {
        let key = Data(repeating: 7, count: 32)
        let out = String(decoding: try PDFLock256.strings(in: Data("<< /T (a\\(b\\)c \\101) /H <48 69> /N /stream >>".utf8), key: key), as: UTF8.self)
        XCTAssertTrue(out.hasPrefix("<< /T <")); XCTAssertTrue(out.contains("/N /stream >>")); XCTAssertFalse(out.contains("a\\(b"))
    }
}
