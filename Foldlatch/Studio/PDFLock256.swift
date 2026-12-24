import CommonCrypto
import CryptoKit
import Foundation

/// Locks a PDF with AES-256, the PDF 2.0 standard (ISO 32000-2, security handler revision 6), readable by Adobe, Preview, Chrome and Edge.
/// Apple's PDF writer stops at AES-128, so Foldlatch encrypts the file itself: every string and stream, with one random 256-bit file key
/// that only the password can unwrap. Anything it doesn't fully understand is refused, never written half-locked.
enum PDFLock256 {
    enum Failure: Error, Equatable { case unreadable(String), crypto }

    static func lock(_ pdf: Data, password: String) throws -> Data {
        let pw = Data(password.precomposedStringWithCompatibilityMapping.utf8.prefix(127))
        guard !pw.isEmpty else { throw Failure.unreadable("empty password") }
        let file = try PDFFile(pdf), key = Data.random(32), zero = Data(count: 16)
        // The same password opens and owns the file: nothing is left that a reader could be told to restrict.
        let uvs = Data.random(8), uks = Data.random(8), ovs = Data.random(8), oks = Data.random(8)
        let u = try hash(pw, uvs, Data()) + uvs + uks
        let ue = try aes(key, key: hash(pw, uks, Data()), iv: zero, options: 0)
        let o = try hash(pw, ovs, u) + ovs + oks
        let oe = try aes(key, key: hash(pw, oks, u), iv: zero, options: 0)
        let p: Int32 = -4
        let perms = try aes(withUnsafeBytes(of: UInt32(bitPattern: p).littleEndian) { Data($0) } + Data([0xFF, 0xFF, 0xFF, 0xFF]) + Data("Tadb".utf8) + Data.random(4), key: key, iv: nil, options: CCOptions(kCCOptionECBMode))

        var out = Data("%PDF-2.0\n%".utf8) + Data([0xE2, 0xE3, 0xCF, 0xD3, 0x0A])
        var offsets: [Int: (Int, Int)] = [:]
        for (n, obj) in file.objects.sorted(by: { $0.key < $1.key }) {
            offsets[n] = (out.count, obj.generation)
            var body = try strings(in: obj.body, key: key)
            if let data = obj.stream {
                let sealed = try seal(data, key: key)
                body = try length(body, sealed.count)
                out += Data("\(n) \(obj.generation) obj\n".utf8) + body + Data("\nstream\n".utf8) + sealed + Data("\nendstream\nendobj\n".utf8)
            } else {
                out += Data("\(n) \(obj.generation) obj\n".utf8) + body + Data("\nendobj\n".utf8)
            }
        }
        let e = (file.objects.keys.max() ?? 0) + 1
        offsets[e] = (out.count, 0)
        out += Data("\(e) 0 obj\n<< /Filter /Standard /V 5 /R 6 /Length 256 /CF << /StdCF << /AuthEvent /DocOpen /CFM /AESV3 /Length 32 >> >> /StmF /StdCF /StrF /StdCF /O <\(o.hex)> /U <\(u.hex)> /OE <\(oe.hex)> /UE <\(ue.hex)> /Perms <\(perms.hex)> /P \(p) /EncryptMetadata true >>\nendobj\n".utf8)
        let xref = out.count
        var table = "xref\n0 \(e + 1)\n0000000000 65535 f\r\n"
        for n in 1...e { table += offsets[n].map { String(format: "%010d %05d n\r\n", $0.0, $0.1) } ?? "0000000000 00000 f\r\n" }
        let id = Data.random(16).hex
        // No /Info: a title or author outside the encryption would give away what the file is.
        table += "trailer\n<< /Size \(e + 1) /Root \(file.root) /Encrypt \(e) 0 R /ID [<\(id)> <\(id)>] >>\nstartxref\n\(xref)\n%%EOF\n"
        return out + Data(table.utf8)
    }

    /// Algorithm 2.B of ISO 32000-2: SHA-256, then at least 64 rounds of AES-128 and SHA-2, so each password guess costs real work.
    static func hash(_ pw: Data, _ salt: Data, _ udata: Data) throws -> Data {
        var k = Data(SHA256.hash(data: pw + salt + udata)), round = 0
        while true {
            let one = pw + k + udata
            var block = Data(capacity: one.count * 64); for _ in 0..<64 { block.append(one) }
            let e = try aes(block, key: k.subdata(in: 0..<16), iv: k.subdata(in: 16..<32), options: 0)
            switch e.prefix(16).reduce(0, { $0 + Int($1) }) % 3 {
            case 0: k = Data(SHA256.hash(data: e))
            case 1: k = Data(SHA384.hash(data: e))
            default: k = Data(SHA512.hash(data: e))
            }
            round += 1
            if round >= 64, Int(e[e.endIndex - 1]) <= round - 32 { break }
        }
        return k.subdata(in: 0..<32)
    }

    /// AES-256-CBC with a fresh random IV in front, as AESV3 requires.
    static func seal(_ d: Data, key: Data) throws -> Data { let iv = Data.random(16); return try iv + aes(d, key: key, iv: iv, options: CCOptions(kCCOptionPKCS7Padding)) }

    static func aes(_ d: Data, key: Data, iv: Data?, options: CCOptions) throws -> Data {
        var out = Data(count: d.count + kCCBlockSizeAES128), n = 0
        let status = out.withUnsafeMutableBytes { o in d.withUnsafeBytes { i in key.withUnsafeBytes { k in (iv ?? Data(count: 16)).withUnsafeBytes { v in
            CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), options, k.baseAddress, key.count, iv == nil ? nil : v.baseAddress, i.baseAddress, d.count, o.baseAddress, o.count, &n)
        } } } }
        guard status == kCCSuccess else { throw Failure.crypto }
        return out.prefix(n)
    }

    /// Every string in an object becomes an encrypted hex string. Streams are handled separately.
    static func strings(in body: Data, key: Data) throws -> Data {
        let b = [UInt8](body); var out = Data(capacity: b.count * 2), i = 0
        while i < b.count {
            switch b[i] {
            case UInt8(ascii: "%"):
                while i < b.count, b[i] != 0x0A, b[i] != 0x0D { out.append(b[i]); i += 1 }
            case UInt8(ascii: "("):
                var raw = Data(), depth = 1; i += 1
                while i < b.count {
                    let c = b[i]
                    if c == UInt8(ascii: "\\") {
                        i += 1; guard i < b.count else { break }
                        let x = b[i]
                        switch x {
                        case UInt8(ascii: "n"): raw.append(0x0A)
                        case UInt8(ascii: "r"): raw.append(0x0D)
                        case UInt8(ascii: "t"): raw.append(0x09)
                        case UInt8(ascii: "b"): raw.append(0x08)
                        case UInt8(ascii: "f"): raw.append(0x0C)
                        case 0x0D: if i + 1 < b.count, b[i + 1] == 0x0A { i += 1 }
                        case 0x0A: break
                        case UInt8(ascii: "0")...UInt8(ascii: "7"):
                            var v = 0, k = 0
                            while k < 3, i < b.count, (UInt8(ascii: "0")...UInt8(ascii: "7")).contains(b[i]) { v = v * 8 + Int(b[i] - UInt8(ascii: "0")); i += 1; k += 1 }
                            i -= 1; raw.append(UInt8(v & 0xFF))
                        default: raw.append(x)
                        }
                    } else if c == UInt8(ascii: "(") { depth += 1; raw.append(c) }
                    else if c == UInt8(ascii: ")") { depth -= 1; if depth == 0 { break }; raw.append(c) }
                    else if c == 0x0D { raw.append(0x0A); if i + 1 < b.count, b[i + 1] == 0x0A { i += 1 } }
                    else { raw.append(c) }
                    i += 1
                }
                guard depth == 0 else { throw Failure.unreadable("unclosed string") }
                out += Data("<\(try seal(raw, key: key).hex)>".utf8); i += 1
            case UInt8(ascii: "<") where i + 1 < b.count && b[i + 1] == UInt8(ascii: "<"):
                out += Data("<<".utf8); i += 2
            case UInt8(ascii: "<"):
                var digits = [UInt8](); i += 1
                while i < b.count, b[i] != UInt8(ascii: ">") { if let v = hexValue(b[i]) { digits.append(v) } else if !isSpace(b[i]) { throw Failure.unreadable("bad hex string") }; i += 1 }
                guard i < b.count else { throw Failure.unreadable("unclosed hex string") }
                if digits.count % 2 == 1 { digits.append(0) }
                let raw = Data(stride(from: 0, to: digits.count, by: 2).map { digits[$0] << 4 | digits[$0 + 1] })
                out += Data("<\(try seal(raw, key: key).hex)>".utf8); i += 1
            default:
                out.append(b[i]); i += 1
            }
        }
        return out
    }

    /// The stream's own /Length, written directly: the old one may point at another object, and the size has changed.
    static func length(_ dict: Data, _ n: Int) throws -> Data {
        guard let s = String(data: dict, encoding: .isoLatin1), let r = s.range(of: #"/Length(?![A-Za-z0-9])\s+\d+(\s+\d+\s+R)?"#, options: .regularExpression) else { throw Failure.unreadable("stream without a length") }
        return s.replacingCharacters(in: r, with: "/Length \(n)").data(using: .isoLatin1)!
    }

    static func hexValue(_ c: UInt8) -> UInt8? {
        switch c { case 0x30...0x39: c - 0x30; case 0x41...0x46: c - 0x37; case 0x61...0x66: c - 0x57; default: nil }
    }
    static func isSpace(_ c: UInt8) -> Bool { [0x00, 0x09, 0x0A, 0x0C, 0x0D, 0x20].contains(c) }
}

/// The objects of an unencrypted PDF with a classic cross-reference table, the kind Apple's PDF writer produces.
struct PDFFile {
    struct Object { let generation: Int; let body: Data; let stream: Data? }
    var objects: [Int: Object] = [:]
    let root: String

    init(_ d: Data) throws {
        let b = [UInt8](d)
        guard let sx = Self.last(b, "startxref"), let start = Self.number(b, after: sx + 9) else { throw PDFLock256.Failure.unreadable("no startxref") }
        var entries: [Int: (Int, Int)] = [:], seen = Set<Int>(), next: Int? = start.0, root: String?
        while let at = next, !seen.contains(at) {
            seen.insert(at); next = nil
            guard at < b.count, Self.starts(b, at, "xref") else { throw PDFLock256.Failure.unreadable("cross-reference stream") }
            var i = at + 4
            while true {
                i = Self.skip(b, i)
                if Self.starts(b, i, "trailer") { break }
                guard let first = Self.number(b, after: i), let count = Self.number(b, after: first.1) else { throw PDFLock256.Failure.unreadable("bad xref") }
                i = first.1
                i = count.1
                for k in 0..<count.0 {
                    guard let off = Self.number(b, after: i), let gen = Self.number(b, after: off.1) else { throw PDFLock256.Failure.unreadable("bad xref entry") }
                    let f = Self.skip(b, gen.1); guard f < b.count else { throw PDFLock256.Failure.unreadable("bad xref entry") }
                    // An earlier section is older: the newest definition of each object wins.
                    if b[f] == UInt8(ascii: "n"), entries[first.0 + k] == nil { entries[first.0 + k] = (off.0, gen.0) }
                    else if b[f] == UInt8(ascii: "f"), entries[first.0 + k] == nil { entries[first.0 + k] = (-1, 0) }
                    i = f + 1
                }
            }
            guard let trailer = String(bytes: b[i..<(Self.find(b, "startxref", from: i) ?? b.count)], encoding: .isoLatin1) else { throw PDFLock256.Failure.unreadable("bad trailer") }
            if trailer.contains("/Encrypt") { throw PDFLock256.Failure.unreadable("already encrypted") }
            if root == nil, let r = trailer.range(of: #"/Root\s+\d+\s+\d+\s+R"#, options: .regularExpression) { root = String(trailer[r].dropFirst(5)).trimmingCharacters(in: .whitespaces) }
            if let r = trailer.range(of: #"/Prev\s+\d+"#, options: .regularExpression) { next = Int(trailer[r].dropFirst(5).trimmingCharacters(in: .whitespaces)) }
        }
        guard let root else { throw PDFLock256.Failure.unreadable("no root") }
        self.root = root
        var ints: [Int: Int] = [:]
        func resolve(_ n: Int) -> Int? {
            if let v = ints[n] { return v }
            guard let (off, _) = entries[n], off >= 0, let h = Self.header(b, off), let v = Self.number(b, after: h) else { return nil }
            ints[n] = v.0; return v.0
        }
        for (n, (off, gen)) in entries where off >= 0 && n > 0 {
            guard let h = Self.header(b, off) else { throw PDFLock256.Failure.unreadable("object \(n) not where the table says") }
            let (body, after) = try Self.body(b, from: h)
            let text = String(data: body, encoding: .isoLatin1) ?? ""
            if text.contains("/ObjStm") || text.contains("/ByteRange") { throw PDFLock256.Failure.unreadable("object streams or signatures") }
            if Self.starts(b, after, "stream") {
                var s = after + 6; if s < b.count, b[s] == 0x0D { s += 1 }; if s < b.count, b[s] == 0x0A { s += 1 }
                var len: Int?
                if let r = text.range(of: #"/Length(?![A-Za-z0-9])\s+\d+\s+\d+\s+R"#, options: .regularExpression) {
                    let parts = text[r].split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\r" }); len = Int(parts[1]).flatMap(resolve)
                } else if let r = text.range(of: #"/Length(?![A-Za-z0-9])\s+\d+"#, options: .regularExpression) { len = Int(text[r].dropFirst(7).trimmingCharacters(in: .whitespacesAndNewlines)) }
                guard let len, len >= 0, s + len <= b.count, let e = Self.find(b, "endstream", from: s + len), e - (s + len) <= 2 else { throw PDFLock256.Failure.unreadable("stream length in object \(n)") }
                objects[n] = Object(generation: gen, body: body, stream: Data(b[s..<s + len]))
            } else {
                objects[n] = Object(generation: gen, body: body, stream: nil)
            }
        }
        guard !objects.isEmpty else { throw PDFLock256.Failure.unreadable("no objects") }
    }

    /// Where an object's contents begin, after "n g obj".
    static func header(_ b: [UInt8], _ off: Int) -> Int? {
        guard let n = number(b, after: off), let g = number(b, after: n.1) else { return nil }
        let i = skip(b, g.1); return starts(b, i, "obj") ? i + 3 : nil
    }
    /// The contents up to "stream" or "endobj", skipping strings and comments that could hold those words.
    static func body(_ b: [UInt8], from start: Int) throws -> (Data, Int) {
        var i = start
        while i < b.count {
            switch b[i] {
            case UInt8(ascii: "("):
                var depth = 0
                repeat {
                    if b[i] == UInt8(ascii: "\\") { i += 2; continue }
                    if b[i] == UInt8(ascii: "(") { depth += 1 } else if b[i] == UInt8(ascii: ")") { depth -= 1 }
                    i += 1
                } while i < b.count && depth > 0
            case UInt8(ascii: "%"): while i < b.count, b[i] != 0x0A, b[i] != 0x0D { i += 1 }
            default:
                let word = starts(b, i, "endobj") ? 6 : starts(b, i, "stream") ? 6 : 0
                if word > 0, i == 0 || (!isRegular(b[i - 1]) && b[i - 1] != UInt8(ascii: "/")), i + word >= b.count || !isRegular(b[i + word]) {
                    var end = i; while end > start, PDFLock256.isSpace(b[end - 1]) { end -= 1 }
                    return (Data(b[start..<end]), i)
                }
                i += 1
            }
        }
        throw PDFLock256.Failure.unreadable("object never ends")
    }
    static func isRegular(_ c: UInt8) -> Bool { !PDFLock256.isSpace(c) && !"()<>[]{}/%".utf8.contains(c) }
    static func starts(_ b: [UInt8], _ i: Int, _ s: String) -> Bool { let u = Array(s.utf8); return i + u.count <= b.count && Array(b[i..<i + u.count]) == u }
    static func skip(_ b: [UInt8], _ i: Int) -> Int { var i = i; while i < b.count, PDFLock256.isSpace(b[i]) { i += 1 }; return i }
    static func number(_ b: [UInt8], after i: Int) -> (Int, Int)? {
        var i = skip(b, i), v = 0, digits = 0
        while i < b.count, (0x30...0x39).contains(b[i]) { v = v * 10 + Int(b[i] - 0x30); i += 1; digits += 1 }
        return digits > 0 ? (v, i) : nil
    }
    static func find(_ b: [UInt8], _ s: String, from: Int) -> Int? {
        let u = Array(s.utf8); guard from < b.count else { return nil }
        var i = from; while i + u.count <= b.count { if b[i] == u[0], Array(b[i..<i + u.count]) == u { return i }; i += 1 }; return nil
    }
    static func last(_ b: [UInt8], _ s: String) -> Int? {
        let u = Array(s.utf8); var i = b.count - u.count
        while i >= 0 { if b[i] == u[0], Array(b[i..<i + u.count]) == u { return i }; i -= 1 }; return nil
    }
}

extension Data { var hex: String { map { String(format: "%02x", $0) }.joined() } }
