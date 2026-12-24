import CryptoKit
import Foundation

/// An opened vault: which one it is, and its key.
struct VaultSession: Sendable {
    let isPrimary: Bool
    let vaultID: UUID
    let masterKey: SymmetricKey

    init(isPrimary: Bool) { self.isPrimary = isPrimary; vaultID = UUID(); masterKey = SymmetricKey(size: .bits256) }
    init(payload: Data) throws {
        let p = Data(payload)
        guard p.count == 49, p[0] <= 1, let id = UUID(data: p[1..<17]) else { throw VaultError.damaged }
        isPrimary = p[0] == 1; vaultID = id; masterKey = SymmetricKey(data: p[17...])
    }
    var payload: Data { Data([isPrimary ? 1 : 0]) + vaultID.data + masterKey.bytes }
    func key(_ purpose: String) -> SymmetricKey { KeyDerivation.hkdf(masterKey, info: "foldlatch/1/" + purpose) }
}

/// The recovery-key envelope. It needs nothing from the device, so it also travels with backups.
struct RecoveryEnvelope: Codable {
    let salt: Data, sealed: Data
    init(_ session: VaultSession, _ key: RecoveryKey) throws {
        salt = .random(32)
        sealed = try Seal.seal(session.payload, KeyDerivation.hkdf(key.bytes, salt: salt, info: "foldlatch/1/recovery"), aad: salt)
    }
    func open(_ key: RecoveryKey) throws -> VaultSession {
        guard let p = try? Seal.open(sealed, KeyDerivation.hkdf(key.bytes, salt: salt, info: "foldlatch/1/recovery"), aad: salt) else { throw VaultError.wrongRecoveryKey }
        return try VaultSession(payload: p)
    }
}

struct VaultHeader: Codable {
    var version = 1
    var salt: Data
    var iterations: Int
    var binding: DeviceBinding
    /// Main, decoy and erase, always three entries. An unused one is random bytes, which look the same as a sealed slot.
    /// Headers made before the erase PIN have two, and get the third the next time they're saved.
    var slots: [Data]
    var recovery: RecoveryEnvelope
    /// Public key used to seal break-in records while the vault is locked.
    var inboxPublicKey: Data
    /// The main vault needs a face as well as the PIN.
    var needsFace: Bool?
}

final class KeyManager: @unchecked Sendable {
    static let minimumPINLength = 6, maximumPINLength = 12
    private static let slotSize = 49 + Seal.overhead, slotAAD = Data("foldlatch/1/slot".utf8), slots = 3
    /// The erase slot holds this byte and random bytes, the same length as a vault's keys.
    private static let erasing: UInt8 = 2
    let root: URL
    private let iterations: Int
    private var headerURL: URL { root.appending(path: "header.json") }

    init(root: URL, iterations: Int = KeyDerivation.iterations) { self.root = root; self.iterations = iterations }
    static var defaultRoot: URL { URL.applicationSupportDirectory.appending(path: "Foldlatch") }

    var exists: Bool { FileManager.default.fileExists(atPath: headerURL.path) }
    func header() throws -> VaultHeader { try JSONDecoder().decode(VaultHeader.self, from: Data(contentsOf: headerURL)) }
    private func save(_ h: VaultHeader) throws {
        var h = h; while h.slots.count < Self.slots { h.slots.append(.random(Self.slotSize)) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(h).write(to: headerURL, options: [.atomic, .completeFileProtection])
    }

    /// The PIN's key alone, and with the face's secret when there is one.
    private func pinKeys(_ pin: String, _ h: VaultHeader, face: Data?) throws -> (alone: SymmetricKey, both: SymmetricKey?) {
        guard h.iterations >= iterations else { throw VaultError.damaged } // a file edited to make guessing cheaper
        let m = try h.binding.guess(KeyDerivation.pbkdf2(pin, salt: h.salt, iterations: h.iterations)) + h.binding.secret()
        return (KeyDerivation.hkdf(m, salt: h.salt, info: "foldlatch/1/pin"), face.map { KeyDerivation.hkdf(m + $0, salt: h.salt, info: "foldlatch/1/pin+face") })
    }
    private func binding() throws -> DeviceBinding { try .create(target: iterations >= KeyDerivation.iterations ? 0.4 : 0) }
    var needsFace: Bool { (try? header())?.needsFace == true }
    private func check(_ pin: String) throws {
        guard pin.count >= Self.minimumPINLength, pin.count <= Self.maximumPINLength, pin.allSatisfy({ $0.isASCII && $0.isNumber }) else { throw VaultError.pinTooShort }
    }
    private func match(_ keys: (alone: SymmetricKey, both: SymmetricKey?), _ h: VaultHeader) -> (vault: (Int, VaultSession)?, erase: Bool) {
        // Every slot is tried, three of them even in an older header, so timing doesn't reveal which matched or how many are in use.
        var found: (Int, VaultSession)?, erase = false
        for i in 0..<max(Self.slots, h.slots.count) { let s = i < h.slots.count ? h.slots[i] : .random(Self.slotSize); for key in [keys.alone, keys.both ?? SymmetricKey(size: .bits256)] {
            guard let p = try? Seal.open(s, key, aad: Self.slotAAD) else { continue }
            if p.count == 49, p[0] == Self.erasing { erase = true } else if let v = try? VaultSession(payload: p) { found = (i, v) }
        } }
        return (found, erase)
    }

    /// Creates the main vault, or re-homes a recovered one on this device under a new PIN.
    func create(pin: String, session: VaultSession = VaultSession(isPrimary: true), recovery: RecoveryKey = RecoveryKey(), inboxPublicKey: Data) throws -> (VaultSession, RecoveryKey) {
        try check(pin)
        var h = VaultHeader(salt: .random(32), iterations: iterations, binding: try binding(), slots: [], recovery: try .init(session, recovery), inboxPublicKey: inboxPublicKey)
        h.slots = [try Seal.seal(session.payload, pinKeys(pin, h, face: nil).alone, aad: Self.slotAAD), .random(Self.slotSize), .random(Self.slotSize)]
        try save(h)
        return (session, recovery)
    }

    /// `erasing`: only the lock screen acts on the erase PIN. Anywhere else it's just a wrong PIN.
    func unlock(pin: String, face: Data? = nil, erasing: Bool = false) throws -> VaultSession {
        let h = try header(), m = match(try pinKeys(pin, h, face: face), h)
        if erasing, m.erase { throw VaultError.eraseRequested }
        guard let (_, s) = m.vault else { throw VaultError.wrongPIN }
        return s
    }
    func unlock(recovery: RecoveryKey) throws -> VaultSession { try header().recovery.open(recovery) }

    /// With `face`, the main vault will need both from now on. Without it, the PIN alone, which only the owner turning it off or recovery may do.
    func changePIN(for session: VaultSession, to pin: String, face: Data? = nil) throws {
        try check(pin)
        var h = try header(); let keys = try pinKeys(pin, h, face: face)
        let m = match(keys, h); if m.erase { throw VaultError.pinUnavailable }
        if let (_, other) = m.vault, other.vaultID != session.vaultID { throw VaultError.pinUnavailable }
        let both = session.isPrimary ? keys.both : nil
        h.slots[session.isPrimary ? 0 : 1] = try Seal.seal(session.payload, both ?? keys.alone, aad: Self.slotAAD)
        if session.isPrimary { h.needsFace = both == nil ? nil : true }
        try save(h)
    }

    /// After recovery on a device whose hardware key is gone. A decoy vault can't be carried over and must be set up again.
    func rebind(_ session: VaultSession, pin: String) throws {
        try check(pin)
        var h = try header()
        h.binding = try binding(); h.salt = .random(32); h.needsFace = nil
        h.slots = [try Seal.seal(session.payload, pinKeys(pin, h, face: nil).alone, aad: Self.slotAAD), .random(Self.slotSize), .random(Self.slotSize)]
        try save(h)
    }

    func createDecoy(pin: String, face: Data? = nil) throws -> VaultSession {
        try check(pin)
        var h = try header(); let keys = try pinKeys(pin, h, face: face)
        let m = match(keys, h); guard m.vault == nil, !m.erase else { throw VaultError.pinUnavailable }
        let s = VaultSession(isPrimary: false)
        h.slots[1] = try Seal.seal(s.payload, keys.alone, aad: Self.slotAAD)
        try save(h); return s
    }
    func removeDecoy() throws { var h = try header(); h.slots[1] = .random(Self.slotSize); try save(h) }

    /// A PIN that, typed on the lock screen, erases everything. It can't be the same as either vault's PIN.
    func createErase(pin: String) throws {
        try check(pin)
        var h = try header(); let m = match(try pinKeys(pin, h, face: nil), h)
        guard m.vault == nil else { throw VaultError.pinUnavailable } // setting the same erase PIN again is fine
        while h.slots.count < Self.slots { h.slots.append(.random(Self.slotSize)) }
        h.slots[2] = try Seal.seal(Data([Self.erasing]) + .random(48), pinKeys(pin, h, face: nil).alone, aad: Self.slotAAD)
        try save(h)
    }
    func removeErase() throws { var h = try header(); while h.slots.count < Self.slots { h.slots.append(.random(Self.slotSize)) }; h.slots[2] = .random(Self.slotSize); try save(h) }
    /// The header goes first: without it, and the hardware-bound keys it names, nothing in the vault can be read, the recovery key included.
    func destroy() {
        try? FileManager.default.removeItem(at: headerURL); DeviceBinding.forget()
        try? FileManager.default.removeItem(at: root)
    }

    /// Called only after the owner confirms the new key is saved, so the old one works until then.
    /// The decoy vault has no recovery key; it accepts the call and changes nothing, so it doesn't stand out.
    func setRecoveryKey(_ k: RecoveryKey, for session: VaultSession) throws {
        guard session.isPrimary else { return }
        var h = try header(); h.recovery = try .init(session, k); try save(h)
    }
}
