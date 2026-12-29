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
        let index = store.index, slimmed = index.items.filter { $0.originalBlobID != nil }, old = try? resolve(index.backupBookmark), files = store.files, stop = store.stop
        let mark = try access(folder) { try folder.bookmarkData() }
        let lost = try await Task.detached { () -> [UUID: Data] in
            guard !slimmed.isEmpty else { return [:] }
            return try access(old ?? folder) { try access(folder) {
                let name = "\(folderName(index.backupID))/blobs", to = folder.appending(path: name); var lost: [UUID: Data] = [:]
                try FileManager.default.createDirectory(at: to, withIntermediateDirectories: true)
                for i in slimmed {
                    if stop.isOn { throw VaultError.closed }
                    let id = i.originalBlobID!, copy = to.appending(path: id.uuidString)
                    func good(_ u: URL) -> Bool { (try? files.reader(id, at: u).digest()) == i.digest }
                    if good(copy) { continue }
                    if let from = old?.appending(path: "\(name)/\(id.uuidString)"), from.standardizedFileURL != copy.standardizedFileURL, good(from) {
                        try coordinated(copy, write: true) { u in try? FileManager.default.removeItem(at: u); try FileManager.default.copyItem(at: from, to: u) }
                        if good(copy) { continue }
                    }
                    lost[i.id] = try files.reader(i.blobID).digest()
                }
                return lost
            } }
        }.value
        guard lost.isEmpty || givingUp else { throw VaultError.originalsMissing(lost.count) }
        try store.update { x in
            for n in x.items.indices { if let d = lost[x.items[n].id] { x.items[n].becomeSmaller(d) } }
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

    @MainActor private static var running = false

    @MainActor static func run(_ store: VaultStore, envelope: RecoveryEnvelope, step: @escaping @MainActor (Int, Int) -> Void = { _, _ in }) async throws {
        // The decoy backs up like any vault, so it doesn't stand out. Its key was never shown to anyone, so it can't be restored, as its settings page says.
        let envelope = store.session.isPrimary ? envelope : try RecoveryEnvelope(store.session, RecoveryKey())
        guard !running else { throw VaultError.busy }
        // Not counted as unfinished work: locking stops it at the next file, and it can simply be run again.
        running = true; defer { running = false }; let stop = store.stop
        let folder = try resolve(store.index.backupBookmark), index = store.index, files = store.files, moving = store.rekeyingNow > 0
        let dest = folder.appending(path: folderName(index.backupID)), blobs = dest.appending(path: "blobs")
        let missing = try await Task.detached { () -> Int in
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
                let sealed = try files.sealIndex(portable), key = try JSONEncoder().encode(envelope)
                // A file whose key changed is the same size, so its copy is brought in line here. One that left a PIN album is done
                // before the index is written and one that went into an album after, so whatever is in the folder can always be opened
                // by the index beside it, even if this stops halfway.
                let rekeyed = Set(index.rekeyed ?? []), shut = Set(index.items.filter { $0.sealed != nil }.flatMap(\.files))
                func align(_ ids: Set<UUID>) throws {
                    for id in ids {
                        if stop.isOn { throw VaultError.closed }
                        let to = blobs.appending(path: id.uuidString), from = files.url(id)
                        guard fm.fileExists(atPath: from.path), fm.fileExists(atPath: to.path) else { continue }
                        try coordinated(to, write: true) { u in do { try BlobCipher.alignPrefix(of: u, to: from) } catch { try? fm.removeItem(at: u); try fm.copyItem(at: from, to: u) } }
                    }
                }
                try align(rekeyed.subtracting(shut))
                try coordinated(dest.appending(path: "recovery.json"), write: true) { try key.write(to: $0, options: .atomic) }
                try coordinated(dest.appending(path: "index.bin"), write: true) { try sealed.write(to: $0, options: .atomic) }
                try align(rekeyed.intersection(shut))
                return missing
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
        try store.update { x in
            let used = Set(x.items.compactMap(\.sealed))
            x.lastBackup = .now; x.rekeyed = x.rekeyed.map { Array($0.dropFirst(moved)) }.flatMap { $0.isEmpty ? nil : $0 }
            x.retired = x.retired.map { $0.filter { !quiet || !old.contains($0.sealed) || used.contains($0.album) } }.flatMap { $0.isEmpty ? nil : $0 }
        }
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
                guard let raw = try? Data(contentsOf: source.appending(path: "recovery.json")) else { throw VaultError.backupUnavailable }
                guard try JSONDecoder().decode(RecoveryEnvelope.self, from: raw).open(key).vaultID == vault else { throw VaultError.wrongRecoveryKey }
                let index = try files.openIndex(Data(contentsOf: source.appending(path: "index.bin")))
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
        let n = e as NSError, waiting = u.deletingLastPathComponent().appending(path: ".\(u.lastPathComponent).icloud") // still in iCloud
        return !FileManager.default.fileExists(atPath: waiting.path) && ((n.domain == NSCocoaErrorDomain && [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(n.code)) || (n.domain == NSPOSIXErrorDomain && n.code == Int(ENOENT)))
    }

    /// Restores the newest backup that this key opens. If items are missing or damaged it throws `restoreIncomplete`, so the owner can decide;
    /// with `allowMissing` it brings back the rest.
    static func restore(from picked: URL, key: RecoveryKey, pin: String, manager: KeyManager, allowMissing: Bool = false) throws -> (session: VaultSession, skipped: Int) {
        guard !manager.exists else { throw VaultError.unsupported }
        return try access(picked) {
            let fm = FileManager.default
            let folders = fm.fileExists(atPath: picked.appending(path: "recovery.json").path) ? [picked]
                : ((try? fm.contentsOfDirectory(at: picked, includingPropertiesForKeys: nil)) ?? []).filter { $0.lastPathComponent.hasPrefix("Foldlatch Backup") }
            guard !folders.isEmpty else { throw VaultError.backupUnavailable }
            var best: (source: URL, session: VaultSession, files: VaultFiles, index: VaultIndex)?, opened = false
            for f in folders {
                guard let env = try? JSONDecoder().decode(RecoveryEnvelope.self, from: Data(contentsOf: f.appending(path: "recovery.json"))), let session = try? env.open(key) else { continue }
                opened = true
                let files = try VaultFiles(root: manager.root, session: session)
                guard let d = try? Data(contentsOf: f.appending(path: "index.bin")), let index = try? files.openIndex(d) else { continue }
                // The date is inside the sealed index, so it can't be altered from outside.
                if (index.lastBackup ?? .distantPast) > (best?.index.lastBackup ?? .distantPast) || best == nil { best = (f, session, files, index) }
            }
            guard let (source, session, _, saved) = best else { throw opened ? VaultError.damaged : VaultError.wrongRecoveryKey }
            // Clears anything left by a restore that was cut short.
            try? fm.removeItem(at: VaultFiles.directory(root: manager.root, id: session.vaultID)); let files = try VaultFiles(root: manager.root, session: session)
            // The recovery key opens every PIN album's key, so files in those albums are checked like the rest. They stay locked afterwards.
            let albumKeys = AlbumSeal.rescueKeys(saved, key, retired: session.key("album-retired")), beyond = AlbumSeal.beyond(saved, key); for k in albumKeys { files.ring[UUID()] = k }
            do {
                func bring(_ id: UUID) throws {
                    guard !fm.fileExists(atPath: files.url(id).path) else { return }
                    try coordinated(source.appending(path: "blobs/\(id.uuidString)"), write: false) { try fm.copyItem(at: $0, to: files.url(id)) }
                    try? fm.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: files.url(id).path)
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
                    // A copy still under the key of an album whose PIN has since been removed goes back under the vault's own.
                    if item.sealed == nil { for f in item.files { _ = files.shift(f, from: albumKeys, to: nil) } }
                    // The photo is still worth having without its motion, but the owner is told first.
                    if let m = item.motion, try good(m.id, m.digest) == nil { item.motion = nil; skipped += 1 }
                    index.items.append(item)
                }
                // What travel mode left behind comes too, still sealed for the recovery key.
                if let t = saved.travel { do { for id in t.all { try bring(id) } } catch { index.travel = nil } }
                guard skipped == 0 || allowMissing else { throw VaultError.restoreIncomplete(skipped, of: saved.items.count) }
                // A new id keeps two phones restored from one backup from overwriting each other.
                index.backupID = UUID(); index.rekeyed = nil; index.eraseSet = nil; index.lastBackup = nil; index.autoBackup = false; index.backupBookmark = nil; index.recoveryUnconfirmed = nil
                try files.save(index)
                _ = try manager.create(pin: pin, session: session, recovery: key, inboxPublicKey: index.identity.agreement().publicKey.rawRepresentation)
                VaultStore.forgetAutoFill()
                return (session, skipped)
            } catch { try? fm.removeItem(at: files.directory); throw error }
        }
    }

    @MainActor static func exportOriginal(_ item: VaultItem, in store: VaultStore, to url: URL) async throws {
        guard let o = item.originalBlobID else { throw VaultError.notFound }
        let folder = try resolve(store.index.backupBookmark), files = store.files, id = store.index.backupID
        try await Task.detached { try access(folder) { guard try files.reader(o, at: folder.appending(path: "\(folderName(id))/blobs/\(o.uuidString)")).copy(to: url) == item.digest else { try? FileManager.default.removeItem(at: url); throw VaultError.damaged } } }.value
    }

    // MARK: Space saver

    /// Swaps a large photo for a smaller one, but only once the backup copy of the original decrypts and matches.
    @MainActor static func slim(_ item: VaultItem, in store: VaultStore) async throws -> Int {
        // Something in a PIN album keeps its full size here: its original would sit in the backup folder under the vault's key alone.
        guard item.kind == .photo, item.motion == nil, item.originalBlobID == nil, item.byteCount > 700_000, item.sealed == nil else { return 0 }
        let folder = try resolve(store.index.backupBookmark), files = store.files, id = store.index.backupID
        guard let (blob, size) = try await MediaTools.work({ () throws -> (UUID, Int)? in
            try access(folder) {
                let copy = folder.appending(path: "\(folderName(id))/blobs/\(item.blobID.uuidString)")
                guard FileManager.default.fileExists(atPath: copy.path), try files.reader(item.blobID, at: copy).digest() == item.digest else { throw VaultError.backupUnavailable }
                guard let img = MediaTools.downsample(try files.reader(item.blobID).readAll(), max: 2048), let small = MediaTools.encode(img, quality: 0.6), small.count < item.byteCount / 2 else { return nil }
                return (try files.store(data: small).0, small.count)
            }
        }) else { return 0 }
        try store.update { x in if let i = x.items.firstIndex(where: { $0.id == item.id }) { x.items[i].originalBlobID = item.blobID; x.items[i].blobID = blob; x.items[i].byteCount = size } }
        files.remove(item.blobID)
        return item.byteCount - size
    }
    @MainActor static func bringBack(_ item: VaultItem, in store: VaultStore) async throws {
        guard let original = item.originalBlobID else { return }
        let folder = try resolve(store.index.backupBookmark), files = store.files, id = store.index.backupID
        let size = try await Task.detached {
            try access(folder) {
                let copy = folder.appending(path: "\(folderName(id))/blobs/\(original.uuidString)")
                // Fetched beside the vault and checked before it takes its place, so an interrupted copy never does.
                let fm = FileManager.default, part = fm.temporaryDirectory.appending(path: UUID().uuidString); defer { try? fm.removeItem(at: part) }
                do { try coordinated(copy, write: false) { try fm.copyItem(at: $0, to: part) } } catch { throw VaultError.backupUnavailable }
                let r = try files.reader(original, at: part)
                guard try r.digest() == item.digest else { throw VaultError.damaged }
                files.remove(original); try fm.moveItem(at: part, to: files.url(original))
                try? fm.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: files.url(original).path)
                return r.length
            }
        }.value
        try store.update { x in if let i = x.items.firstIndex(where: { $0.id == item.id }) { x.items[i].blobID = original; x.items[i].originalBlobID = nil; x.items[i].byteCount = size } }
        files.remove(item.blobID)
    }
}
