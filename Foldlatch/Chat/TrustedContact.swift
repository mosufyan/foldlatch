import CryptoKit
import Foundation

/// What the trusted person's phone keeps: where the sealed key waits, and the token that asks for it.
struct TrustCard: Codable, Hashable, Sendable {
    let id: String, token: String, days: Int
    var isWellFormed: Bool { id.count == 22 && Data(base64URL: id)?.count == 16 && token.count == 43 && Data(base64URL: token)?.count == 32 && Trusted.days.contains(days) }
}
/// Where my asking stands, as the relay last said.
struct TrustAsk: Codable, Hashable, Sendable { var asked: Date?, opens: Date?, refused: Date? }
/// The owner's side: who they chose, and whether that person has asked.
struct TrustSet: Codable, Hashable, Sendable {
    let id: String, owner: String, talk: UUID, days: Int, made: Date, server: URL
    var name: String
    var mailed: Bool
    var asked: Date?
    /// The ask the owner has already seen, so the warning shows once per ask.
    var noticed: Date?
    /// They ended the chat, so their phone no longer has what it needs to ask.
    var left: Bool?
    var opens: Date? { asked.map { $0.addingTimeInterval(Double(days) * 86_400) } }
}
/// What the trusted person finally receives.
struct TrustGift: Codable, Sendable { let key: String, from: String, note: String }

enum Trusted {
    static let info = "foldlatch/1/trust"
    static let days = [1, 2, 7, 14, 30]
    /// The owner's email, sealed so the relay can read it only with the trusted person's token, which it sees only when they ask.
    static func seal(mail: String, for token: String) throws -> String {
        let k = SymmetricKey(data: SHA256.hash(data: Data(("foldlatch/1/trust-mail|" + token).utf8)))
        guard let box = try AES.GCM.seal(Data(mail.utf8), using: k).combined else { throw VaultError.damaged }
        return box.base64EncodedString()
    }
    static func open(_ box: Data, with identity: Identity) throws -> TrustGift {
        guard let d = try? PQBox.open(box, with: identity.agreement(), info: info), let g = try? JSONDecoder().decode(TrustGift.self, from: d), (try? RecoveryKey(text: g.key)) != nil else { throw VaultError.damaged }
        return g
    }
}

extension ChatCenter {
    /// Makes this person my trusted contact. The recovery key is checked against this vault, sealed for them, and never kept.
    func trust(_ id: UUID, key: RecoveryKey, manager: KeyManager, days: Int, mail: String?, note: String) async throws {
        guard Trusted.days.contains(days), let t = talk(id), t.stage == .open, t.verified, let them = t.them else { throw VaultError.unsupported }
        // The decoy can't hand out a key, and says only what a wrong key would.
        guard store.session.isPrimary else { throw VaultError.wrongRecoveryKey }
        let s = try manager.unlock(recovery: key)
        guard s.vaultID == store.session.vaultID, s.masterKey.bytes == store.session.masterKey.bytes else { throw VaultError.wrongRecoveryKey }
        await untrust()
        let gift = TrustGift(key: key.text, from: me.profile.name.plain(80), note: note.plain(600))
        let box = try PQBox.seal(JSONEncoder().encode(gift), to: them.agreementKey, info: Trusted.info)
        let tid = ChatRelay.address(), owner = ChatRelay.token(), contact = ChatRelay.token()
        let address = mail.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
        try await ChatRelay(server: t.server).makeTrust(id: tid, owner: owner, contact: contact, days: days, box: box, mail: try address.map { try Trusted.seal(mail: $0, for: contact) })
        try store.update { $0.trusted = TrustSet(id: tid, owner: owner, talk: id, days: days, made: .now, server: t.server, name: t.name, mailed: address != nil) }
        try await say(.trust(TrustCard(id: tid, token: contact, days: days)), in: id)
    }
    /// Stops it on the relay, and tells them if the chat is still open.
    func untrust() async {
        guard let s = store.index.trusted else { return }
        await store.cancelTrust()
        if store.index.trusted == nil, talk(s.talk)?.stage == .open { _ = try? await say(.untrust(s.id), in: s.talk) }
    }

    // MARK: The trusted person's side

    func askAccess(_ id: UUID) async throws {
        guard let t = talk(id), let c = t.trust else { return }
        let st = try await ChatRelay(server: t.server).askTrust(c.id, contact: c.token)
        try change(id) { $0.trustAsk = .init(asked: st.askedAt, opens: st.opensAt, refused: st.refused.map { Date(timeIntervalSince1970: $0 / 1000) }) }
    }
    func refreshAccess(_ id: UUID) async {
        guard let t = talk(id), let c = t.trust else { return }
        do { let st = try await ChatRelay(server: t.server).trustAsked(c.id, contact: c.token); try? change(id) { $0.trustAsk = .init(asked: st.askedAt, opens: st.opensAt, refused: st.refused.map { Date(timeIntervalSince1970: $0 / 1000) }) } }
        catch VaultError.notFound { try? change(id) { $0.trust = nil; $0.trustAsk = nil } } catch {}
    }
    func openAccess(_ id: UUID) async throws -> TrustGift {
        guard let t = talk(id), let c = t.trust else { throw VaultError.notFound }
        let box = try await ChatRelay(server: t.server).openTrust(c.id, contact: c.token)
        return try Trusted.open(box, with: store.index.identity)
    }
}

/// The owner's side, which Settings uses too. Only the main vault has one.
extension VaultStore {
    /// Asks the relay whether they've asked. Done when the vault opens.
    func checkTrust() async {
        guard session.isPrimary else { return }; await endTrusts(); guard let s = index.trusted else { return }
        do { let st = try await ChatRelay(server: s.server).trustStatus(s.id, owner: s.owner); if st.askedAt != s.asked { try? update { $0.trusted?.asked = st.askedAt } } }
        catch VaultError.notFound { try? update { $0.trusted = nil } } catch {}
    }
    func refuseTrust() async throws {
        guard let s = index.trusted else { return }
        _ = try await ChatRelay(server: s.server).refuseTrust(s.id, owner: s.owner); try update { $0.trusted?.asked = nil; $0.trusted?.noticed = nil }
    }
    /// Stops it here at once, then on the relay. The token that deletes the sealed key is kept until the relay says it's gone,
    /// so stopping without a connection can't leave a key behind that nobody could take back.
    func cancelTrust() async { dropTrust(); await endTrusts() }
    func dropTrust() { guard let s = index.trusted else { return }; try? update { $0.trusted = nil; $0.trustEnding = ($0.trustEnding ?? []) + [s] } }
    /// Tried again each time the vault opens.
    func endTrusts() async {
        for s in index.trustEnding ?? [] where await ChatRelay(server: s.server).cancelTrust(s.id, owner: s.owner) {
            try? update { x in let rest = (x.trustEnding ?? []).filter { $0.id != s.id }; x.trustEnding = rest.isEmpty ? nil : rest }
        }
    }
}
