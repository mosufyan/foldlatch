import CryptoKit
import Foundation

/// Keys that let other people seal things for this vault, and let them check what it sent.
struct Identity: Codable, Sendable {
    let agreementSeed: Data, signingSeed: Data, classicSeed: Data
    init() throws { agreementSeed = try XWingMLKEM768X25519.PrivateKey().seedRepresentation; signingSeed = try MLDSA87.PrivateKey().seedRepresentation; classicSeed = P384.Signing.PrivateKey().rawRepresentation }
    func agreement() throws -> XWingMLKEM768X25519.PrivateKey { try .init(seedRepresentation: agreementSeed, publicKey: nil) }
    func signing() throws -> MLDSA87.PrivateKey { try .init(seedRepresentation: signingSeed, publicKey: nil) }
    func card(name: String) throws -> ContactCard {
        try .init(name: name, agreementKey: agreement().publicKey.rawRepresentation, signingKey: signing().publicKey.rawRepresentation, classicKey: P384.Signing.PrivateKey(rawRepresentation: classicSeed).publicKey.rawRepresentation)
    }
    /// Two signatures over the same bytes: ML-DSA-87, which resists quantum computers, and P-384, which has decades of study.
    /// Both must hold, so a flaw found in either one alone lets nobody forge anything.
    func sign(_ body: Data, _ context: Data) throws -> Data {
        let m = try HybridSignature.message(body, context, card(name: "").id), a = try signing().signature(for: m, context: context), b = try P384.Signing.PrivateKey(rawRepresentation: classicSeed).signature(for: m).rawRepresentation
        guard b.count == HybridSignature.classicSize else { throw VaultError.damaged }; return b + a
    }
}

enum HybridSignature {
    static let classicSize = 96
    static func message(_ body: Data, _ context: Data, _ signer: Data) -> Data { var m = Data("foldlatch/1/two-signatures".utf8); m.appendInt(UInt32(context.count)); return m + context + signer + body }
}

struct ContactCard: Codable, Hashable, Identifiable, Sendable {
    var name: String
    let agreementKey: Data, signingKey: Data, classicKey: Data
    var id: Data { Data(SHA256.hash(data: Data("foldlatch/1/card".utf8) + agreementKey + signingKey + classicKey)) }
    func signed(_ body: Data, _ signature: Data, _ context: Data) -> Bool {
        let s = Data(signature), m = HybridSignature.message(body, context, id); guard s.count > HybridSignature.classicSize else { return false }
        guard let a = try? MLDSA87.PublicKey(rawRepresentation: signingKey), let b = try? P384.Signing.PublicKey(rawRepresentation: classicKey), let c = try? P384.Signing.ECDSASignature(rawRepresentation: s.prefix(HybridSignature.classicSize)) else { return false }
        let first = a.isValidSignature(Data(s.dropFirst(HybridSignature.classicSize)), for: m, context: context), second = b.isValidSignature(c, for: m); return first && second
    }
    /// Both people read this aloud to be sure nobody swapped the card on the way.
    var safetyNumber: String {
        let d = Data(SHA512.hash(data: Data("foldlatch/1/card".utf8) + agreementKey + signingKey + classicKey))
        return (0..<8).map { String(format: "%05d", d.int(at: $0 * 4, as: UInt32.self) % 100_000) }.joined(separator: " ")
    }
    static func decode(_ data: Data) throws -> ContactCard {
        guard data.count < 64_000, let c = try? JSONDecoder().decode(ContactCard.self, from: data),
              (try? XWingMLKEM768X25519.PublicKey(rawRepresentation: c.agreementKey)) != nil,
              (try? MLDSA87.PublicKey(rawRepresentation: c.signingKey)) != nil, (try? P384.Signing.PublicKey(rawRepresentation: c.classicKey)) != nil else { throw VaultError.unsupported }
        return ContactCard(name: c.name.plain(60), agreementKey: c.agreementKey, signingKey: c.signingKey, classicKey: c.classicKey)
    }
}

struct ShareManifest: Codable, Sendable {
    struct Entry: Codable, Sendable { let blobID: UUID; let size: Int; let digest: Data; let item: VaultItem }
    let sender: ContactCard
    let recipient: Data
    let expiresAt: Date?
    let key: Data
    let entries: [Entry]
}

/// Share file: magic, signature, sealed manifest, then the encrypted files. The signature covers the manifest, which
/// names the recipient and holds each file's digest, so nothing can be swapped or forwarded as if newly sent.
enum SecureShare {
    static let magic = Data("HFS2".utf8), info = "foldlatch/1/share"
    private static let context = Data("foldlatch/1/share-signature".utf8)

    static func write(items: [(VaultItem, BlobReader)], place: Bool = false, from identity: Identity, name: String, to recipient: ContactCard, expiresAt: Date?, output: URL) throws {
        let work = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: work) }
        let key = SymmetricKey(size: .bits256); var entries: [ShareManifest.Entry] = [], files: [URL] = []
        for (item, reader) in items {
            let id = UUID(), sealed = work.appending(path: id.uuidString)
            try BlobCipher.encryptReader(reader, to: sealed, id: id, key: key)
            entries.append(.init(blobID: id, size: try sealed.fileSize(), digest: try sealed.sha256(), item: item.forSharing(place: place))); files.append(sealed)
        }
        let manifest = ShareManifest(sender: try identity.card(name: name), recipient: recipient.id, expiresAt: expiresAt, key: key.bytes, entries: entries)
        let body = try JSONEncoder().encode(manifest), sig = try identity.sign(body, context)
        var inner = Data(); inner.appendInt(UInt32(sig.count)); inner.append(sig); inner.append(body)
        let box = try PQBox.seal(inner, to: recipient.agreementKey, info: info)
        var head = magic; head.appendInt(UInt32(box.count)); head.append(box)
        try head.write(to: output, options: .completeFileProtection)
        let out = try FileHandle(forWritingTo: output); defer { try? out.close() }; try out.seekToEnd()
        for f in files { try f.forEachChunk { try out.write(contentsOf: $0) } }
    }

    /// Verifies everything before handing any file to `receive`.
    static func read(_ url: URL, identity: Identity, me: Data, now: Date = .now, receive: (ShareManifest, ShareManifest.Entry, BlobReader) throws -> Void) throws {
        let h = try FileHandle(forReadingFrom: url); defer { try? h.close() }
        guard let head = try h.read(upToCount: 8), head.count == 8, head.prefix(4) == magic else { throw VaultError.unsupported }
        let n = Int(head.int(at: 4, as: UInt32.self))
        guard n < 64 << 20, let box = try h.read(upToCount: n), box.count == n else { throw VaultError.damaged }
        let inner = try PQBox.open(box, with: identity.agreement(), info: info)
        guard inner.count > 4 else { throw VaultError.damaged }
        let s = Int(inner.int(at: 0, as: UInt32.self)); guard inner.count > 4 + s else { throw VaultError.damaged }
        let sig = Data(inner[4 ..< 4 + s]), body = Data(inner[(4 + s)...])
        guard let m = try? JSONDecoder().decode(ShareManifest.self, from: body) else { throw VaultError.damaged }
        guard m.sender.signed(body, sig, context) else { throw VaultError.badSignature }
        guard m.recipient == me else { throw VaultError.notForYou }
        if let e = m.expiresAt, e <= now { throw VaultError.expired }
        let work = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: work) }
        var ready: [(ShareManifest.Entry, BlobReader)] = []
        for e in m.entries {
            let f = work.appending(path: e.blobID.uuidString)
            FileManager.default.createFile(atPath: f.path, contents: nil, attributes: [.protectionKey: FileProtectionType.complete])
            let out = try FileHandle(forWritingTo: f); defer { try? out.close() }
            var left = e.size
            while left > 0 {
                guard let d = try h.read(upToCount: min(left, 1 << 20)), !d.isEmpty else { throw VaultError.damaged }
                try out.write(contentsOf: d); left -= d.count
            }
            guard try f.sha256() == e.digest else { throw VaultError.damaged }
            ready.append((e, try BlobReader(url: f, id: e.blobID, key: SymmetricKey(data: m.key))))
        }
        for (e, r) in ready { try receive(m, e, r) }
    }
}

extension BlobCipher {
    /// Re-encrypts under another key without a plaintext file in between.
    @discardableResult
    static func encryptReader(_ reader: BlobReader, to url: URL, id: UUID, key: SymmetricKey) throws -> Data {
        var pos = 0
        return try write(length: reader.length, to: url, id: id, key: key) { n in defer { pos += n }; return try reader.read(offset: pos, count: n) }
    }
}

extension URL {
    func fileSize() throws -> Int { (try FileManager.default.attributesOfItem(atPath: path)[.size] as? Int) ?? 0 }
    func forEachChunk(_ body: (Data) throws -> Void) throws {
        let h = try FileHandle(forReadingFrom: self); defer { try? h.close() }
        while try autoreleasepool(invoking: { () -> Bool in
            guard let d = try h.read(upToCount: 1 << 20), !d.isEmpty else { return false }
            try body(d); return true
        }) {}
    }
    func sha256() throws -> Data { var s = SHA256(); try forEachChunk { s.update(data: $0) }; return Data(s.finalize()) }
}

extension String {
    /// Names from other people: one line, bounded, and without invisible characters. Those can reverse how a name reads,
    /// or hide instructions meant for an AI assistant that is later shown the text.
    func plain(_ limit: Int) -> String {
        String(String.UnicodeScalarView(unicodeScalars.filter { u in !u.properties.isBidiControl && !(0xE0000...0xE007F).contains(u.value) && ![0x200B, 0x2060, 0xFEFF, 0x00AD, 0x180E].contains(u.value) && u.properties.generalCategory != .control && !u.properties.isNoncharacterCodePoint && !["\u{2028}", "\u{2029}"].contains(u) }).prefix(limit)).trimmingCharacters(in: .whitespaces)
    }
}
