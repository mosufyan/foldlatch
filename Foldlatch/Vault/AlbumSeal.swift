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
    /// What was done off the main thread before a big change is saved, so that saving it has no file left to touch.
    struct Ready: Sendable {
        struct Box: Sendable { let key: SymmetricKey, box: Data, publicKey: Data }
        /// What was being moved when this was made. If anything else has moved since, every file is looked at again.
        var stamp = -1
        /// The keys of the albums being left, in case one is closed meanwhile.
        var keys: [UUID: Keys] = [:]
        /// Files already back under the vault's key.
        var plain: Set<UUID> = []
        /// One-off keys, by the box they came out of.
        var opened: [Data: SymmetricKey] = [:]
        /// New one-off keys, by item, for a shut album.
        var boxes: [UUID: Box] = [:]
    }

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
        var found = albumKeys(index, r)
        found += (index.retired ?? []).compactMap { x in (try? Seal.open(x.sealed, retired, aad: x.album.data)).flatMap { try? JSONDecoder().decode(Keys.self, from: $0) }.map { (x.album, $0) } }
        return found.flatMap { id, k in
            let boxes = index.items.filter { $0.sealed == id }.flatMap { [$0.box, $0.originalBox] } + (index.spent ?? []).filter { $0.album == id }.map(\.box)
            return [k.files] + boxes.compactMap { $0.flatMap { unbox($0, k, album: id) } }
        } + index.items.compactMap { $0.originalKey.map { SymmetricKey(data: $0) } }
    }
    /// The keys of the albums that have a PIN now and that this recovery key opens.
    static func albumKeys(_ index: VaultIndex, _ r: RecoveryKey) -> [(UUID, Keys)] { index.albums.compactMap { a in a.lock.flatMap { try? rescue($0, r, album: a.id) }.map { (a.id, $0) } } }
    /// `keys` are the album's, if it is open.
    static func originalKeys(_ i: VaultItem, _ keys: Keys?) -> [SymmetricKey] {
        [i.originalKey.map { SymmetricKey(data: $0) }, i.sealed.flatMap { a in i.originalBox.flatMap { b in keys.flatMap { unbox(b, $0, album: a) } } }].compactMap { $0 }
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
    private func open(_ r: RetiredKey) -> AlbumSeal.Keys? { (try? Seal.open(r.sealed, retiredKey, aad: r.album.data)).flatMap { try? JSONDecoder().decode(AlbumSeal.Keys.self, from: $0) } }
    /// Every set of keys on hand for an album: open now, being left, or kept after its PIN was removed.
    private func secrets(_ id: UUID, _ x: VaultIndex) -> [AlbumSeal.Keys] {
        [albumSecrets[id], ready?.keys[id]].compactMap { $0 } + (x.retired ?? []).filter { $0.album == id }.compactMap(open)
    }
    /// The original in the backup folder goes on being readable once its item has left the album: its one-off key moves to the index itself.
    /// False, changing nothing, if that key can't be had.
    private func freeOriginal(_ i: inout VaultItem, _ keys: [AlbumSeal.Keys], _ opened: [Data: SymmetricKey]) -> Bool {
        guard let box = i.originalBox else { return true }
        guard let album = i.sealed, let one = opened[box] ?? keys.lazy.compactMap({ AlbumSeal.unbox(box, $0, album: album) }).first else { return false }
        i.originalKey = one.bytes; i.originalBox = nil; return true
    }
    /// Keys the original in the backup folder may be under, beside the vault's own.
    func originalKeys(_ i: VaultItem) -> [SymmetricKey] { AlbumSeal.originalKeys(i, i.sealed.flatMap { albumSecrets[$0] }) }

    /// Works out which files must change key for the index about to be saved, and marks the items.
    /// Files leaving an album's key are moved here, before the save, while that key is still on record. Files going under one are
    /// returned and moved after the save, once the key that will hold them is on record. Either way an interruption loses nothing.
    func settle(_ x: inout VaultIndex) -> [AlbumSeal.Shift] {
        var locks: [UUID: AlbumLock] = [:]
        for a in x.albums { if let l = a.lock, l.keys != nil { locks[a.id] = l } }
        guard !locks.isEmpty || x.items.contains(where: { $0.sealed != nil }) else { return [] }
        let before = Dictionary(index.items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var late: [AlbumSeal.Shift] = [], touched: [UUID] = [], known: [UUID: [AlbumSeal.Keys]] = [:]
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
                let keys = known[old] ?? secrets(old, x); known[old] = keys; var item = x.items[i], from: [SymmetricKey?] = keys.map(\.files) + (files.ring[old].map { [$0] } ?? (locks[old] == nil ? files.ring.all : []))
                if let box = item.box {
                    guard let one = keys.lazy.compactMap({ AlbumSeal.unbox(box, $0, album: old) }).first else { continue }
                    from.append(one); item.box = nil
                }
                let done = ready.flatMap { $0.stamp == rekeyStamp ? $0.plain : nil } ?? []
                guard freeOriginal(&item, keys, ready?.opened ?? [:]), owned.allSatisfy({ done.contains($0) || files.shift($0, from: from, to: nil) }) else { continue }
                item.sealed = nil; x.items[i] = item; touched += owned
            }
            guard let want, let lock = locks[want] else { continue }
            // Its original in the backup folder keeps the one-off key it has, which now goes to this album.
            var kept: Data?
            if let one = x.items[i].originalKey { guard let pub = lock.publicKey, let b = try? PQBox.seal(one, to: pub, info: AlbumSeal.info(want)) else { continue }; kept = b }
            if let k = files.ring[want] { late += owned.map { AlbumSeal.Shift(file: $0, from: [nil], to: k) } }
            else {
                guard let pub = lock.publicKey else { continue }
                let made = ready?.boxes[x.items[i].id].flatMap { $0.publicKey == pub ? $0 : nil }, one = made?.key ?? SymmetricKey(size: .bits256)
                guard let box = try? made?.box ?? PQBox.seal(one.bytes, to: pub, info: AlbumSeal.info(want)) else { continue }
                x.items[i].box = box; late += owned.map { AlbumSeal.Shift(file: $0, from: [nil], to: one) }
            }
            if let kept { x.items[i].originalBox = kept; x.items[i].originalKey = nil }
            x.items[i].sealed = want; touched += owned
        }
        if !touched.isEmpty { x.rekeyed = (x.rekeyed ?? []) + touched; rekeyStamp += 1 }
        return late
    }

    /// Runs a change whose file work may be long, and does that work off the main thread.
    /// The vault isn't closed under it: what the saved index says is under an album's key really is before the vault lets go.
    private func rekeying(_ done: AlbumSeal.Ready? = nil, step: @escaping @Sendable (Int) -> Void = { _ in }, _ change: () throws -> Void) async throws {
        startRekeying(); defer { endRekeying() }
        held = []; ready = done
        do { try change() } catch { held = nil; ready = nil; throw error }
        let jobs = held ?? [], files = files; held = nil; ready = nil
        #if DEBUG
        midway?(.saved)
        #endif
        await Task.detached { for (n, s) in jobs.enumerated() { _ = files.shift(s.file, from: s.from, to: s.to); step(n + 1) } }.value
        // Anything taken out again meanwhile goes back under the vault's key.
        let plain = Set(index.items.filter { $0.sealed == nil }.flatMap(\.files))
        for s in jobs where s.to != nil && plain.contains(s.file) { _ = files.shift(s.file, from: [s.to], to: nil) }
    }
    func startRekeying() { rekeyingNow += 1; rekeyStamp += 1; beginWork() }
    func endRekeying() { rekeyingNow -= 1; endWork() }

    /// Whether moving these changes the key of any file, and so may take a while.
    func changesKeys(_ ids: Set<UUID>, to album: UUID?) -> Bool {
        let want = album.flatMap { self.album($0)?.lock?.keys == nil ? nil : $0 }
        return index.items.contains { ids.contains($0.id) && $0.sealed != want }
    }
    /// The same as `move`, for any number of items: the files are moved between keys off the main thread.
    func relocate(_ ids: Set<UUID>, to album: UUID?) async throws {
        try await carry(ids, to: album) { x in
            guard album == nil || x.albums.contains(where: { $0.id == album }) else { throw VaultError.notFound }
            for i in x.items.indices where ids.contains(x.items[i].id) { x.items[i].albumID = album }
        }
    }
    /// The same as `deleteAlbum`, for an album of any size.
    func removeAlbum(_ id: UUID) async throws {
        guard let lock = album(id)?.lock, lock.keys != nil else { try deleteAlbum(id); return }
        // Sealed before the wait, so the key is still put on record if the album is closed meanwhile.
        guard files.ring[id] != nil, let old = try retire(id) else { throw VaultError.albumShut }
        try await carry(Set(index.items.filter { $0.albumID == id || $0.sealed == id }.map(\.id)), to: nil) { x in
            guard x.albums.first(where: { $0.id == id })?.lock?.publicKey == lock.publicKey else { throw VaultError.stillMoving }
            Self.trashAlbum(id, retiring: old, in: &x)
        }
        keepRetired(id)
    }
    /// Files leaving an album go back under the vault's key first, off the main thread, while the saved index still has the album's key.
    /// Then the change is saved, and only then do files go under another album's key, also off the main thread.
    /// Whatever changed during the wait is seen by `settle`, which works from the index as it is when saving.
    private func carry(_ ids: Set<UUID>, to album: UUID?, _ change: (inout VaultIndex) throws -> Void) async throws {
        guard !isClosing else { throw VaultError.closed }
        guard changesKeys(ids, to: album) else { try update(change); return }
        let alone = rekeyingNow == 0; startRekeying(); defer { endRekeying() }
        var lock: AlbumLock?; if let album, let l = self.album(album)?.lock, l.keys != nil { lock = l }
        let want: UUID? = lock == nil ? nil : album
        let going = index.items.filter { ids.contains($0.id) && $0.sealed != want }, out = going.filter { i in i.box == nil && i.sealed.map { albumSecrets[$0] != nil } ?? false }
        let files = files, boxTo: Data? = want.flatMap { files.ring[$0] == nil ? lock?.publicKey : nil }
        let first = out.reduce(0) { $0 + $1.files.count }, total = first + (want == nil ? 0 : going.reduce(0) { $0 + $1.files.count })
        let mark = UUID(), began = ContinuousClock.now; rekeyMark = mark; defer { if rekeyMark == mark { rekeyMark = nil; rekeyProgress = nil } }
        // Shown only when it takes long enough to wonder about.
        let step: @Sendable (Int) -> Void = { [weak self] n in
            guard n % 25 == 0, ContinuousClock.now - began > .milliseconds(400) else { return }
            Task { @MainActor in if let self, self.rekeyMark == mark, n > self.rekeyProgress?.done ?? 0 { self.rekeyProgress = ImportProgress(done: n, total: total) } }
        }
        var start = AlbumSeal.Ready(); start.stamp = alone ? rekeyStamp : -1
        for i in out { if let a = i.sealed { start.keys[a] = albumSecrets[a] } }
        let made = await Task.detached { [start] in
            var r = start, n = 0
            for i in out {
                guard let a = i.sealed, let k = r.keys[a] else { continue }
                if let b = i.originalBox { guard let one = AlbumSeal.unbox(b, k, album: a) else { continue }; r.opened[b] = one }
                for f in i.files { if files.shift(f, from: [k.files], to: nil) { r.plain.insert(f) }; n += 1; step(n) }
            }
            if let boxTo, let want { for i in going {
                let one = SymmetricKey(size: .bits256)
                if let b = try? PQBox.seal(one.bytes, to: boxTo, info: AlbumSeal.info(want)) { r.boxes[i.id] = .init(key: one, box: b, publicKey: boxTo) }
            } }
            return r
        }.value
        #if DEBUG
        midway?(.left)
        #endif
        // Starting the next part counts as a move too, but it moves nothing before the save.
        var next = made; if next.stamp == rekeyStamp { next.stamp += 1 } else { next.stamp = -1 }
        do { try await rekeying(next, step: { step(first + $0) }) { try update(change) } } catch { await putBack(out, made); throw error }
    }
    /// The change wasn't saved, so its files go back under the album's key: nothing in a PIN album may be left readable without the PIN.
    /// Only what the index on disk still has in that album is moved.
    private func putBack(_ out: [VaultItem], _ r: AlbumSeal.Ready) async {
        let files = files, here = Dictionary(index.items.map { ($0.id, $0.sealed) }, uniquingKeysWith: { a, _ in a }), locks = Dictionary(index.albums.map { ($0.id, $0.lock?.publicKey) }, uniquingKeysWith: { a, _ in a })
        let moved = await Task.detached { () -> [(UUID, SymmetricKey)] in
            guard let saved = try? files.load()?.0 else { return [] }
            let there = Dictionary(saved.items.map { ($0.id, $0.sealed) }, uniquingKeysWith: { a, _ in a }), known = Dictionary(saved.albums.map { ($0.id, $0.lock?.publicKey) }, uniquingKeysWith: { a, _ in a })
            var moved: [(UUID, SymmetricKey)] = []
            for i in out {
                guard let a = i.sealed, let k = r.keys[a], here[i.id] == a, there[i.id] == a, let pub = known[a] ?? nil, locks[a] == pub else { continue }
                for f in i.files where r.plain.contains(f) && files.shift(f, from: [nil], to: k.files) { moved.append((f, k.files)) }
            }
            return moved
        }.value
        for (f, k) in moved { strays([f], k) }
    }

    /// Deletes a shut album and everything in it without opening it, for when its PIN and the recovery key are both lost.
    /// Nothing goes to the trash, because nobody could open it there.
    func destroyAlbum(_ id: UUID) async throws {
        guard let a = album(id), a.lock != nil else { throw VaultError.notFound }
        guard !openedAlbums.contains(id), albumSecrets[id] == nil, rekeyingNow == 0 else { throw VaultError.stillMoving }
        beginWork(); defer { endWork() }
        // Something that was moved out but is still under this album's key is lost with it.
        let stuck = Set(index.items.filter { i in i.sealed == id && i.albumID != id && (i.originalBox != nil || !i.files.allSatisfy { files.under($0, nil) }) }.map(\.id))
        let gone = index.items.filter { $0.albumID == id || stuck.contains($0.id) }, ids = Set(gone.map(\.id)), files = files
        // The list is saved without them first. If this stops here, the files left over are swept away the next time the vault opens.
        try update { x in
            Self.unfollow(id, in: &x); x.items.removeAll { ids.contains($0.id) }; x.albums.removeAll { $0.id == id }
            if x.webAlbum == id { x.webAlbum = nil }; x.covers?[Self.coverKey(a)] = nil; x.spent?.removeAll { $0.album == id }
            x.activity = VaultEvent.adding(.deleted, "Locked album “\(a.name)” and everything in it", to: x.activity ?? [])
        }
        thumbnails.removeAllObjects()
        await Task.detached { for i in gone { i.files.forEach(files.remove) } }.value
        // Saved once more, so the spare copy of the index forgets them too.
        try? update { _ in }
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
        // Not if the vault was locked meanwhile, which put the key away.
        if files.ring[id] != nil { openedAlbums.insert(id) }
    }

    func openAlbum(_ id: UUID, pin: String) async throws {
        guard let lock = album(id)?.lock else { return }
        // The try is saved before the PIN is checked, so quitting the app can't make it free.
        try Lockout.tryAlbum(id)
        if lock.keys != nil {
            guard let keys = try await Task.detached(operation: { try AlbumSeal.open(lock, pin: pin, album: id) }).value else { throw VaultError.wrongPIN }
            guard !isClosing else { throw VaultError.closed }
            Lockout.clearAlbum(id); try await admit(id, keys)
        } else {
            let ok = try await Task.detached { try KeyDerivation.pbkdf2(pin, salt: lock.salt, iterations: lock.iterations).sameBytes(as: lock.check) }.value
            guard ok else { throw VaultError.wrongPIN }
            guard !isClosing else { throw VaultError.closed }
            Lockout.clearAlbum(id); openedAlbums.insert(id)
            // An older PIN becomes a real lock now that it has been typed, if the recovery key's public half is known.
            if index.travelKey != nil { try? await seal(id, pin: pin) }
        }
    }

    /// Puts the album's key on the ring, finishes anything that was locked in while it was shut, and repairs an interrupted move.
    /// The album counts as open only once that is done.
    private func admit(_ id: UUID, _ keys: AlbumSeal.Keys, open: Bool = true) async throws {
        guard album(id) != nil else { throw VaultError.notFound }
        files.ring[id] = keys.files; albumSecrets[id] = keys
        startRekeying(); defer { endRekeying() }
        do { try await mend(id, keys) } catch { if !openedAlbums.contains(id) { files.ring[id] = nil; albumSecrets[id] = nil }; throw error }
        // The vault may have been locked and opened again meanwhile. Then the key is gone, and the PIN is asked for again.
        guard files.ring[id] != nil else { throw VaultError.closed }
        if open { openedAlbums.insert(id) }
    }
    private func mend(_ id: UUID, _ keys: AlbumSeal.Keys) async throws {
        let k = keys.files, files = files
        // After a restore the original itself is here, and may still be under its one-off key.
        func boxes(_ i: VaultItem) -> [Data] { [i.box, i.originalBlobID == nil ? i.originalBox : nil].compactMap { $0 } }
        let boxed = index.items.filter { $0.sealed == id && !boxes($0).isEmpty }.map { ($0, boxes($0)) }
        if !boxed.isEmpty {
            let done = await Task.detached { () -> [UUID: [Data]] in
                Dictionary(boxed.filter { i, b in
                    let ones = b.compactMap { AlbumSeal.unbox($0, keys, album: id) }; guard ones.count == b.count else { return false }
                    return i.files.allSatisfy { files.shift($0, from: ones + [nil], to: k) }
                }.map { ($0.id, $1) }, uniquingKeysWith: { a, _ in a })
            }.value
            if !done.isEmpty {
                strays(boxed.flatMap { $0.0.files }, k)
                try update { x in
                    for i in x.items.indices where x.items[i].sealed == id && done[x.items[i].id].map({ $0 == boxes(x.items[i]) }) ?? false {
                        // The backup folder's copy is still under the one-off key, so that stays on record until the next backup.
                        if x.backupBookmark != nil { x.spent = (x.spent ?? []) + boxes(x.items[i]).map { SpentBox(album: id, box: $0) } }
                        x.items[i].box = nil; if x.items[i].originalBlobID == nil { x.items[i].originalBox = nil }
                        x.rekeyed = (x.rekeyed ?? []) + x.items[i].files
                    }
                }
            }
        }
        // After a new recovery key, the copy kept for a forgotten PIN is made again for that key.
        if let pub = index.travelKey, let lock = album(id)?.lock, lock.rescueMark != AlbumSeal.mark(pub), let raw = try? JSONEncoder().encode(keys), let box = try? PQBox.seal(raw, to: pub, info: AlbumSeal.rescueInfo(id)) {
            try? editAlbum(id) { $0.lock?.rescue = box; $0.lock?.rescueMark = AlbumSeal.mark(pub) }
        }
        let mine = index.items.filter { $0.sealed == id && $0.box == nil }.flatMap(\.files)
        // Nothing in it is left under the vault's key by an interrupted move. What had to be moved is noted for the next backup.
        let old = (index.spent ?? []).filter { $0.kept == true }, others = old.map { ($0, secrets($0.album, index)) }
        let (moved, whole) = await Task.detached { () -> ([UUID], Bool) in
            let from: [SymmetricKey?] = [nil] + others.flatMap { s, keys in keys.compactMap { AlbumSeal.unbox(s.box, $0, album: s.album) } }
            let away = mine.filter { !files.under($0, k) }, moved = away.filter { files.shift($0, from: from, to: k) }
            return (moved, moved.count == away.count)
        }.value
        let free = whole && old.contains { $0.album == id }
        guard !moved.isEmpty || free, !isClosing else { return }
        try update { x in
            if !moved.isEmpty { x.rekeyed = (x.rekeyed ?? []) + moved }
            if free, let s = x.spent { x.spent = s.map { var s = $0; if s.album == id { s.kept = nil }; return s } }
        }
        strays(moved, k)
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
        guard let keys = albumSecrets[id] else { throw VaultError.wrongPIN }
        try await release(id, keys)
    }
    /// Moves the album's files back under the vault's key, and only then lets go of the album's key.
    private func release(_ id: UUID, _ keys: AlbumSeal.Keys) async throws {
        startRekeying(); defer { endRekeying() }
        let old = try retire(id, keys), files = files, k = keys.files, owned = index.items.filter { $0.sealed == id && $0.box == nil }
        let (ok, opened) = await Task.detached { () -> (Set<UUID>, [Data: SymmetricKey]) in
            var opened: [Data: SymmetricKey] = [:]; for b in owned.compactMap(\.originalBox) { opened[b] = AlbumSeal.unbox(b, keys, album: id) }
            return (Set(owned.filter { i in i.files.allSatisfy { files.shift($0, from: [k], to: nil) } }.map(\.id)), opened)
        }.value
        guard !isClosing else { throw VaultError.closed }
        try update { x in
            for i in x.items.indices where x.items[i].sealed == id && ok.contains(x.items[i].id) && freeOriginal(&x.items[i], [keys], opened) { x.items[i].sealed = nil; x.rekeyed = (x.rekeyed ?? []) + x.items[i].files }
            if let i = x.albums.firstIndex(where: { $0.id == id }) { x.albums[i].lock = nil }
            x.retired = (x.retired ?? []) + [old]
        }
        keepRetired(id)
    }
    /// The album's key, sealed under the vault's, for the index to keep until a backup has caught up.
    func retire(_ id: UUID) throws -> RetiredKey? {
        try albumSecrets[id].map { try retire(id, $0) }
    }
    private func retire(_ id: UUID, _ keys: AlbumSeal.Keys) throws -> RetiredKey {
        RetiredKey(album: id, sealed: try Seal.seal(JSONEncoder().encode(keys), retiredKey, aad: id.data))
    }
    /// The album is gone or has no PIN now, but its key stays on the ring for anything not yet moved.
    func keepRetired(_ id: UUID) { if let k = files.ring[id] { files.ring[UUID()] = k; files.ring[id] = nil }; albumSecrets[id] = nil; openedAlbums.remove(id); thumbnails.removeAllObjects() }
    /// Puts retired keys on the ring when the vault opens.
    func loadRetired() {
        for r in index.retired ?? [] {
            if let k = open(r) { files.ring[UUID()] = k.files }
        }
    }

    /// A forgotten PIN: the recovery key opens the album's key, the files go back under the vault's key and the PIN is removed.
    func rescueAlbum(_ id: UUID, with r: RecoveryKey) async throws {
        guard let lock = album(id)?.lock else { return }
        guard lock.keys != nil else {
            // An older PIN only shut the album on screen. The recovery key still has to be this vault's.
            guard let pub = index.travelKey else { throw VaultError.needsRecoveryKey }
            guard (try? Travel.key(r).publicKey.rawRepresentation) == pub else { throw VaultError.wrongRecoveryKey }
            try editAlbum(id) { $0.lock = nil }; Lockout.clearAlbum(id); return
        }
        let keys = try await Task.detached { try AlbumSeal.rescue(lock, r, album: id) }.value
        guard !isClosing else { throw VaultError.closed }
        try await admit(id, keys, open: false)
        do { try await release(id, keys) } catch { if !openedAlbums.contains(id) { files.ring[id] = nil; albumSecrets[id] = nil }; throw error }
        Lockout.clearAlbum(id) // the forgotten PIN is gone, and so are the wrong guesses at it
    }

    /// Puts a new recovery key in the old one's place. Not while something is left behind: that is sealed for the old key alone.
    func replaceRecovery(_ r: RecoveryKey, manager: KeyManager) throws {
        guard index.travel == nil else { throw Self.leftBehind }
        try manager.setRecoveryKey(r, for: session); let main = session.isPrimary
        try update { $0.recoveryUnconfirmed = nil; if !main { $0.keyMade = r.digest } }; try adoptRecovery(r)
        dropTrust() // the trusted contact's sealed copy is of the old key, which opens nothing now
    }
    static let leftBehind = Failure.Problem("Something is still left behind in Travel mode, and only your current recovery key brings it back. Bring it back first, then make a new key.")

    /// After a new recovery key is made. Open albums are pointed at it now; a shut one keeps its old copy, which the old key
    /// still opens, until its PIN is next entered.
    func adoptRecovery(_ r: RecoveryKey) throws {
        guard index.travel == nil else { throw Self.leftBehind }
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
