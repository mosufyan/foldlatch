import CryptoKit
import Foundation

/// What travel mode left behind. The sealed pack and the files it holds the key to stay on the phone and in backups,
/// but nothing on the phone can open them: only the recovery key can.
struct TravelState: Codable, Equatable, Sendable {
    var pack: UUID
    var files: [UUID]
    var since: Date
    var albums: Int, items: Int, records: Int
    /// The key these files are going under, kept only until every one of them is. While it's here an interruption can be finished.
    var pending: Data? = nil
    /// Originals that space saver keeps only in the backup folder. They get a key of their own, which is kept until a backup has put them under it.
    var far: [UUID]? = nil
    var farKey: Data? = nil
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
    /// The key for originals in the backup folder. It can't be turned back into the one that seals the files here.
    static func farKey(_ fileKey: SymmetricKey) -> SymmetricKey { KeyDerivation.hkdf(fileKey, info: "foldlatch/1/travel-originals") }
    /// Moves files between keys; nil stands for the vault's own. One that is damaged, or under a PIN album's key, stays as it is.
    /// If any can't be reached now the rest are still moved, and then it throws.
    static func move(_ ids: [UUID], in files: VaultFiles, from: [SymmetricKey?], to: SymmetricKey?) throws {
        var stuck: Error?
        for id in ids where FileManager.default.fileExists(atPath: files.url(id).path) {
            do { for k in from where try files.rewrap(id, from: k, to: to) { break } } catch VaultError.damaged {} catch { stuck = error }
        }
        if let stuck { throw stuck }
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
    /// False if some files couldn't be sealed yet. That is finished the next time the vault opens, or when asked.
    @discardableResult func leave(albums: Set<UUID>, records: Bool) async throws -> Bool {
        guard let pub = index.travelKey, index.travel == nil else { throw VaultError.unsupported }
        guard rekeyingNow == 0 else { throw VaultError.stillMoving }
        let items = index.items.filter { $0.albumID.map(albums.contains) ?? false }
        let gone = index.albums.filter { albums.contains($0.id) }, recs = records ? travellingRecords : []
        guard !items.isEmpty || !gone.isEmpty || !recs.isEmpty else { return true }
        let fileKey = SymmetricKey(size: .bits256), web = index.webAlbum.flatMap { albums.contains($0) ? $0 : nil }
        let box = try Travel.seal(.init(items: items, albums: gone, records: recs, fileKey: fileKey.bytes, webAlbum: web, albumOrder: index.albums.map(\.id)), to: pub)
        // The pack is written before anything leaves the index, so an interruption can always be undone.
        let packID = UUID(), ids = Set(items.map(\.id)), recIDs = Set(recs.map(\.id)), owned = items.flatMap(\.files)
        let moving = Self.changing(items), far = items.filter { $0.sealed == nil && $0.originalKey == nil }.compactMap(\.originalBlobID)
        startRekeying(); defer { endRekeying() }
        try box.write(to: files.url(packID), options: [.atomic, .completeFileProtection])
        do {
            try update { x in
                x.items.removeAll { ids.contains($0.id) }; x.albums.removeAll { albums.contains($0.id) }; x.records.removeAll { recIDs.contains($0.id) }
                if web != nil { x.webAlbum = nil }
                x.travel = .init(pack: packID, files: owned, since: .now, albums: gone.count, items: items.count, records: recs.count, pending: fileKey.bytes, far: far.isEmpty ? nil : far, farKey: far.isEmpty ? nil : Travel.farKey(fileKey).bytes)
                // The backup's copies are the same size under any key, so the next backup is told to look at them.
                x.rekeyed = (x.rekeyed ?? []) + moving
            }
        } catch { files.remove(packID); throw error }
        // Saved once more, so the spare copy of the index no longer lists them either.
        try update { _ in }
        // A PIN album's files stay under that album's key, which leaves with the album, so they aren't moved again below.
        for a in albums { closeAlbum(a) }; thumbnails.removeAllObjects()
        return await sealLeft()
    }
    /// The files whose key changes when these leave or come back. Those in a PIN album keep that album's key, and originals in the
    /// backup folder are seen to on their own.
    private static func changing(_ items: [VaultItem]) -> [UUID] { items.filter { $0.sealed == nil }.flatMap { [$0.blobID, $0.thumbID, $0.motion?.id].compactMap { $0 } } }

    /// Finishes sealing what was left behind, if that was interrupted. True once nothing is waiting.
    @discardableResult func finishLeaving() async -> Bool {
        guard index.travel?.pending != nil else { return true }
        guard rekeyingNow == 0, !isClosing else { return false }
        startRekeying(); defer { endRekeying() }
        return await sealLeft()
    }
    private func sealLeft() async -> Bool {
        guard let t = index.travel, let k = t.pending else { return true }
        let files = files, key = SymmetricKey(data: k)
        guard (try? await MediaTools.work({ try Travel.move(t.files, in: files, from: [nil], to: key) })) != nil else { return false }
        // Forgotten in both copies of the index. From here only the recovery key has it.
        return (try? update { $0.travel?.pending = nil }) != nil && (try? update { _ in }) != nil
    }
    /// Whether anything left behind can still be read here: an earlier version could be stopped half way and not know.
    func leftOpen() async -> Bool {
        guard let t = index.travel, t.pending == nil else { return false }
        let files = files
        return await MediaTools.work { t.files.contains { (try? files.ownReader($0, at: files.url($0))) != nil } }
    }

    /// Puts everything back. Files already back under the vault's key, after an interruption, are left as they are.
    func bringBack(_ r: RecoveryKey) async throws {
        guard let t = index.travel else { return }
        guard rekeyingNow == 0 else { throw VaultError.stillMoving }
        let box: Data; do { box = try Data(contentsOf: files.url(t.pack)) } catch { throw VaultError.damaged }
        let pack: TravelPack
        do { pack = try Travel.open(box, r) } catch {
            // This vault's newest key, but these were sealed for the one before it.
            if (try? Travel.key(r).publicKey.rawRepresentation) == index.travelKey { throw Failure.Problem("These were left behind with an earlier recovery key. Type that one to bring them back.") }
            throw error
        }
        let fileKey = SymmetricKey(data: pack.fileKey), farKey = Travel.farKey(fileKey), files = files
        startRekeying(); defer { endRekeying() }
        // Every file is back before the pack, which holds their only key, is let go.
        let whole = try await MediaTools.work { () throws -> [UUID: Int] in
            try Travel.move(t.files, in: files, from: [fileKey, farKey], to: nil)
            // After a restore the full-size originals are here too, and take the place of their smaller copies.
            return Dictionary(pack.items.compactMap { i in
                guard i.sealed == nil, let o = i.originalBlobID, let r = try? files.ownReader(o, at: files.url(o)), (try? r.digest()) == i.digest else { return nil }
                return (o, r.length)
            }, uniquingKeysWith: { a, _ in a })
        }
        let moved = Self.changing(pack.items), far = Set(t.far ?? []); var small: [UUID] = []
        try update { x in
            x.rekeyed = (x.rekeyed ?? []) + moved
            let items = Set(x.items.map(\.id)), albums = Set(x.albums.map(\.id)), recs = Set(x.records.map(\.id))
            x.items += pack.items.filter { !items.contains($0.id) }; x.albums += pack.albums.filter { !albums.contains($0.id) }; x.records += pack.records.filter { !recs.contains($0.id) }
            if x.webAlbum == nil { x.webAlbum = pack.webAlbum }
            if let order = pack.albumOrder { let at = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a }); x.albums = x.albums.enumerated().sorted { (at[$0.element.id] ?? order.count + $0.offset, $0.offset) < (at[$1.element.id] ?? order.count + $1.offset, $1.offset) }.map(\.element) }
            // The folder's originals may be under the key they were given, so it stays on record until a backup has put them back.
            for i in x.items.indices {
                guard let o = x.items[i].originalBlobID, x.items[i].sealed == nil else { continue }
                if let n = whole[o] { small.append(x.items[i].blobID); x.items[i].blobID = o; x.items[i].originalBlobID = nil; x.items[i].originalKey = nil; x.items[i].byteCount = n; x.rekeyed?.append(o) }
                else if far.contains(o), x.items[i].originalKey == nil { x.items[i].originalKey = farKey.bytes }
            }
            x.travel = nil
        }
        small.forEach(files.remove)
        // Saved once more, so the spare copy of the index doesn't need the pack either.
        if (try? update { _ in }) != nil { files.remove(t.pack) }
        thumbnails.removeAllObjects()
    }
}

extension VaultStore {
    /// Logins on the breached list that still apply: a password changed since then clears it.
    var breachedNow: Set<UUID> {
        guard index.breachWatch == true, let b = index.breached, let when = index.breachChecked else { return [] }
        return Set(b.keys.filter { id in index.records.contains { $0.id == id && $0.isActive && BreachWatch.changed($0) <= when } })
    }
    /// Looks at most once a day, unless asked to now. Only the main vault looks, so the decoy never reaches out.
    func watchBreaches(force: Bool = false, fetch: @escaping LeakCheck.Fetch = LeakCheck.fetch) async throws {
        guard session.isPrimary, index.breachWatch == true else { return }
        if !force, let d = index.breachChecked, d > .now.addingTimeInterval(-86_400) { return }
        #if DEBUG
        let fetch = TestSupport.breachList ?? fetch
        #endif
        let list = try await BreachWatch.list(fetch: fetch), found = BreachWatch.match(index.records, list)
        try update { $0.breached = found.isEmpty ? nil : found; $0.breachChecked = .now }
    }
}
