import CryptoKit
import Foundation

/// A passkey: a key pair for one site. The site only ever gets the public half, so a break-in there gives nothing away,
/// and it can't be used on a look-alike address, because iOS tells us which site is really asking.
struct Passkey: Codable, Hashable, Sendable, Identifiable {
    var id: Data
    let site: String
    var user: String
    let handle: Data
    /// The private half. It leaves the sealed store only to sign.
    let key: Data
    var made = Date.now

    init(site: String, user: String, handle: Data) { id = Data(SymmetricKey(size: .bits256).withUnsafeBytes { Array($0) }); self.site = site; self.user = user; self.handle = handle; key = P256.Signing.PrivateKey(compactRepresentable: false).rawRepresentation }

    /// One made in another app, handed over by iOS. Only the kind that every site accepts can be used here.
    init?(id: Data, site: String, user: String, handle: Data, pkcs8: Data) {
        guard !id.isEmpty, id.count <= 1023, !site.isEmpty, let k = try? P256.Signing.PrivateKey(derRepresentation: pkcs8) else { return nil }
        self.id = id; self.site = site; self.user = user; self.handle = handle; key = k.rawRepresentation
    }
    var pkcs8: Data { get throws { try P256.Signing.PrivateKey(rawRepresentation: key).derRepresentation } }

    static let es256 = -7
    /// Present, checked by face, and able to be backed up with the vault. It never claims a backup exists, because it can't know.
    private static let flags: UInt8 = 0x01 | 0x04 | 0x08
    private static func start(_ site: String, _ flags: UInt8) -> Data { Data(SHA256.hash(data: Data(site.utf8))) + [flags, 0, 0, 0, 0] }

    /// What the site stores when the passkey is made. It says nothing about the phone or the app that made it.
    func attestation() throws -> Data {
        let p = try P256.Signing.PrivateKey(rawRepresentation: key).publicKey.rawRepresentation
        // Built step by step: one long sum is too slow for some compilers to check.
        var cose = Data([0xA5, 0x01, 0x02, 0x03, 0x26, 0x20, 0x01, 0x21, 0x58, 0x20])
        cose.append(p.prefix(32)); cose.append(contentsOf: [0x22, 0x58, 0x20] as [UInt8]); cose.append(p.suffix(32))
        var auth = Self.start(site, Self.flags | 0x40)
        auth.append(Data(count: 16)); auth.append(contentsOf: [UInt8(id.count >> 8), UInt8(id.count & 255)]); auth.append(id); auth.append(cose)
        func text(_ s: String) -> Data { var d = Data([0x60 | UInt8(s.utf8.count)]); d.append(Data(s.utf8)); return d }
        // The shortest way to write the length, because strict sites refuse any other.
        let size = Data(auth.count < 256 ? [0x58, UInt8(auth.count)] : [0x59, UInt8(auth.count >> 8), UInt8(auth.count & 255)])
        var out = Data([0xA3])
        for part in [text("fmt"), text("none"), text("attStmt"), Data([0xA0]), text("authData"), size, auth] { out.append(part) }
        return out
    }
    /// Proof for one sign-in. `hash` covers the site's own one-time challenge, so an old proof is worthless.
    func sign(_ hash: Data) throws -> (auth: Data, signature: Data) {
        guard hash.count == 32 else { throw VaultError.unsupported }
        let a = Self.start(site, Self.flags); return (a, try P256.Signing.PrivateKey(rawRepresentation: key).signature(for: a + hash).derRepresentation)
    }
}
