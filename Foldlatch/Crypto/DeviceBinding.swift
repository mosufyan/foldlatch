import CryptoKit
import Foundation

/// Ties PIN guessing to this phone. An ML-KEM-1024 key sits in the Secure Enclave and only this device can recover
/// the shared secret it protects. Devices without that support use a software key kept in this device's Keychain.
struct DeviceBinding: Codable {
    enum Kind: String, Codable { case secureEnclave, keychain }
    let kind: Kind
    let enclaveKey: Data?
    let encapsulated: Data
    /// A second enclave key that takes part in every guess, and how many times.
    let guessKey: Data?, rounds: Int
    static let minimumRounds = 8
    private static let seedAccount = "binding-seed", pepperAccount = "binding-pepper", guessAccount = "binding-guess"

    /// The keys this device keeps for guessing. Without them no PIN, right or wrong, can be checked again.
    static func forget() { for a in [seedAccount, pepperAccount, guessAccount] { Keychain.delete(a) } }
    /// `target`: how long, in seconds, the enclave should work on each guess.
    static func create(target: Double = 0.4) throws -> DeviceBinding {
        try Keychain.set(.random(32), pepperAccount)
        if SecureEnclave.isAvailable,
           let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, .privateKeyUsage, nil),
           let key = try? SecureEnclave.MLKEM1024.PrivateKey(accessControl: access), let r = try? key.publicKey.encapsulate(),
           let check = try? key.decapsulate(r.encapsulated), check == r.sharedSecret {
            let g = try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: access), start = ContinuousClock.now
            _ = try stretch(.random(32), rounds: minimumRounds) { try g.sharedSecretFromKeyAgreement(with: $0) }
            let each = Double((ContinuousClock.now - start) / .microseconds(1)) / 1e6 / Double(minimumRounds)
            Keychain.delete(seedAccount); Keychain.delete(guessAccount)
            return .init(kind: .secureEnclave, enclaveKey: key.dataRepresentation, encapsulated: r.encapsulated, guessKey: g.dataRepresentation, rounds: max(minimumRounds, min(400, Int(target / max(each, 1e-5)))))
        }
        let key = try MLKEM1024.PrivateKey()
        try Keychain.set(key.seedRepresentation, seedAccount)
        try Keychain.set(P256.KeyAgreement.PrivateKey().rawRepresentation, guessAccount)
        return .init(kind: .keychain, enclaveKey: nil, encapsulated: try key.publicKey.encapsulate().encapsulated, guessKey: nil, rounds: minimumRounds)
    }

    /// Without this, someone running code on a compromised phone could fetch `secret()` once and then try PINs as fast as they like.
    /// Here each guess becomes a point on the curve that nobody knows the logarithm of, and only the enclave can multiply it
    /// by its key. Each step needs the last one's answer, so guesses can't be made elsewhere, or many at once.
    func guess(_ pinBytes: Data) throws -> Data {
        guard rounds >= Self.minimumRounds else { throw VaultError.damaged }
        switch kind {
        case .secureEnclave:
            guard let guessKey, let k = try? SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: guessKey) else { throw VaultError.deviceKeyMissing }
            return try Self.stretch(pinBytes, rounds: rounds) { try k.sharedSecretFromKeyAgreement(with: $0) }
        case .keychain:
            guard let raw = try Keychain.get(Self.guessAccount) else { throw VaultError.deviceKeyMissing }
            let k = try P256.KeyAgreement.PrivateKey(rawRepresentation: raw); return try Self.stretch(pinBytes, rounds: rounds) { try k.sharedSecretFromKeyAgreement(with: $0) }
        }
    }
    private static func stretch(_ input: Data, rounds: Int, _ enclave: (P256.KeyAgreement.PublicKey) throws -> SharedSecret) throws -> Data {
        var t = input
        for i in 0..<rounds { let s = try enclave(point(t, i)).withUnsafeBytes { Data($0) }; t = KeyDerivation.hkdf(t + s, info: "foldlatch/1/guess").bytes }
        return t
    }
    /// Hashes until the result is the x-coordinate of a point, about two tries on average.
    static func point(_ t: Data, _ round: Int) -> P256.KeyAgreement.PublicKey {
        var n = UInt32(0)
        while true {
            var m = Data("foldlatch/1/guess-point".utf8); m.appendInt(UInt32(round)); m.appendInt(n); m += t
            if let p = try? P256.KeyAgreement.PublicKey(compressedRepresentation: Data([2]) + Data(SHA256.hash(data: m))) { return p }
            n += 1
        }
    }

    func secret() throws -> Data {
        guard let pepper = try Keychain.get(Self.pepperAccount) else { throw VaultError.deviceKeyMissing }
        let shared: SymmetricKey
        switch kind {
        case .secureEnclave:
            guard let enclaveKey, let key = try? SecureEnclave.MLKEM1024.PrivateKey(dataRepresentation: enclaveKey),
                  let s = try? key.decapsulate(encapsulated) else { throw VaultError.deviceKeyMissing }
            shared = s
        case .keychain:
            guard let seed = try Keychain.get(Self.seedAccount) else { throw VaultError.deviceKeyMissing }
            shared = try MLKEM1024.PrivateKey(seedRepresentation: seed, publicKey: nil).decapsulate(encapsulated)
        }
        return shared.bytes + pepper
    }
}
