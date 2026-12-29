import CryptoKit
import Foundation

/// An album with a PIN has a key of its own. Its files are sealed under that key, which only the PIN or the recovery key opens,
/// so an open vault alone can't read them. Names, dates and notes stay in the vault's index.
enum AlbumSeal {
    struct Keys: Codable, Sendable {
        let key: Data, seed: Data
        var files: SymmetricKey { KeyDerivation.hkdf(SymmetricKey(data: key), info: "foldlatch/1/album-files") }
    }
    /// One file to move under another key. `nil` stands for the vault's own.
    struct Shift: Sendable { let file: UUID, from: [SymmetricKey?], to: SymmetricKey? }

    static func info(_ album: UUID) -> String { "foldlatch/1/album-item/" + album.uuidString }
    static func rescueInfo(_ album: UUID) -> String { "foldlatch/1/album-rescue/" + album.uuidString }
    static func mark(_ publicKey: Data) -> Data { Data(SHA256.hash(data: publicKey).prefix(8)) }
    private static func pinKey(_ pin: String, _ salt: Data, _ n: Int) throws -> SymmetricKey {
        KeyDerivation.hkdf(try KeyDerivation.pbkdf2(pin, salt: salt, iterations: n), salt: salt, info: "foldlatch/1/album-pin")
    }

    /// A new key for the album, sealed under the PIN and, separately, to the recovery key's public half.
    static func make(pin: String, album: UUID, recovery: Data) throws -> (AlbumLock, Keys) {
        let own = try XWingMLKEM768X25519.PrivateKey(), keys = Keys(key: .random(32), seed: own.seedRepresentation), raw = try JSONEncoder().encode(keys)
        let salt = Data.random(16), n = KeyDerivation.iterations
        var lock = AlbumLock(salt: salt, check: Data(), iterations: n)
        lock.keys = try Seal.seal(raw, pinKey(pin, salt, n), aad: album.data); lock.publicKey = own.publicKey.rawRepresentation
        lock.rescue = try PQBox.seal(raw, to: recovery, info: rescueInfo(album)); lock.rescueMark = mark(recovery)
        return (lock, keys)
    }
    /// Nil for a wrong PIN.
    static func open(_ lock: AlbumLock, pin: String, album: UUID) throws -> Keys? {
        guard let sealed = lock.keys, let raw = try? Seal.open(sealed, pinKey(pin, lock.salt, lock.iterations), aad: album.data) else { return nil }
        return try? JSONDecoder().decode(Keys.self, from: raw)
    }
    static func rescue(_ lock: AlbumLock, _ r: RecoveryKey, album: UUID) throws -> Keys {
        guard let box = lock.rescue, let raw = try? PQBox.open(box, with: Travel.key(r), info: rescueInfo(album)), let k = try? JSONDecoder().decode(Keys.self, from: raw), k.key.count == 32 else { throw VaultError.wrongRecoveryKey }
        return k
    }
    /// The one-off key of something put in while the album was shut.
    static func unbox(_ box: Data, _ keys: Keys, album: UUID) -> SymmetricKey? {
        guard let own = try? XWingMLKEM768X25519.PrivateKey(seedRepresentation: keys.seed, publicKey: nil), let one = try? PQBox.open(box, with: own, info: info(album)), one.count == 32 else { return nil }
        return SymmetricKey(data: one)
    }
    /// With the recovery key, every PIN album's key can be worked out. Used while a backup is checked or restored.
    /// That includes the one-off key of anything put into an album while it was shut.
    static func rescueKeys(_ index: VaultIndex, _ r: RecoveryKey, retired: SymmetricKey) -> [SymmetricKey] {
        var found: [(UUID, Keys)] = index.albums.compactMap { a in a.lock.flatMap { try? rescue($0, r, album: a.id) }.map { (a.id, $0) } }
        found += (index.retired ?? []).compactMap { x in (try? Seal.open(x.sealed, retired, aad: x.album.data)).flatMap { try? JSONDecoder().decode(Keys.self, from: $0) }.map { (x.album, $0) } }
        return found.flatMap { id, k in [k.files] + index.items.compactMap { i in i.sealed == id ? i.box.flatMap { unbox($0, k, album: id) } : nil } }
    }
    /// The PIN albums this recovery key can't open, because their PIN hasn't been entered since a newer key was made. Their PIN still opens them.
    static func beyond(_ index: VaultIndex, _ r: RecoveryKey) -> Set<UUID> {
        Set(index.albums.filter { a in a.lock?.keys != nil && (try? rescue(a.lock!, r, album: a.id)) == nil }.map(\.id))
    }
}

extension VaultStore {
    /// A PIN set before albums had keys of their own. It becomes a real lock the next time the PIN is entered.
    func albumNeedsUpgrade(_ a: Album) -> Bool { a.lock != nil && a.lock?.keys == nil }
    private var retiredKey: SymmetricKey { session.key("album-retired") }

    /// Works out which files must change key for the index about to be saved, and marks the items.
    /// Files leaving an album's key are moved here, before the save, while that key is still on record. Files going under one are
    /// returned and moved after the save, once the key that will hold them is on record. Either way an interruption loses nothing.
    func settle(_ x: inout VaultIndex) -> [AlbumSeal.Shift] {
        var locks: [UUID: AlbumLock] = [:]
        for a in x.albums { if let l = a.lock, l.keys != nil { locks[a.id] = l } }
        guard !locks.isEmpty || x.items.contains(where: { $0.sealed != nil }) else { return [] }
        let before = Dictionary(index.items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var late: [AlbumSeal.Shift] = [], touched: [UUID] = []
        for i in x.items.indices {
            let want = x.items[i].albumID.flatMap { locks[$0] == nil ? nil : $0 }, owned = x.items[i].files
            if want == x.items[i].sealed {
                // A new file given to an item already in an open album, such as a fresh thumbnail, joins the others.
                if let a = want, x.items[i].box == nil, let k = files.ring[a], let old = before[x.items[i].id], old.sealed == a {
                    let new = owned.filter { !old.files.contains($0) }
                    late += new.map { AlbumSeal.Shift(file: $0, from: [nil], to: k) }; touched += new
                }
                continue
            }
            if let old = x.items[i].sealed {
                // Without that album's key nothing can be moved, so the item stays as it is until the album is next open.
                // If the album has lost its PIN or is gone, its key was kept on the ring under another name, so every key there is tried.
                guard x.items[i].box == nil else { continue }
                let from: [SymmetricKey?] = files.ring[old].map { [$0] } ?? (locks[old] == nil ? files.ring.all : [])
                guard owned.allSatisfy({ files.shift($0, from: from, to: nil) }) else { continue }
                x.items[i].sealed = nil; touched += owned
            }
            guard let want, let lock = locks[want] else { continue }
            if let k = files.ring[want] { late += owned.map { AlbumSeal.Shift(file: $0, from: [nil], to: k) } }
            else {
                let one = SymmetricKey(size: .bits256)
                guard let pub = lock.publicKey, let box = try? PQBox.seal(one.bytes, to: pub, info: AlbumSeal.info(want)) else { continue }
                x.items[i].box = box; late += owned.map { AlbumSeal.Shift(file: $0, from: [nil], to: one) }
            }
            x.items[i].sealed = want; touched += owned
        }
        if !touched.isEmpty { x.rekeyed = (x.rekeyed ?? []) + touched }
        return late
    }

    /// Runs a change whose file work may be long, and does that work off the main thread.
    private func rekeying(_ change: () throws -> Void) async throws {
        rekeyingNow += 1; defer { rekeyingNow -= 1 }
        held = []; do { try change() } catch { held = nil; throw error }
        let jobs = held ?? [], files = files; held = nil
        await Task.detached { for s in jobs { _ = files.shift(s.file, from: s.from, to: s.to) } }.value
        for s in jobs { if let k = s.to { strays([s.file], k) } }
    }
    /// A file that was on its way under an album's key when its item left the album is put back under the vault's key.
    private func strays(_ moved: [UUID], _ k: SymmetricKey) {
        guard !moved.isEmpty else { return }
        let plain = Set(index.items.filter { $0.sealed == nil }.flatMap(\.files))
        for f in moved where plain.contains(f) { _ = files.shift(f, from: [k], to: nil) }
    }
    /// PIN albums that are shut. Their way back in can't be moved to a new recovery key until their PIN is entered.
    var shutPINAlbums: [Album] { index.albums.filter { $0.lock?.keys != nil && albumSecrets[$0.id] == nil } }

    func lockAlbum(_ id: UUID, pin: String) async throws {
        guard let a = album(id) else { throw VaultError.notFound }
        guard a.lock == nil || openedAlbums.contains(id), a.lock?.keys == nil else { throw VaultError.wrongPIN }
        try await seal(id, pin: pin); closeAlbum(id)
    }
    /// Gives the album a key, records it, then moves the album's files under it. The album is left open.
    private func seal(_ id: UUID, pin: String) async throws {
        guard let pub = index.travelKey else { throw VaultError.needsRecoveryKey }
        let (lock, keys) = try await Task.detached { try AlbumSeal.make(pin: pin, album: id, recovery: pub) }.value
        guard !isClosing else { throw VaultError.closed }
        // Checked again after the wait, so two taps can't give one album two keys.
        guard let now = album(id), now.lock?.keys == nil, files.ring[id] == nil else { throw VaultError.busy }
        files.ring[id] = keys.files; albumSecrets[id] = keys
        do { try await rekeying { try editAlbum(id) { $0.lock = lock } } } catch { files.ring[id] = nil; albumSecrets[id] = nil; throw error }
        openedAlbums.insert(id)
    }

    func openAlbum(_ id: UUID, pin: String) async throws {
        guard let lock = album(id)?.lock else { return }
        // The try is saved before the PIN is checked, so quitting the app can't make it free.
        guard var l = Lockout.load(Lockout.albums), l.remaining() <= 0 else { throw VaultError.lockedOut }
        l.fail(); try l.save(Lockout.albums)
        if lock.keys != nil {
            guard let keys = try await Task.detached(operation: { try AlbumSeal.open(lock, pin: pin, album: id) }).value else { throw VaultError.wrongPIN }
            guard !isClosing else { throw VaultError.closed }
            try? Lockout().save(Lockout.albums); try await admit(id, keys)
        } else {
            let ok = try await Task.detached { try KeyDerivation.pbkdf2(pin, salt: lock.salt, iterations: lock.iterations).sameBytes(as: lock.check) }.value
            guard ok else { throw VaultError.wrongPIN }
            guard !isClosing else { throw VaultError.closed }
            try? Lockout().save(Lockout.albums); openedAlbums.insert(id)
            // An older PIN becomes a real lock now that it has been typed, if the recovery key's public half is known.
            if index.travelKey != nil { try? await seal(id, pin: pin) }
        }
    }

    /// Puts the album's key on the ring, finishes anything that was locked in while it was shut, and repairs an interrupted move.
    /// The album counts as open only once that is done.
    private func admit(_ id: UUID, _ keys: AlbumSeal.Keys, open: Bool = true) async throws {
        let k = keys.files, files = files
        files.ring[id] = k; albumSecrets[id] = keys
        rekeyingNow += 1; defer { rekeyingNow -= 1 }
        do { try await mend(id, keys) } catch { if !openedAlbums.contains(id) { files.ring[id] = nil; albumSecrets[id] = nil }; throw error }
        if open { openedAlbums.insert(id) }
    }
    private func mend(_ id: UUID, _ keys: AlbumSeal.Keys) async throws {
        let k = keys.files, files = files
        let boxed = index.items.filter { $0.sealed == id && $0.box != nil }
        if !boxed.isEmpty {
            let done = await Task.detached { () -> Set<UUID> in
                Set(boxed.filter { i in
                    guard let one = AlbumSeal.unbox(i.box ?? Data(), keys, album: id) else { return false }
                    return i.files.allSatisfy { files.shift($0, from: [one, nil], to: k) }
                }.map(\.id))
            }.value
            if !done.isEmpty {
                try update { x in
                    for i in x.items.indices where done.contains(x.items[i].id) && x.items[i].sealed == id { x.items[i].box = nil; x.rekeyed = (x.rekeyed ?? []) + x.items[i].files }
                }
            }
        }
        // After a new recovery key, the copy kept for a forgotten PIN is made again for that key.
        if let pub = index.travelKey, let lock = album(id)?.lock, lock.rescueMark != AlbumSeal.mark(pub), let raw = try? JSONEncoder().encode(keys), let box = try? PQBox.seal(raw, to: pub, info: AlbumSeal.rescueInfo(id)) {
            try? editAlbum(id) { $0.lock?.rescue = box; $0.lock?.rescueMark = AlbumSeal.mark(pub) }
        }
        let mine = index.items.filter { $0.sealed == id && $0.box == nil }.flatMap(\.files)
        // Nothing in it is left under the vault's key by an interrupted move. What had to be moved is noted for the next backup.
        let moved = await Task.detached { mine.filter { !files.under($0, k) && files.shift($0, from: [nil], to: k) } }.value
        guard !moved.isEmpty, !isClosing else { return }
        try update { $0.rekeyed = ($0.rekeyed ?? []) + moved }; strays(moved, k)
    }

    func closeAlbum(_ id: UUID) {
        openedAlbums.remove(id)
        files.ring[id] = nil; albumSecrets[id] = nil
        thumbnails.removeAllObjects()
    }
    func closeAllAlbums() { for id in openedAlbums.union(albumSecrets.keys) { closeAlbum(id) } }

    /// Removes the PIN. The album must be open.
    func unlockAlbum(_ id: UUID) async throws {
        guard openedAlbums.contains(id), let lock = album(id)?.lock else { throw VaultError.wrongPIN }
        guard lock.keys != nil else { try editAlbum(id) { $0.lock = nil }; return }
        guard let k = files.ring[id] else { throw VaultError.wrongPIN }
        try await release(id, k)
    }
    /// Moves the album's files back under the vault's key, and only then lets go of the album's key.
    private func release(_ id: UUID, _ k: SymmetricKey) async throws {
        let files = files, owned = index.items.filter { $0.sealed == id && $0.box == nil }
        let ok = await Task.detached { Set(owned.filter { i in i.files.allSatisfy { files.shift($0, from: [k], to: nil) } }.map(\.id)) }.value
        guard !isClosing else { throw VaultError.closed }
        let old = try retire(id)
        try update { x in
            for i in x.items.indices where x.items[i].sealed == id && ok.contains(x.items[i].id) { x.items[i].sealed = nil; x.rekeyed = (x.rekeyed ?? []) + x.items[i].files }
            if let i = x.albums.firstIndex(where: { $0.id == id }) { x.albums[i].lock = nil }
            if let old { x.retired = (x.retired ?? []) + [old] }
        }
        keepRetired(id)
    }
    /// The album's key, sealed under the vault's, for the index to keep until a backup has caught up.
    func retire(_ id: UUID) throws -> RetiredKey? {
        guard let keys = albumSecrets[id] else { return nil }
        return RetiredKey(album: id, sealed: try Seal.seal(JSONEncoder().encode(keys), retiredKey, aad: id.data))
    }
    /// The album is gone or has no PIN now, but its key stays on the ring for anything not yet moved.
    func keepRetired(_ id: UUID) { if let k = files.ring[id] { files.ring[UUID()] = k; files.ring[id] = nil }; albumSecrets[id] = nil; openedAlbums.remove(id); thumbnails.removeAllObjects() }
    /// Puts retired keys on the ring when the vault opens.
    func loadRetired() {
        for r in index.retired ?? [] {
            if let raw = try? Seal.open(r.sealed, retiredKey, aad: r.album.data), let k = try? JSONDecoder().decode(AlbumSeal.Keys.self, from: raw) { files.ring[UUID()] = k.files }
        }
    }

    /// A forgotten PIN: the recovery key opens the album's key, the files go back under the vault's key and the PIN is removed.
    func rescueAlbum(_ id: UUID, with r: RecoveryKey) async throws {
        guard let lock = album(id)?.lock else { return }
        guard lock.keys != nil else {
            // An older PIN only shut the album on screen. The recovery key still has to be this vault's.
            guard let pub = index.travelKey else { throw VaultError.needsRecoveryKey }
            guard (try? Travel.key(r).publicKey.rawRepresentation) == pub else { throw VaultError.wrongRecoveryKey }
            try editAlbum(id) { $0.lock = nil }; return
        }
        let keys = try await Task.detached { try AlbumSeal.rescue(lock, r, album: id) }.value
        guard !isClosing else { throw VaultError.closed }
        try await admit(id, keys, open: false)
        do { try await release(id, keys.files) } catch { if !openedAlbums.contains(id) { files.ring[id] = nil; albumSecrets[id] = nil }; throw error }
    }

    /// After a new recovery key is made. Open albums are pointed at it now; a shut one keeps its old copy, which the old key
    /// still opens, until its PIN is next entered.
    func adoptRecovery(_ r: RecoveryKey) throws {
        let pub = try Travel.key(r).publicKey.rawRepresentation, mark = AlbumSeal.mark(pub), open = albumSecrets
        try update { x in
            x.travelKey = pub
            for i in x.albums.indices {
                let id = x.albums[i].id
                guard x.albums[i].lock?.keys != nil, let keys = open[id] else { continue }
                let box = try PQBox.seal(JSONEncoder().encode(keys), to: pub, info: AlbumSeal.rescueInfo(id))
                x.albums[i].lock?.rescue = box; x.albums[i].lock?.rescueMark = mark
            }
        }
    }
}
