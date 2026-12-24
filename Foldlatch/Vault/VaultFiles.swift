import CryptoKit
import Foundation

/// Reads and writes one vault's encrypted files. Contains no UI state, so it can work off the main thread.
struct VaultFiles: Sendable {
    let directory: URL
    let vaultID: UUID
    private let blobKey: SymmetricKey, indexKey: SymmetricKey
    private var blobs: URL { directory.appending(path: "blobs") }
    private var indexURL: URL { directory.appending(path: "index.bin") }
    private var previousURL: URL { directory.appending(path: "index.previous") }

    init(root: URL, session: VaultSession) throws {
        directory = Self.directory(root: root, id: session.vaultID); vaultID = session.vaultID
        blobKey = session.key("files"); indexKey = session.key("index")
        try FileManager.default.createDirectory(at: directory.appending(path: "blobs"), withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
    }
    static func directory(root: URL, id: UUID) -> URL { root.appending(path: "vaults/\(id.uuidString)") }

    func url(_ id: UUID) -> URL { blobs.appending(path: id.uuidString) }
    func store(file: URL) throws -> (UUID, Data) { let id = UUID(); return (id, try BlobCipher.encrypt(from: file, to: url(id), id: id, key: blobKey)) }
    func store(data: Data) throws -> (UUID, Data) { let id = UUID(); return (id, try BlobCipher.encrypt(data, to: url(id), id: id, key: blobKey)) }
    func store(reader: BlobReader) throws -> (UUID, Data) { let id = UUID(); return (id, try BlobCipher.encryptReader(reader, to: url(id), id: id, key: blobKey)) }
    func reader(_ id: UUID) throws -> BlobReader { try BlobReader(url: url(id), id: id, key: blobKey) }
    func reader(_ id: UUID, at url: URL) throws -> BlobReader { try BlobReader(url: url, id: id, key: blobKey) }
    /// Moves a file between the vault's key and another one. Either side left out means the vault's own.
    @discardableResult func rewrap(_ id: UUID, from: SymmetricKey? = nil, to: SymmetricKey? = nil) throws -> Bool { try BlobCipher.rewrap(url(id), id: id, from: from ?? blobKey, to: to ?? blobKey) }
    func remove(_ id: UUID) { try? FileManager.default.removeItem(at: url(id)) }
    func storedIDs() -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: blobs.path)) ?? [] }

    func sealIndex(_ index: VaultIndex) throws -> Data { try Seal.seal(Padding.wrap(JSONEncoder().encode(index)), indexKey, aad: vaultID.data) }
    func openIndex(_ data: Data) throws -> VaultIndex {
        guard let i = try? JSONDecoder().decode(VaultIndex.self, from: Padding.unwrap(Seal.open(data, indexKey, aad: vaultID.data))) else { throw VaultError.damaged }
        return i
    }
    /// `rotate` is false right after a fallback, so the good older copy isn't replaced by the damaged one.
    func save(_ index: VaultIndex, rotate: Bool = true) throws {
        let data = try sealIndex(index), fm = FileManager.default
        if rotate, fm.fileExists(atPath: indexURL.path) {
            try? fm.removeItem(at: previousURL); try? fm.copyItem(at: indexURL, to: previousURL)
        }
        try data.write(to: indexURL, options: [.atomic, .completeFileProtection])
    }
    /// A damaged index is an error, never an empty vault. The flag says the older copy had to be used.
    func load() throws -> (VaultIndex, usedPrevious: Bool)? {
        let fm = FileManager.default
        let hasMain = fm.fileExists(atPath: indexURL.path), hasPrevious = fm.fileExists(atPath: previousURL.path)
        guard hasMain || hasPrevious else {
            guard storedIDs().isEmpty else { throw VaultError.damaged }
            return nil
        }
        if hasMain, let i = try? openIndex(Data(contentsOf: indexURL)) { return (i, false) }
        guard hasPrevious else { throw VaultError.damaged }
        return (try openIndex(Data(contentsOf: previousURL)), true)
    }
}
