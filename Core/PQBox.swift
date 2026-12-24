import CryptoKit
import Foundation

/// Post-quantum hybrid sealing: X-Wing combines ML-KEM-768 with X25519, so breaking one alone is not enough.
enum PQBox {
    static let suite = HPKE.Ciphersuite.XWingMLKEM768X25519_SHA256_AES_GCM_256
    static func seal(_ data: Data, to publicKey: Data, info: String) throws -> Data {
        var s = try HPKE.Sender(recipientKey: XWingMLKEM768X25519.PublicKey(rawRepresentation: publicKey), ciphersuite: suite, info: Data(info.utf8))
        let body = try s.seal(Padding.wrap(data))
        var out = Data(); out.appendInt(UInt32(s.encapsulatedKey.count)); out.append(s.encapsulatedKey); out.append(body); return out
    }
    static func open(_ box: Data, with key: XWingMLKEM768X25519.PrivateKey, info: String) throws -> Data {
        let box = Data(box)
        guard box.count > 4 else { throw VaultError.damaged }
        let n = Int(box.int(at: 0, as: UInt32.self))
        guard n <= 8192, box.count > 4 + n else { throw VaultError.damaged }
        do {
            var r = try HPKE.Recipient(privateKey: key, ciphersuite: suite, info: Data(info.utf8), encapsulatedKey: box[4 ..< 4 + n])
            return try Padding.unwrap(r.open(box[(4 + n)...]))
        } catch { throw VaultError.notForYou }
    }
}
