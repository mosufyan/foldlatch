import CryptoKit
import Foundation

/// Encrypted file format. Each file has its own random AES-256 key, wrapped by the vault's file key.
/// Header (32 bytes, authenticated by the wrapped key and by every chunk): magic, blob id, chunk size, padded length.
/// The true length is sealed beside the key, so the size on disk gives little away.
/// Chunk n uses nonce n. That is safe because a file key is never reused, and it makes reordering detectable.
enum BlobCipher {
    static let magic = Data("HFB2".utf8)
    static let chunkSize = 1 << 20
    static let headerSize = 32, wrappedKeySize = 40 + Seal.overhead, tagSize = 16
    static var prefixSize: Int { headerSize + wrappedKeySize }

    static func nonce(_ index: Int) -> AES.GCM.Nonce {
        var d = Data(count: 4); d.appendInt(UInt64(index)); return try! AES.GCM.Nonce(data: d)
    }

    /// Returns the SHA-256 of the plaintext. The destination appears only once it is complete.
    @discardableResult
    static func encrypt(from source: URL, to destination: URL, id: UUID, key: SymmetricKey) throws -> Data {
        let input = try FileHandle(forReadingFrom: source); defer { try? input.close() }
        let length = Int(try input.seekToEnd()); try input.seek(toOffset: 0)
        return try write(length: length, to: destination, id: id, key: key) { n in
            var chunk = Data()
            while chunk.count < n { // read(upToCount:) may return short
                guard let part = try input.read(upToCount: n - chunk.count), !part.isEmpty else { throw VaultError.damaged }
                chunk.append(part)
            }
            return chunk
        }
    }

    @discardableResult
    static func encrypt(_ data: Data, to destination: URL, id: UUID, key: SymmetricKey) throws -> Data {
        var offset = data.startIndex
        return try write(length: data.count, to: destination, id: id, key: key) { n in
            defer { offset += n }; return data[offset ..< offset + n]
        }
    }

    static func write(length: Int, to destination: URL, id: UUID, key: SymmetricKey, next: (Int) throws -> Data) throws -> Data {
        let padded = Padding.size(length)
        var header = magic; header.append(id.data); header.appendInt(UInt32(chunkSize)); header.appendInt(UInt64(padded))
        let fileKey = SymmetricKey(size: .bits256)
        let partial = destination.appendingPathExtension("partial")
        guard FileManager.default.createFile(atPath: partial.path, contents: nil, attributes: [.protectionKey: FileProtectionType.complete]) else { throw CocoaError(.fileWriteUnknown) }
        do {
            let out = try FileHandle(forWritingTo: partial); defer { try? out.close() }
            try out.write(contentsOf: header)
            var inside = fileKey.bytes; inside.appendInt(UInt64(length)); try out.write(contentsOf: Seal.seal(inside, key, aad: header))
            var hash = SHA256(), done = 0, index = 0
            while done < padded {
                try autoreleasepool {
                    let size = min(chunkSize, padded - done); var chunk = done < length ? try next(min(size, length - done)) : Data()
                    hash.update(data: chunk); chunk += Data(count: size - chunk.count)
                    let box = try AES.GCM.seal(chunk, using: fileKey, nonce: nonce(index), authenticating: header)
                    try out.write(contentsOf: box.ciphertext); try out.write(contentsOf: box.tag)
                    done += chunk.count; index += 1
                }
            }
            try out.synchronize()
            try FileManager.default.moveItem(at: partial, to: destination)
            return Data(hash.finalize())
        } catch { try? FileManager.default.removeItem(at: partial); throw error }
    }
}

extension BlobCipher {
    /// Re-seals a file's own key under another key, in place; the contents aren't touched.
    /// Returns false if `from` doesn't open it, so a change that was cut short can be finished from either side.
    @discardableResult
    static func rewrap(_ url: URL, id: UUID, from: SymmetricKey, to: SymmetricKey) throws -> Bool {
        let h = try FileHandle(forUpdating: url); defer { try? h.close() }
        guard let prefix = try h.read(upToCount: prefixSize), prefix.count == prefixSize, prefix.prefix(4) == magic, Data(prefix[4..<20]) == id.data else { throw VaultError.damaged }
        let header = Data(prefix.prefix(headerSize))
        guard let inside = try? Seal.open(Data(prefix.dropFirst(headerSize)), from, aad: header) else { return false }
        let sealed = try Seal.seal(inside, to, aad: header); guard sealed.count == wrappedKeySize else { throw VaultError.damaged }
        try h.seek(toOffset: UInt64(headerSize)); try h.write(contentsOf: sealed); try h.synchronize()
        return true
    }
}

extension BlobCipher {
    /// The right name, sizes that add up and nothing cut short. Says nothing about whether the contents were altered.
    static func intact(_ url: URL, id: UUID) -> Bool {
        guard let h = try? FileHandle(forReadingFrom: url) else { return false }; defer { try? h.close() }
        guard let p = try? h.read(upToCount: prefixSize), p.count == prefixSize, p.prefix(4) == magic, Data(p[4..<20]) == id.data, let end = try? h.seekToEnd(), let total = Int(exactly: end) else { return false }
        let p2 = Data(p); guard Int(p2.int(at: 20, as: UInt32.self)) == chunkSize, let n = Int(exactly: p2.int(at: 24, as: UInt64.self)), n <= total else { return false }
        return total == prefixSize + n + (n + chunkSize - 1) / chunkSize * tagSize
    }
    /// Brings a backup copy's key in line with the phone's, without copying the whole file again. The rest of the two files is the same.
    static func alignPrefix(of copy: URL, to source: URL) throws {
        let s = try FileHandle(forReadingFrom: source); defer { try? s.close() }
        guard let a = try s.read(upToCount: prefixSize), a.count == prefixSize else { throw VaultError.damaged }
        let c = try FileHandle(forUpdating: copy); defer { try? c.close() }
        guard let b = try c.read(upToCount: prefixSize), b.count == prefixSize, b.prefix(headerSize) == a.prefix(headerSize) else { throw VaultError.damaged }
        if a != b { try c.seek(toOffset: 0); try c.write(contentsOf: a); try c.synchronize() }
    }
}

/// Random access to an encrypted file, so video can play without ever writing a decrypted copy.
final class BlobReader: @unchecked Sendable {
    let length: Int
    private let handle: FileHandle, header: Data, fileKey: SymmetricKey, chunkSize: Int, padded: Int
    private let lock = NSLock()
    private var cached: (Int, Data)?

    init(url: URL, id: UUID, key: SymmetricKey) throws {
        handle = try FileHandle(forReadingFrom: url)
        guard let prefix = try handle.read(upToCount: BlobCipher.prefixSize), prefix.count == BlobCipher.prefixSize,
              prefix.prefix(4) == BlobCipher.magic, prefix[4..<20] == id.data else { throw VaultError.damaged }
        header = Data(prefix.prefix(BlobCipher.headerSize))
        let inside = try Seal.open(Data(prefix.dropFirst(BlobCipher.headerSize)), key, aad: header); guard inside.count == 40 else { throw VaultError.damaged }
        fileKey = SymmetricKey(data: inside.prefix(32))
        // In a received share the sender knew this key, so sizes are still untrusted here.
        let total = Int(try handle.seekToEnd())
        guard Int(header.int(at: 20, as: UInt32.self)) == BlobCipher.chunkSize, let n = Int(exactly: header.int(at: 24, as: UInt64.self)), n <= total, let real = Int(exactly: inside.int(at: 32, as: UInt64.self)), real <= n else { throw VaultError.damaged }
        chunkSize = BlobCipher.chunkSize; padded = n; length = real
        let chunks = (padded + chunkSize - 1) / chunkSize
        guard total == BlobCipher.prefixSize + padded + chunks * BlobCipher.tagSize else { throw VaultError.damaged }
    }
    deinit { try? handle.close() }

    private func chunk(_ index: Int) throws -> Data {
        if let cached, cached.0 == index { return cached.1 }
        let size = min(chunkSize, padded - index * chunkSize)
        try handle.seek(toOffset: UInt64(BlobCipher.prefixSize + index * (chunkSize + BlobCipher.tagSize)))
        guard let raw = try handle.read(upToCount: size + BlobCipher.tagSize), raw.count == size + BlobCipher.tagSize else { throw VaultError.damaged }
        do {
            let box = try AES.GCM.SealedBox(nonce: BlobCipher.nonce(index), ciphertext: raw.prefix(size), tag: raw.suffix(BlobCipher.tagSize))
            let plain = try AES.GCM.open(box, using: fileKey, authenticating: header)
            cached = (index, plain); return plain
        } catch { throw VaultError.damaged }
    }

    func read(offset: Int, count: Int) throws -> Data {
        lock.lock(); defer { lock.unlock() }
        guard offset >= 0, count >= 0, offset <= length else { throw VaultError.damaged }
        var out = Data(), pos = offset; let end = min(length, offset + count)
        while pos < end {
            let i = pos / chunkSize, start = pos - i * chunkSize
            let c = try chunk(i), n = min(c.count - start, end - pos)
            out.append(c[c.startIndex + start ..< c.startIndex + start + n]); pos += n
        }
        return out
    }
    func readAll() throws -> Data { try read(offset: 0, count: length) }

    /// Decrypts to a file in steps, for exports. Removes the output if anything fails.
    @discardableResult
    func copy(to url: URL) throws -> Data {
        guard FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.protectionKey: FileProtectionType.complete]) else { throw CocoaError(.fileWriteUnknown) }
        do {
            let out = try FileHandle(forWritingTo: url); defer { try? out.close() }
            var hash = SHA256(), pos = 0
            while pos < length {
                try autoreleasepool { let d = try read(offset: pos, count: chunkSize); hash.update(data: d); try out.write(contentsOf: d); pos += d.count }
            }
            return Data(hash.finalize())
        } catch { try? FileManager.default.removeItem(at: url); throw error }
    }
}
