import CryptoKit
import Foundation

/// The keys of the PIN albums that are open now, and of ones whose PIN was just removed. Shared by every copy of the vault's
/// `VaultFiles`, so work already under way off the main thread sees an album close.
final class KeyRing: @unchecked Sendable {
    private let lock = NSLock()
    private var keys: [UUID: SymmetricKey] = [:]
    var all: [SymmetricKey] { lock.withLock { Array(keys.values) } }
    subscript(_ id: UUID) -> SymmetricKey? {
        get { lock.withLock { keys[id] } }
        set { lock.withLock { keys[id] = newValue } }
    }
    func clear() { lock.withLock { keys = [:] } }
}

/// Reads and writes one vault's encrypted files. Contains no UI state, so it can work off the main thread.
struct VaultFiles: Sendable {
    let directory: URL
    let vaultID: UUID
    private let blobKey: SymmetricKey, indexKey: SymmetricKey
    let ring = KeyRing()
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
    func reader(_ id: UUID) throws -> BlobReader { try reader(id, at: url(id)) }
    /// A file in a PIN album opens only while that album's key is on the ring.
    func reader(_ id: UUID, at url: URL, also: [SymmetricKey] = []) throws -> BlobReader {
        do { return try BlobReader(url: url, id: id, key: blobKey) } catch {
            for k in also + ring.all { if let r = try? BlobReader(url: url, id: id, key: k) { return r } }
            throw error
        }
    }
    /// Opens a copy only if it is under the vault's own key, whatever albums are open.
    func ownReader(_ id: UUID, at url: URL) throws -> BlobReader { try BlobReader(url: url, id: id, key: blobKey) }
    /// The same as `shift`, for a copy kept elsewhere. False if it isn't under `to` afterwards.
    func shift(_ id: UUID, at u: URL, from: [SymmetricKey?], to: SymmetricKey?) throws -> Bool {
        let to = to ?? blobKey
        if (try? BlobReader(url: u, id: id, key: to)) != nil { return true }
        for k in from where try BlobCipher.rewrap(u, id: id, from: k ?? blobKey, to: to) { return true }
        return false
    }
    /// Moves a file from one key to another, and says whether it is under `to` now. `nil` stands for the vault's own key.
    /// A file that isn't on this phone counts as done, and so does one already there, so an interrupted move can be repeated.
    func shift(_ id: UUID, from: [SymmetricKey?], to: SymmetricKey?) -> Bool {
        let u = url(id), to = to ?? blobKey
        guard FileManager.default.fileExists(atPath: u.path) else { return true }
        if (try? BlobReader(url: u, id: id, key: to)) != nil { return true }
        for k in from where (try? BlobCipher.rewrap(u, id: id, from: k ?? blobKey, to: to)) == true { return true }
        return false
    }
    /// Whether a file is under this key now. One that isn't on this phone counts as there.
    func under(_ id: UUID, _ key: SymmetricKey?) -> Bool {
        let u = url(id); return !FileManager.default.fileExists(atPath: u.path) || (try? BlobReader(url: u, id: id, key: key ?? blobKey)) != nil
    }
    /// Whether a file has the shape of a whole sealed file, which can be told without any key.
    static func intact(_ id: UUID, at url: URL) -> Bool { BlobCipher.intact(url, id: id) }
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
