import Foundation
import UniformTypeIdentifiers

/// A quick look at a Word, Excel, PowerPoint or RTF file before it's shown, so a damaged one gets a plain answer rather than a blank page.
enum OfficeCheck {
    enum Problem: LocalizedError { case damaged, locked
        var errorDescription: String? { switch self {
            case .damaged: "This file is damaged, so it can’t be shown here. It’s kept as it is."
            case .locked: "This file has a password of its own, so it can’t be shown here. Export it to open it in the app that made it."
        } }
    }
    static func check(_ d: Data) throws {
        if d.starts(with: Data("{\\rtf".utf8)) { return }
        if d.starts(with: [0x50, 0x4B]) {
            // The list of parts is at the end of the file, so one that was cut short fails here.
            do { _ = try Zip.file("[Content_Types].xml", in: d) } catch { throw Problem.damaged }
            for main in ["word/document.xml", "xl/workbook.xml", "ppt/presentation.xml"] { do { _ = try Zip.file(main, in: d) } catch VaultError.unsupported {} catch { throw Problem.damaged } }
            return
        }
        // The older formats, which newer files also use when they have a password.
        guard d.count >= 1536, d.starts(with: [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]) else { throw Problem.damaged }
        if d.range(of: "EncryptedPackage".data(using: .utf16LittleEndian)!) != nil { throw Problem.locked }
    }
}
