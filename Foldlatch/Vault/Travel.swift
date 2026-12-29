import CryptoKit
import Foundation

/// What travel mode left behind. The sealed pack and the files it holds the key to stay on the phone and in backups,
/// but nothing on the phone can open them: only the recovery key can.
struct TravelState: Codable, Equatable, Sendable {
    var pack: UUID
    var files: [UUID]
    var since: Date
    var albums: Int, items: Int, records: Int
    var all: [UUID] { files + [pack] }
}

/// Everything travel mode took out of the index, with the key that now seals its files.
struct TravelPack: Codable, Sendable {
    var items: [VaultItem]
    var albums: [Album]
    var records: [PrivateRecord]
    var fileKey: Data
    var webAlbum: UUID?
    /// Where every album sat, so the ones that come back take their old places.
    var albumOrder: [UUID]? = nil
}

enum Travel {
    static let info = "foldlatch/1/travel"
    /// Worked out from the recovery key each time it's typed, and never kept. Only its public half is stored, to seal with.
    static func key(_ r: RecoveryKey) throws -> XWingMLKEM768X25519.PrivateKey {
        try .init(seedRepresentation: KeyDerivation.hkdf(r.bytes, info: info).bytes, publicKey: nil)
    }
    static func seal(_ pack: TravelPack, to publicKey: Data) throws -> Data { try PQBox.seal(JSONEncoder().encode(pack), to: publicKey, info: info) }
    static func open(_ box: Data, _ r: RecoveryKey) throws -> TravelPack {
        guard let d = try? PQBox.open(box, with: key(r), info: info), let p = try? JSONDecoder().decode(TravelPack.self, from: d), p.fileKey.count == 32 else { throw VaultError.wrongRecoveryKey }
        return p
    }
}

extension VaultStore {
    /// Proves the recovery key belongs to this vault, then keeps the public half that travel mode seals with.
    /// A decoy works the same way with the last key it showed, so the screen gives nothing away there.
    func setUpTravel(_ r: RecoveryKey, manager: KeyManager) throws {
        if session.isPrimary {
            let s = try manager.unlock(recovery: r)
            guard s.vaultID == session.vaultID, s.masterKey.bytes == session.masterKey.bytes else { throw VaultError.wrongRecoveryKey }
        } else { guard let made = index.keyMade, r.digest == made else { throw VaultError.wrongRecoveryKey } }
        let pub = try Travel.key(r).publicKey.rawRepresentation
        try update { $0.travelKey = pub }
    }

    /// Records that leave with "Passwords and records": everything of the owner's own. Shared vaults stay, because others keep them too.
    var travellingRecords: [PrivateRecord] { index.records.filter { $0.vault == nil } }

    /// Takes the chosen albums, and the owner's records if asked, out of the vault. Their files are re-sealed with a new key,
    /// and that key goes, with the index entries, into a pack only the recovery key opens.
    func leave(albums: Set<UUID>, records: Bool) async throws {
        guard let pub = index.travelKey, index.travel == nil else { throw VaultError.unsupported }
        let items = index.items.filter { $0.albumID.map(albums.contains) ?? false }
        let gone = index.albums.filter { albums.contains($0.id) }, recs = records ? travellingRecords : []
        guard !items.isEmpty || !gone.isEmpty || !recs.isEmpty else { return }
        let fileKey = SymmetricKey(size: .bits256), web = index.webAlbum.flatMap { albums.contains($0) ? $0 : nil }
        let box = try Travel.seal(.init(items: items, albums: gone, records: recs, fileKey: fileKey.bytes, webAlbum: web, albumOrder: index.albums.map(\.id)), to: pub)
        // The pack is written before anything leaves the index, so an interruption can always be undone.
        let packID = UUID(), ids = Set(items.map(\.id)), recIDs = Set(recs.map(\.id)), owned = items.flatMap(\.files)
        try box.write(to: files.url(packID), options: [.atomic, .completeFileProtection])
        do {
            try update { x in
                x.items.removeAll { ids.contains($0.id) }; x.albums.removeAll { albums.contains($0.id) }; x.records.removeAll { recIDs.contains($0.id) }
                if web != nil { x.webAlbum = nil }
                x.travel = .init(pack: packID, files: owned, since: .now, albums: gone.count, items: items.count, records: recs.count)
            }
        } catch { files.remove(packID); throw error }
        // Saved once more, so the spare copy of the index no longer lists them either.
        try update { _ in }
        // A PIN album's files stay under that album's key, which leaves with the album, so they aren't moved again below.
        for a in albums { closeAlbum(a) }; thumbnails.removeAllObjects()
        let files = files
        try await MediaTools.work { for id in owned { _ = try? files.rewrap(id, to: fileKey) } }
    }

    /// Puts everything back. Files already back under the vault's key, after an interruption, are left as they are.
    func bringBack(_ r: RecoveryKey) async throws {
        guard let t = index.travel else { return }
        let box: Data; do { box = try Data(contentsOf: files.url(t.pack)) } catch { throw VaultError.damaged }
        let pack = try Travel.open(box, r), fileKey = SymmetricKey(data: pack.fileKey), files = files
        try await MediaTools.work { for id in t.files { _ = try? files.rewrap(id, from: fileKey) } }
        try update { x in
            let items = Set(x.items.map(\.id)), albums = Set(x.albums.map(\.id)), recs = Set(x.records.map(\.id))
            x.items += pack.items.filter { !items.contains($0.id) }; x.albums += pack.albums.filter { !albums.contains($0.id) }; x.records += pack.records.filter { !recs.contains($0.id) }
            if x.webAlbum == nil { x.webAlbum = pack.webAlbum }
            if let order = pack.albumOrder { let at = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a }); x.albums = x.albums.enumerated().sorted { (at[$0.element.id] ?? order.count + $0.offset, $0.offset) < (at[$1.element.id] ?? order.count + $1.offset, $1.offset) }.map(\.element) }
            x.travel = nil
        }
        files.remove(t.pack); thumbnails.removeAllObjects()
    }
}

extension VaultStore {
    /// Logins on the breached list that still apply: a password changed since then clears it.
    var breachedNow: Set<UUID> {
        guard index.breachWatch == true, let b = index.breached, let when = index.breachChecked else { return [] }
        return Set(b.keys.filter { id in index.records.contains { $0.id == id && $0.archived != true && BreachWatch.changed($0) <= when } })
    }
    /// Looks at most once a day, unless asked to now. Only the main vault looks, so the decoy never reaches out.
    func watchBreaches(force: Bool = false, fetch: @escaping LeakCheck.Fetch = LeakCheck.fetch) async throws {
        guard session.isPrimary, index.breachWatch == true else { return }
        if !force, let d = index.breachChecked, d > .now.addingTimeInterval(-86_400) { return }
        let list = try await BreachWatch.list(fetch: fetch), found = BreachWatch.match(index.records, list)
        try update { $0.breached = found.isEmpty ? nil : found; $0.breachChecked = .now }
    }
}
