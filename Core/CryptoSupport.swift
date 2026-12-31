import CommonCrypto
import CryptoKit
import Foundation
import Security

extension String {
    /// "^[3 item](inflect: true)" turned into "3 items". Needed wherever the sentence is picked in code: SwiftUI only does this itself for text written straight into a view.
    static func inflect(_ v: String.LocalizationValue) -> String { String(AttributedString(localized: v).characters) }
}

extension Data {
    /// Compares every byte whatever the first difference, so the time taken says nothing about how close a guess was.
    func sameBytes(as other: Data) -> Bool { guard count == other.count else { return false }; var d: UInt8 = 0; for (a, b) in zip(self, other) { d |= a ^ b }; return d == 0 }
}

enum VaultError: LocalizedError, Equatable {
    case wrongPIN, eraseRequested, wrongRecoveryKey, needsRecoveryKey, albumShut, pinUnavailable, pinTooShort, damaged, deviceKeyMissing, stillMoving
    case weakLinkPassword, chatBusy, beingRecorded, ownInvite, alreadyChatting, mustWait, busy, incompleteBackup(Int), originalsMissing(Int), restoreIncomplete(Int, of: Int), lockedOut, offline, badEmail, tooBig, lockedExport, faceNeeded, rolledBack, notMember, unknownOwner, closed, notFound, notForYou, expired, badSignature, backupUnavailable, unsupported, keychain(Int32)

    var errorDescription: String? {
        switch self {
        case .wrongPIN, .eraseRequested: "That PIN didn’t match."
        case .wrongRecoveryKey: "That recovery key didn’t match this vault."
        case .needsRecoveryKey: "Type your recovery key once first, under Tools, Can you get back in? An album’s PIN can then be undone with it if it’s ever forgotten."
        case .albumShut: "This is in an album that’s shut. Open the album with its PIN first."
        case .stillMoving: "Something in this album is still being moved. Try again in a moment."
        case .pinUnavailable: "Choose a different PIN."
        case .pinTooShort: "Use at least 6 digits."
        case .damaged: "This file is damaged or was changed, so Foldlatch won’t open it."
        case .deviceKeyMissing: "This vault was moved from another device. Use your recovery key to open it."
        case .weakLinkPassword: "This link needs a password that’s hard to guess. Tap Make one that’s easy to say."
        case .chatBusy: "Too much is waiting to be sent. Try again in a minute."
        case .beingRecorded: "Your screen is being recorded or shared, so this stays shut. It hasn’t been used up."
        case .ownInvite: "That’s your own invitation. Send it to the other person."
        case .alreadyChatting: "You already have a chat with this person."
        case .closed: "The vault locked before this finished."
        case .mustWait: "Big changes are slowed down. Start the one-hour wait in Settings, Slow down big changes."
        case .busy: "A backup is already running."
        case .incompleteBackup(let n): "\(n) item\(n == 1 ? "" : "s") couldn’t be backed up because their files are missing. Everything else was."
        case .originalsMissing(let n): "\(n) full-size original\(n == 1 ? "" : "s") couldn’t be found in the old folder or this one."
        case .restoreIncomplete(let n, let t): "\(n) of \(t) items are missing or damaged in this backup."
        case .lockedOut: "Too many wrong PINs. Wait a while and try again."
        case .offline: "The service didn’t answer. Check your connection and try again."
        case .badEmail: "Check the email addresses."
        case .tooBig: "That’s more than one link can carry. Choose fewer or shorter items, up to about 100 MB."
        case .lockedExport: "That export has its own password. Export again without one, import it here, then delete the file."
        case .faceNeeded: "This needs your face as well as your PIN. If you changed the enrolled face, use your recovery key."
        case .rolledBack: "The shared folder holds an older or different version than this phone has already seen. Foldlatch stopped, in case someone changed it on purpose. Ask the owner."
        case .notMember: "You’re not on this shared vault’s member list. Ask its owner."
        case .unknownOwner: "This shared vault belongs to someone who isn’t in your people yet. Add their card and compare safety numbers first."
        case .notFound: "That item is no longer in the vault."
        case .notForYou: "This share was sealed for someone else."
        case .expired: "This share has expired."
        case .badSignature: "This share’s signature isn’t valid, so it may have been altered."
        case .backupUnavailable: "Foldlatch can’t reach the backup folder. Choose it again."
        case .unsupported: "Foldlatch can’t read this kind of file."
        case .keychain(let s): "The Keychain refused the request (\(s))."
        }
    }
}

enum KeyDerivation {
    static let iterations = 600_000

    static func pbkdf2(_ secret: String, salt: Data, iterations: Int) throws -> Data {
        var out = [UInt8](repeating: 0, count: 64)
        let pw = Array(secret.utf8).map { CChar(bitPattern: $0) }
        let status = salt.withUnsafeBytes { s in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), pw, pw.count, s.bindMemory(to: UInt8.self).baseAddress, salt.count,
                                 CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA512), UInt32(iterations), &out, out.count)
        }
        guard status == kCCSuccess else { throw VaultError.damaged }
        defer { out.withUnsafeMutableBytes { memset_s($0.baseAddress!, $0.count, 0, $0.count) } }
        return Data(out)
    }

    static func hkdf(_ input: Data, salt: Data = Data(), info: String) -> SymmetricKey {
        HKDF<SHA512>.deriveKey(inputKeyMaterial: SymmetricKey(data: input), salt: salt, info: Data(info.utf8), outputByteCount: 32)
    }

    static func hkdf(_ key: SymmetricKey, info: String) -> SymmetricKey {
        HKDF<SHA512>.deriveKey(inputKeyMaterial: key, info: Data(info.utf8), outputByteCount: 32)
    }
}

extension SymmetricKey { var bytes: Data { withUnsafeBytes { Data($0) } } }

extension Data {
    /// Traps rather than returning weak bytes: continuing without randomness would be unsafe.
    static func random(_ count: Int) -> Data {
        var d = Data(count: count)
        let s = d.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, count, $0.baseAddress!) }
        precondition(s == errSecSuccess, "No secure randomness")
        return d
    }
    mutating func appendInt<T: FixedWidthInteger>(_ v: T) { Swift.withUnsafeBytes(of: v.bigEndian) { append(contentsOf: $0) } }
    func int<T: FixedWidthInteger>(at offset: Int, as: T.Type) -> T {
        self[startIndex + offset ..< startIndex + offset + MemoryLayout<T>.size].reduce(T(0)) { ($0 << 8) | T($1) }
    }
}

extension UUID {
    var data: Data { withUnsafeBytes(of: uuid) { Data($0) } }
    init?(data: Data) {
        guard data.count == 16 else { return nil }
        var u: uuid_t = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
        withUnsafeMutableBytes(of: &u) { _ = data.copyBytes(to: $0) }
        self.init(uuid: u)
    }
}

enum Seal {
    static let overhead = 32 + 12 + 16
    /// AES-GCM alone lets a crafted message open under two different keys. The first 32 bytes name the one key, nonce and
    /// context this was sealed with, and are checked before anything is decrypted.
    private static func parts(_ key: SymmetricKey, _ nonce: Data, _ aad: Data) -> (SymmetricKey, Data) {
        let salt = nonce + Data(SHA512.hash(data: aad))
        return (HKDF<SHA512>.deriveKey(inputKeyMaterial: key, salt: salt, info: Data("foldlatch/1/seal".utf8), outputByteCount: 32), HKDF<SHA512>.deriveKey(inputKeyMaterial: key, salt: salt, info: Data("foldlatch/1/commit".utf8), outputByteCount: 32).bytes)
    }
    static func seal(_ data: Data, _ key: SymmetricKey, aad: Data) throws -> Data {
        let n = Data.random(12), (k, commit) = parts(key, n, aad)
        return try commit + AES.GCM.seal(data, using: k, nonce: .init(data: n), authenticating: aad).combined!
    }
    static func open(_ data: Data, _ key: SymmetricKey, aad: Data) throws -> Data {
        let d = Data(data); guard d.count >= overhead else { throw VaultError.damaged }
        let (k, commit) = parts(key, d[32..<44], aad)
        guard SymmetricKey(data: commit) == SymmetricKey(data: d.prefix(32)) else { throw VaultError.damaged } // constant time
        do { return try AES.GCM.open(AES.GCM.SealedBox(combined: Data(d.dropFirst(32))), using: k, authenticating: aad) } catch { throw VaultError.damaged }
    }
}

enum Keychain {
    static let service = "com.foldlatch.vault"
    private static func query(_ account: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
    }
    static func set(_ data: Data, _ account: String, access: SecAccessControl? = nil) throws {
        // Updated in place when possible: deleting first would lose the old value if adding then failed, as it does on a locked phone.
        if access == nil, SecItemUpdate(query(account) as CFDictionary, [kSecValueData: data] as CFDictionary) == errSecSuccess { return }
        var q = query(account)
        if access != nil { SecItemDelete(q as CFDictionary) }
        q[kSecValueData] = data
        if let access { q[kSecAttrAccessControl] = access } else { q[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly }
        let s = SecItemAdd(q as CFDictionary, nil)
        guard s == errSecSuccess else { throw VaultError.keychain(s) }
    }
    static func get(_ account: String) throws -> Data? {
        var q = query(account); q[kSecReturnData] = true
        var out: CFTypeRef?
        let s = SecItemCopyMatching(q as CFDictionary, &out)
        if s == errSecItemNotFound { return nil }
        guard s == errSecSuccess else { throw VaultError.keychain(s) }
        return out as? Data
    }
    static func delete(_ account: String) { SecItemDelete(query(account) as CFDictionary) }
}
