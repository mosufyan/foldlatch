import CryptoKit
import Foundation

/// Copies the already encrypted vault to a folder the user picked, such as one in iCloud Drive.
/// The folder's host sees only ciphertext. Restoring needs the recovery key.
enum BackupService {
    static func folderName(_ id: UUID) -> String { "Foldlatch Backup \(id.uuidString.prefix(8))" }

    /// Moves to a new folder. Originals that space saver left only in the backup are carried over first, and each is checked.
    /// If some can't be found anywhere, throws `originalsMissing`; `givingUp` then keeps the smaller copies as the real ones.
    @MainActor static func choose(_ folder: URL, for store: VaultStore, givingUp: Bool = false) async throws {
        guard !running else { throw VaultError.busy }
        running = true; defer { running = false }
        let index = store.index, slimmed = index.items.filter { $0.originalBlobID != nil }, old = try? resolve(index.backupBookmark), files = store.files, stop = store.stop, open = store.albumSecrets
        let mark = try access(folder) { try folder.bookmarkData() }
        let lost = try await Task.detached { () -> [UUID: Data?] in
            guard !slimmed.isEmpty else { return [:] }
            return try access(old ?? folder) { try access(folder) {
                let name = "\(folderName(index.backupID))/blobs", to = folder.appending(path: name); var lost: [UUID: Data?] = [:]
                try FileManager.default.createDirectory(at: to, withIntermediateDirectories: true)
                for i in slimmed {
                    if stop.isOn { throw VaultError.closed }
                    let id = i.originalBlobID!, copy = to.appending(path: id.uuidString)
                    let keys = AlbumSeal.originalKeys(i, i.sealed.flatMap { open[$0] }), shut = i.sealed.map { open[$0] == nil } ?? false
                    func good(_ u: URL) -> Bool {
                        // In a PIN album that's shut it can't be read to check, so a whole file is taken as it is.
                        guard let r = try? files.reader(id, at: u, also: keys) else { return shut && VaultFiles.intact(id, at: u) }
                        return (try? r.digest()) == i.digest
                    }
                    if good(copy) { continue }
                    if let from = old?.appending(path: "\(name)/\(id.uuidString)"), from.standardizedFileURL != copy.standardizedFileURL, good(from) {
                        try coordinated(copy, write: true) { u in try? FileManager.default.removeItem(at: u); try FileManager.default.copyItem(at: from, to: u) }
                        if good(copy) { continue }
                    }
                    let small: Data?; if shut { small = try? files.reader(i.blobID).digest() } else { small = try files.reader(i.blobID).digest() }
                    lost.updateValue(small, forKey: i.id)
                }
                return lost
            } }
        }.value
        guard lost.isEmpty || givingUp else { throw VaultError.originalsMissing(lost.count) }
        guard lost.values.allSatisfy({ $0 != nil }) else { throw VaultError.albumShut }
        try store.update { x in
            for n in x.items.indices { if let d = lost[x.items[n].id] ?? nil { x.items[n].becomeSmaller(d) } }
            // A folder used before may hold an original that isn't under its album's key yet, so the next backup looks at them all.
            let far = x.items.compactMap(\.originalBlobID); if !far.isEmpty { x.rekeyed = (x.rekeyed ?? []) + far }
            x.backupBookmark = mark; x.lastBackup = nil
        }
    }
    static func resolve(_ bookmark: Data?) throws -> URL {
        var stale = false
        guard let bookmark, let url = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale) else { throw VaultError.backupUnavailable }
        return url
    }
    static func access<T>(_ folder: URL, _ body: () throws -> T) rethrows -> T {
        let ok = folder.startAccessingSecurityScopedResource(); defer { if ok { folder.stopAccessingSecurityScopedResource() } }
        return try body()
    }
    static func coordinated(_ url: URL, write: Bool, _ body: (URL) throws -> Void) throws {
        var outer: NSError?, inner: Error?
        let run: (URL) -> Void = { do { try body($0) } catch { inner = error } }
        let c = NSFileCoordinator()
        if write { c.coordinate(writingItemAt: url, options: .forReplacing, error: &outer, byAccessor: run) } else { c.coordinate(readingItemAt: url, error: &outer, byAccessor: run) }
        if let e = inner ?? outer { throw e }
    }

    /// Reads a small file the way any other app sharing the folder would, so one still in iCloud is fetched first.
    static func read(_ u: URL) throws -> Data { var d = Data(); try coordinated(u, write: false) { d = try Data(contentsOf: $0) }; return d }

    @MainActor private static var running = false

    @MainActor static func run(_ store: VaultStore, envelope: RecoveryEnvelope, step: @escaping @MainActor (Int, Int) -> Void = { _, _ in }) async throws {
        // The decoy backs up like any vault, so it doesn't stand out. Its key was never shown to anyone, so it can't be restored, as its settings page says.
        let envelope = store.session.isPrimary ? envelope : try RecoveryEnvelope(store.session, RecoveryKey())
        guard !running else { throw VaultError.busy }
        // Not counted as unfinished work: locking stops it at the next file, and it can simply be run again.
        running = true; defer { running = false }; let stop = store.stop
        await store.finishLeaving()
        let folder = try resolve(store.index.backupBookmark), files = store.files, away = try await prepareOriginals(store, in: folder)
        let index = store.index, moving = store.rekeyingNow > 0
        let dest = folder.appending(path: folderName(index.backupID)), blobs = dest.appending(path: "blobs")
        // Once, for a vault that may have been in travel mode before its files were noted for the backup.
        let every = index.travelKey != nil && index.aligned != true ? index.items.flatMap(\.files) + index.heldFiles : []
        let (missing, freed, locked, gone, farDone) = try await Task.detached { () -> (Int, Set<UUID>, Set<UUID>, Set<UUID>, Bool) in
            try access(folder) {
                let fm = FileManager.default; var missing = 0
                do { try fm.createDirectory(at: blobs, withIntermediateDirectories: true) } catch { throw VaultError.backupUnavailable }
                let main = Set(index.items.flatMap { [$0.blobID, $0.motion?.id].compactMap { $0 } } + index.heldFiles), all = main.union(index.items.compactMap(\.thumbID))
                // Originals belong only in the backup. A copy found here is left over from an interrupted fetch, so it is used only if whole.
                for i in index.items {
                    guard let id = i.originalBlobID else { continue }
                    if stop.isOn { throw VaultError.closed }
                    let to = blobs.appending(path: id.uuidString)
                    if fm.fileExists(atPath: to.path) { continue }
                    // In a PIN album that's shut it can't be read to check, so a whole file is taken as it is.
                    if (try? files.reader(id).digest()) == i.digest || (i.sealed != nil && VaultFiles.intact(id, at: files.url(id))) { try coordinated(to, write: true) { try fm.copyItem(at: files.url(id), to: $0) } } else { missing += 1 }
                }
                for (n, id) in all.enumerated() {
                    if stop.isOn { throw VaultError.closed }
                    let to = blobs.appending(path: id.uuidString), from = files.url(id)
                    if fm.fileExists(atPath: from.path) {
                        if (try? to.fileSize()) != (try from.fileSize()) { try coordinated(to, write: true) { u in try? fm.removeItem(at: u); try fm.copyItem(at: from, to: u) } }
                    } else if !fm.fileExists(atPath: to.path), main.contains(id) { missing += 1 }
                    if n % 10 == 0 { Task { @MainActor in step(n, all.count) } }
                }
                var portable = index; portable.backupBookmark = nil; portable.autofill = nil; portable.suggest = nil; portable.slow = nil; for i in portable.shared?.indices ?? 0..<0 { portable.shared![i].bookmark = nil }; portable.decoyVaultID = nil; portable.eraseSet = nil; portable.eraseAfter = nil; portable.lastBackup = .now
                // What was left behind opens with the recovery key alone, there as here.
                portable.travel?.pending = nil; portable.travel?.farKey = nil
                let sealed = try files.sealIndex(portable), key = try JSONEncoder().encode(envelope)
                // A file whose key changed is the same size, so its copy is brought in line here. One that left a PIN album is done
                // before the index is written and one that went into an album after, so whatever is in the folder can always be opened
                // by the index beside it, even if this stops halfway.
                // What travel mode left behind goes the same way as into an album, and comes back the same way as out of one.
                // Originals that space saver keeps only here are seen to on their own.
                let originals = Set(index.items.compactMap(\.originalBlobID)), rekeyed = Set((index.rekeyed ?? []) + every).subtracting(originals), shut = Set(index.items.filter { $0.sealed != nil }.flatMap(\.files) + index.heldFiles)
                func align(_ ids: Set<UUID>) throws {
                    for id in ids {
                        if stop.isOn { throw VaultError.closed }
                        let to = blobs.appending(path: id.uuidString), from = files.url(id)
                        guard fm.fileExists(atPath: from.path), fm.fileExists(atPath: to.path) else { continue }
                        try coordinated(to, write: true) { u in do { try BlobCipher.alignPrefix(of: u, to: from) } catch { try? fm.removeItem(at: u); try fm.copyItem(at: from, to: u) } }
                    }
                }
                try align(rekeyed.subtracting(shut))
                // One that can't be reached now is left for the next backup. The index keeps its key until then.
                func shift(_ id: UUID, _ from: SymmetricKey?, _ to: SymmetricKey?) throws -> Bool {
                    if stop.isOn { throw VaultError.closed }
                    let u = blobs.appending(path: id.uuidString); var done = false
                    guard fm.fileExists(atPath: u.path) else { return false }
                    try? coordinated(u, write: true) { done = try files.shift(id, at: $0, from: [from], to: to) }; return done
                }
                var freed = Set<UUID>(), locked = away.already
                for i in index.items { if let o = i.originalBlobID, let one = i.originalKey, try shift(o, SymmetricKey(data: one), nil) { freed.insert(o) } }
                try coordinated(dest.appending(path: "recovery.json"), write: true) { try key.write(to: $0, options: .atomic) }
                try coordinated(dest.appending(path: "index.bin"), write: true) { try sealed.write(to: $0, options: .atomic) }
                try align(rekeyed.intersection(shut))
                // Only now does the index in the folder hold the one-off keys, so only now do originals go under them.
                for (o, one) in away.keys where try shift(o, nil, one) { locked.insert(o) }
                var farDone = false
                if let k = index.travel?.farKey { farDone = true; for o in index.travel?.far ?? [] { if try !shift(o, nil, SymmetricKey(data: k)) { farDone = false } } }
                return (missing, freed, locked, Set(index.heldFiles.filter { !fm.fileExists(atPath: files.url($0).path) }), farDone)
            }
        }.value
        guard missing == 0 else { throw VaultError.incompleteBackup(missing) }
        guard !stop.isOn else { throw VaultError.closed }
        // Only what neither the saved index nor the current one mentions is removed.
        let keep = Set(((index.items + store.index.items).flatMap(\.files) + index.heldFiles + store.index.heldFiles).map(\.uuidString))
        await Task.detached { access(folder) { for name in (try? FileManager.default.contentsOfDirectory(atPath: blobs.path)) ?? [] where UUID(uuidString: name) != nil && !keep.contains(name) { try? FileManager.default.removeItem(at: blobs.appending(path: name)) } } }.value
        // Only what this backup dealt with is forgotten. Anything that changed key while it ran waits for the next one.
        // If files were still changing key while it ran, their copies may be behind, so the whole list waits. A removed album's key is
        // kept for as long as anything is still under it.
        let quiet = !moving && store.rekeyingNow == 0, moved = quiet ? (index.rekeyed?.count ?? 0) : 0, old = Set((index.retired ?? []).map(\.sealed))
        // An original not yet under its album's key waits for the next one too, and so does one that travel mode has taken away and that isn't here.
        let wait = Set(index.items.compactMap { $0.sealed == nil ? nil : $0.originalBlobID }).subtracting(locked).union(gone), spent = quiet ? Set((index.spent ?? []).filter { $0.kept != true }.map(\.box)) : []
        let was = Dictionary(index.items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        try store.update { x in
            x.spent = x.spent.map { $0.filter { $0.kept == true || !spent.contains($0.box) } }.flatMap { $0.isEmpty ? nil : $0 }
            for n in x.items.indices { if let k = x.items[n].originalKey, let o = x.items[n].originalBlobID, freed.contains(o), was[x.items[n].id]?.originalKey == k { x.items[n].originalKey = nil } }
            let used = Set(x.items.compactMap(\.sealed)).union((x.spent ?? []).map(\.album))
            if farDone, x.travel?.pack == index.travel?.pack { x.travel?.farKey = nil }
            if quiet { x.aligned = true }
            x.lastBackup = .now; x.rekeyed = x.rekeyed.map { $0.prefix(moved).filter(wait.contains) + Array($0.dropFirst(moved)) }.flatMap { $0.isEmpty ? nil : $0 }
            x.retired = x.retired.map { $0.filter { !quiet || !old.contains($0.sealed) || used.contains($0.album) } }.flatMap { $0.isEmpty ? nil : $0 }
        }
        // Saved once more, so the spare copy of the index forgets that key too.
        if farDone { try store.update { _ in } }
    }

    /// Finds originals that space saver left in the folder under the vault's key and whose items are now in a PIN album, and gives each a
    /// one-off key sealed to its album. The album needn't be open. That key is on record here, in both copies of the index, before
    /// anything goes under it. `already` lists the ones seen to be under another key than the vault's.
    @MainActor private static func prepareOriginals(_ store: VaultStore, in folder: URL) async throws -> (keys: [UUID: SymmetricKey], already: Set<UUID>) {
        let marked = Set(store.index.rekeyed ?? []), files = store.files, stop = store.stop, blobs = folder.appending(path: "\(folderName(store.index.backupID))/blobs")
        let locks = Dictionary(store.index.albums.compactMap { a in a.lock?.publicKey.map { (a.id, $0) } }, uniquingKeysWith: { a, _ in a })
        let waiting = store.index.items.filter { i in i.sealed != nil && i.originalBlobID.map { i.originalBox == nil || marked.contains($0) } ?? false }
        guard !waiting.isEmpty else { return ([:], []) }
        let (made, already) = try await Task.detached { () -> ([UUID: AlbumSeal.Ready.Box], Set<UUID>) in
            try access(folder) {
                var made: [UUID: AlbumSeal.Ready.Box] = [:], already = Set<UUID>()
                for i in waiting {
                    if stop.isOn { throw VaultError.closed }
                    guard let o = i.originalBlobID, let a = i.sealed, let pub = locks[a] else { continue }
                    let copy = blobs.appending(path: o.uuidString), one = SymmetricKey(size: .bits256)
                    if (try? files.ownReader(o, at: copy)) == nil { if VaultFiles.intact(o, at: copy) { already.insert(o) }; continue }
                    made[i.id] = .init(key: one, box: try PQBox.seal(one.bytes, to: pub, info: AlbumSeal.info(a)), publicKey: pub)
                }
                return (made, already)
            }
        }.value
        guard !made.isEmpty else { return ([:], already) }
        let was = Dictionary(waiting.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }); var keys: [UUID: SymmetricKey] = [:]
        try store.update { x in
            let now = Dictionary(x.albums.map { ($0.id, $0.lock?.publicKey) }, uniquingKeysWith: { a, _ in a })
            for n in x.items.indices {
                let i = x.items[n]
                // Only if nothing about it changed while the folder was being read.
                guard let m = made[i.id], let w = was[i.id], let o = i.originalBlobID, i.sealed == w.sealed, o == w.originalBlobID, i.originalBox == w.originalBox, let a = i.sealed, now[a] == m.publicKey else { continue }
                x.items[n].originalBox = m.box; keys[o] = m.key
                if !marked.contains(o) { x.rekeyed = (x.rekeyed ?? []) + [o] }
            }
        }
        // Saved once more, so the spare copy of the index knows these keys too.
        try store.update { _ in }
        return (keys, already)
    }

    struct Rehearsal: Sendable { var good = 0, repaired = 0, lost = 0, shut = 0 }

    /// Rehearses a restore: opens the backup with the typed recovery key and checks every file. Damaged copies are replaced from this phone.
    @MainActor static func rehearse(_ store: VaultStore, key: RecoveryKey) async throws -> Rehearsal {
        guard !running else { throw VaultError.busy }
        // Not counted as unfinished work: locking stops it at the next file, and it can simply be run again.
        running = true; defer { running = false }; let stop = store.stop
        // Its own set of files, so the album keys the recovery key opens are never on the ring the app reads with.
        let folder = try resolve(store.index.backupBookmark), files = try VaultFiles(root: store.files.directory.deletingLastPathComponent().deletingLastPathComponent(), session: store.session), id = store.index.backupID, vault = store.session.vaultID, retired = store.session.key("album-retired")
        for k in store.files.ring.all { files.ring[UUID()] = k }
        return try await Task.detached {
            try access(folder) {
                let source = folder.appending(path: folderName(id)); var r = Rehearsal()
                guard let raw = try? read(source.appending(path: "recovery.json")) else { throw VaultError.backupUnavailable }
                guard try JSONDecoder().decode(RecoveryEnvelope.self, from: raw).open(key).vaultID == vault else { throw VaultError.wrongRecoveryKey }
                let list: Data; do { list = try read(source.appending(path: "index.bin")) } catch { throw VaultError.backupUnavailable }
                let index = try files.openIndex(list)
                // The recovery key opens every PIN album's key, so those files are checked too. The keys are put away again afterwards.
                for k in AlbumSeal.rescueKeys(index, key, retired: retired) { files.ring[UUID()] = k }; defer { files.ring.clear() }
                // An album whose PIN hasn't been entered since a newer recovery key was made can't be read with this key. Its files are
                // checked for being whole, and counted apart.
                let beyond = AlbumSeal.beyond(index, key)
                for i in index.items {
                    if stop.isOn { throw VaultError.closed }
                    if let a = i.sealed, beyond.contains(a) {
                        for b in [i.originalBlobID ?? i.blobID] + (i.motion.map { [$0.id] } ?? []) {
                            let copy = source.appending(path: "blobs/\(b.uuidString)")
                            if VaultFiles.intact(b, at: copy) { r.shut += 1 }
                            else if VaultFiles.intact(b, at: files.url(b)) { try coordinated(copy, write: true) { try? FileManager.default.removeItem(at: $0); try FileManager.default.copyItem(at: files.url(b), to: $0) }; r.repaired += 1 }
                            else { r.lost += 1 }
                        }
                        continue
                    }
                    for (b, digest) in [(i.originalBlobID ?? i.blobID, i.digest)] + (i.motion.map { [($0.id, $0.digest)] } ?? []) {
                    let copy = source.appending(path: "blobs/\(b.uuidString)")
                    if (try? files.reader(b, at: copy).digest()) == digest { r.good += 1 }
                    else if (try? files.reader(b).digest()) == digest { try coordinated(copy, write: true) { try? FileManager.default.removeItem(at: $0); try FileManager.default.copyItem(at: files.url(b), to: $0) }; r.repaired += 1 }
                    else { r.lost += 1 }
                    }
                }
                return r
            }
        }.value
    }

    /// True only when the copy itself is gone or bad. Being offline, or refused, is a reason to stop and try again, not to give up on an item.
    private static func isLost(_ e: Error, _ u: URL) -> Bool {
        if e as? VaultError == .damaged { return true }
        let n = e as NSError
        return !isWaiting(u) && ((n.domain == NSCocoaErrorDomain && [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(n.code)) || (n.domain == NSPOSIXErrorDomain && n.code == Int(ENOENT)))
    }

    /// Still in iCloud, with only a marker here in its place.
    private static func isWaiting(_ u: URL) -> Bool { FileManager.default.fileExists(atPath: u.deletingLastPathComponent().appending(path: ".\(u.lastPathComponent).icloud").path) }

    /// Restores the newest backup that this key opens. If items are missing or damaged it throws `restoreIncomplete`, so the owner can decide;
    /// with `allowMissing` it brings back the rest.
    static func restore(from picked: URL, key: RecoveryKey, pin: String, manager: KeyManager, allowMissing: Bool = false) throws -> (session: VaultSession, skipped: Int) {
        guard !manager.exists else { throw VaultError.unsupported }
        return try access(picked) {
            let fm = FileManager.default
            let direct = picked.appending(path: "recovery.json"), folders = fm.fileExists(atPath: direct.path) || isWaiting(direct) ? [picked]
                : ((try? fm.contentsOfDirectory(at: picked, includingPropertiesForKeys: nil)) ?? []).filter { $0.lastPathComponent.hasPrefix("Foldlatch Backup") }
            guard !folders.isEmpty else { throw VaultError.backupUnavailable }
            var best: (source: URL, session: VaultSession, files: VaultFiles, index: VaultIndex)?, opened = false
            // Nil only if the file really isn't there. Being offline must never look like a wrong key, or make an older backup look like the newest.
            func fetch(_ u: URL) throws -> Data? { do { return try read(u) } catch { if isLost(error, u) { return nil }; throw VaultError.backupUnavailable } }
            for f in folders {
                guard let d = try fetch(f.appending(path: "recovery.json")), let env = try? JSONDecoder().decode(RecoveryEnvelope.self, from: d), let session = try? env.open(key) else { continue }
                opened = true
                let files = try VaultFiles(root: manager.root, session: session)
                guard let d = try fetch(f.appending(path: "index.bin")), let index = try? files.openIndex(d) else { continue }
                // The date is inside the sealed index, so it can't be altered from outside.
                if (index.lastBackup ?? .distantPast) > (best?.index.lastBackup ?? .distantPast) || best == nil { best = (f, session, files, index) }
            }
            guard let (source, session, _, saved) = best else { throw opened ? VaultError.damaged : VaultError.wrongRecoveryKey }
            // Clears anything left by a restore that was cut short.
            try? fm.removeItem(at: VaultFiles.directory(root: manager.root, id: session.vaultID)); let files = try VaultFiles(root: manager.root, session: session)
            // The recovery key opens every PIN album's key, so files in those albums are checked like the rest. They stay locked afterwards.
            let albumKeys = AlbumSeal.rescueKeys(saved, key, retired: session.key("album-retired")), beyond = AlbumSeal.beyond(saved, key), own = Dictionary(AlbumSeal.albumKeys(saved, key), uniquingKeysWith: { a, _ in a }); for k in albumKeys { files.ring[UUID()] = k }
            do {
                func bring(_ id: UUID) throws {
                    guard !fm.fileExists(atPath: files.url(id).path) else { return }
                    try coordinated(source.appending(path: "blobs/\(id.uuidString)"), write: false) { try fm.copyItem(at: $0, to: files.url(id)) }
                    // Its key may have to change here, even if the folder handed it over as read-only.
                    try? fm.setAttributes([.protectionKey: FileProtectionType.complete, .posixPermissions: 0o644], ofItemAtPath: files.url(id).path)
                }
                var index = saved, skipped = 0; index.items = []
                for var item in saved.items {
                    let small = item.blobID, shut = item.sealed.map(beyond.contains) ?? false, size = item.byteCount
                    if let o = item.originalBlobID { item.blobID = o; item.originalBlobID = nil }
                    func good(_ id: UUID, _ digest: Data?) throws -> (Data, Int)? {
                        do {
                            try bring(id); let r = try files.reader(id), d = try r.digest()
                            guard digest == nil || d == digest else { throw VaultError.damaged }
                            return (d, r.length)
                        } catch {
                            // In a PIN album this recovery key can't open, a whole file is kept as it is. The album's PIN still opens it.
                            if shut, let digest, fm.fileExists(atPath: files.url(id).path), VaultFiles.intact(id, at: files.url(id)) { return (digest, size) }
                            files.remove(id); if isLost(error, source.appending(path: "blobs/\(id.uuidString)")) { return nil }; throw error
                        }
                    }
                    if let (_, n) = try good(item.blobID, item.digest) { item.byteCount = n }
                    // A smaller copy is better than nothing.
                    else if small != item.blobID, let (d, n) = try good(small, nil) { item.blobID = small; item.byteCount = n; item.becomeSmaller(d) }
                    else { skipped += 1; continue }
                    if let t = item.thumbID, (try? bring(t)) == nil { item.thumbID = nil }
                    // The photo is still worth having without its motion, but the owner is told first.
                    if let m = item.motion, try good(m.id, m.digest) == nil { item.motion = nil; skipped += 1 }
                    // A copy still under the key of an album whose PIN has since been removed goes back under the vault's own. One in a PIN
                    // album goes under that album's key, whichever key its copy was under. An album this recovery key can't open waits for its PIN.
                    if item.sealed == nil { for f in item.files { _ = files.shift(f, from: albumKeys, to: nil) }; item.originalKey = nil }
                    else if let k = item.sealed.flatMap({ own[$0] }), item.files.filter({ !files.shift($0, from: albumKeys + [nil], to: k.files) }).isEmpty { item.box = nil; item.originalBox = nil }
                    index.items.append(item)
                }
                index.spent = saved.spent.map { $0.filter { beyond.contains($0.album) }.map { var s = $0; s.kept = true; return s } }.flatMap { $0.isEmpty ? nil : $0 }
                // What travel mode left behind comes too, still sealed for the recovery key.
                var total = saved.items.count
                if let t = saved.travel {
                    // It can't be read without the travel key, so it's only checked for being whole. A file still in iCloud stops the restore.
                    func whole(_ id: UUID) throws -> Bool {
                        do { try bring(id); guard id == t.pack || VaultFiles.intact(id, at: files.url(id)) else { throw VaultError.damaged }; return true }
                        catch { files.remove(id); if isLost(error, source.appending(path: "blobs/\(id.uuidString)")) { return false }; throw error }
                    }
                    total += t.items + t.records
                    if try whole(t.pack) { var lost = 0; for id in t.files { if try !whole(id) { lost += 1 } }; skipped += min(lost, max(t.items, 1)) }
                    else { index.travel = nil; skipped += max(t.items + t.records, 1) }
                }
                guard skipped == 0 || allowMissing else { throw VaultError.restoreIncomplete(skipped, of: total) }
                // A new id keeps two phones restored from one backup from overwriting each other.
                index.backupID = UUID(); index.rekeyed = nil; index.eraseSet = nil; index.lastBackup = nil; index.backupHushed = .now; index.autoBackup = false; index.backupBookmark = nil; index.recoveryUnconfirmed = nil
                try files.save(index)
                _ = try manager.create(pin: pin, session: session, recovery: key, inboxPublicKey: index.identity.agreement().publicKey.rawRepresentation)
                VaultStore.forgetAutoFill()
                return (session, skipped)
            } catch { try? fm.removeItem(at: files.directory); throw error }
        }
    }

    @MainActor static func exportOriginal(_ item: VaultItem, in store: VaultStore, to url: URL) async throws {
        guard let o = item.originalBlobID else { throw VaultError.notFound }
        let folder = try resolve(store.index.backupBookmark), files = store.files, id = store.index.backupID, keys = store.originalKeys(store.item(item.id) ?? item)
        try await Task.detached { try access(folder) { guard try files.reader(o, at: folder.appending(path: "\(folderName(id))/blobs/\(o.uuidString)"), also: keys).copy(to: url) == item.digest else { try? FileManager.default.removeItem(at: url); throw VaultError.damaged } } }.value
    }

    // MARK: Space saver

    /// Swaps a large photo for a smaller one, but only once the backup copy of the original decrypts and matches.
    @MainActor static func slim(_ item: VaultItem, in store: VaultStore) async throws -> Int {
        // Something in a PIN album keeps its full size here. The copy must be under the vault's own key: one still under the key of an
        // album it has left waits for the next backup.
        guard item.kind == .photo, item.motion == nil, item.originalBlobID == nil, item.byteCount > 700_000, item.sealed == nil else { return 0 }
        let folder = try resolve(store.index.backupBookmark), files = store.files, id = store.index.backupID
        guard let (blob, size) = try await MediaTools.work({ () throws -> (UUID, Int)? in
            try access(folder) {
                let copy = folder.appending(path: "\(folderName(id))/blobs/\(item.blobID.uuidString)")
                guard FileManager.default.fileExists(atPath: copy.path), (try? files.ownReader(item.blobID, at: copy).digest()) == item.digest else { throw VaultError.backupUnavailable }
                guard let img = MediaTools.downsample(try files.reader(item.blobID).readAll(), max: 2048), let small = MediaTools.encode(img, quality: 0.6), small.count < item.byteCount / 2 else { return nil }
                return (try files.store(data: small).0, small.count)
            }
        }) else { return 0 }
        try store.update { x in if let i = x.items.firstIndex(where: { $0.id == item.id }) { x.items[i].originalBlobID = item.blobID; x.items[i].blobID = blob; x.items[i].byteCount = size } }
        files.remove(item.blobID)
        return item.byteCount - size
    }
    /// Every large photo in turn. One the backup doesn't hold yet is counted and left as it is, rather than stopping the rest.
    @MainActor static func slimAll(in store: VaultStore) async throws -> (saved: Int, waiting: Int) {
        let folder = try resolve(store.index.backupBookmark), blobs = folder.appending(path: "\(folderName(store.index.backupID))/blobs")
        func reachable() -> Bool { access(folder) { FileManager.default.fileExists(atPath: blobs.path) } }
        guard reachable() else { throw VaultError.backupUnavailable }
        var saved = 0, waiting = 0
        for i in store.live { do { saved += try await slim(i, in: store) } catch VaultError.backupUnavailable where reachable() { waiting += 1 } }
        return (saved, waiting)
    }
    @MainActor static func bringBack(_ item: VaultItem, in store: VaultStore) async throws {
        guard let item = store.item(item.id), let original = item.originalBlobID else { return }
        // It goes straight under the key its item is under, before it takes its place.
        let lock = item.sealed.flatMap { store.album($0)?.lock?.publicKey }, own = item.sealed.flatMap { store.albumSecrets[$0]?.files }, keys = store.originalKeys(item)
        guard item.sealed == nil || own != nil else { throw VaultError.albumShut }
        let folder = try resolve(store.index.backupBookmark), files = store.files, id = store.index.backupID
        let size = try await Task.detached {
            try access(folder) {
                let copy = folder.appending(path: "\(folderName(id))/blobs/\(original.uuidString)")
                // Fetched beside the vault and checked before it takes its place, so an interrupted copy never does.
                let fm = FileManager.default, part = fm.temporaryDirectory.appending(path: UUID().uuidString); defer { try? fm.removeItem(at: part) }
                do { try coordinated(copy, write: false) { try fm.copyItem(at: $0, to: part) } } catch { throw VaultError.backupUnavailable }
                let r = try files.reader(original, at: part, also: keys)
                guard try r.digest() == item.digest, try files.shift(original, at: part, from: keys + files.ring.all + [nil], to: own) else { throw VaultError.damaged }
                files.remove(original); try fm.moveItem(at: part, to: files.url(original))
                try? fm.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: files.url(original).path)
                return r.length
            }
        }.value
        // If its item changed hands meanwhile, the file fetched may be under the wrong key. The original is still in the folder.
        guard let now = store.item(item.id), now.originalBlobID == original, now.blobID == item.blobID, now.sealed == item.sealed, now.sealed.flatMap({ store.album($0)?.lock?.publicKey }) == lock else { files.remove(original); throw VaultError.stillMoving }
        try store.update { x in
            guard let i = x.items.firstIndex(where: { $0.id == item.id }) else { return }
            x.items[i].blobID = original; x.items[i].originalBlobID = nil; x.items[i].byteCount = size
            // The folder's copy is still under the key it had until the next backup.
            if let a = x.items[i].sealed, let b = x.items[i].originalBox { x.spent = (x.spent ?? []) + [SpentBox(album: a, box: b)] }
            x.items[i].originalBox = nil; x.items[i].originalKey = nil; x.rekeyed = (x.rekeyed ?? []) + [original]
        }
        files.remove(item.blobID)
    }
}
