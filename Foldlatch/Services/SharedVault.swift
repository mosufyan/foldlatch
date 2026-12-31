import CryptoKit
import Foundation

/// A vault several people use, kept as sealed files in a folder they all reach, such as a shared iCloud Drive folder.
/// The folder is never trusted. It can lose or withhold files, but it can't read, alter, add or replay anything unnoticed:
/// - the owner signs the member list, each list names the one before it, and every phone remembers the newest it has seen;
/// - every change is signed by its author, and only owners' and editors' changes count;
/// - each new list has a new key, so someone removed can't read what is added later, and what they add later is refused.
enum SharedVault {
    enum Role: String, Codable, Sendable, CaseIterable { case owner, editor, viewer }
    struct Member: Codable, Hashable, Identifiable, Sendable { var card: ContactCard, role: Role; var id: Data { card.id } }

    struct List: Codable, Sendable {
        let vault: UUID, name: String, number: Int, previous: Data?, members: [Member]
        /// By member id: every key so far, sealed to that member.
        let keys: [String: Data]
        /// Changes made under older lists that still count. Anything else from back then arrived too late, perhaps from someone removed.
        let accepted: [Data]
    }
    struct Entry: Codable, Sendable { let vault: UUID, list: Int, id: UUID, author: Data, sealed: Data }
    struct Signed: Codable, Sendable { let body: Data, signature: Data }

    struct Change: Codable, Sendable {
        enum Kind: String, Codable, Sendable { case item, record, gone }
        struct Blob: Codable, Sendable { let id: UUID, key: Data, digest: Data }
        let target: UUID, counter: Int, kind: Kind
        var item: VaultItem?, blob: Blob?, record: PrivateRecord?
    }
    /// One vault as this phone last saw it. Lives in the encrypted index.
    struct Link: Codable, Identifiable, Sendable {
        struct Seen: Codable, Sendable { var counter: Int, digest: Data?, local: UUID, print: Data, mine: Bool, gone = false; var blob: Change.Blob? }
        let id: UUID
        var name: String, album: UUID, bookmark: Data?
        /// Fixed when joining. A list signed by anyone else is refused.
        let owner: ContactCard
        var number: Int, head: Data, members: [Member], role: Role
        var seen: [UUID: Seen] = [:]
        var lastSync: Date?
    }
    struct Latest: Sendable { let change: Change, digest: Data, author: Data }
    struct Snapshot: Sendable { let list: List, head: Data, keys: [SymmetricKey], latest: [UUID: Latest], digests: [Data] }

    static let listContext = Data("foldlatch/1/shared-list".utf8), entryContext = Data("foldlatch/1/shared-entry".utf8)
    private static let maxFile = 8 << 20, maxLists = 2000, maxEntries = 50_000, maxBlob = 4 << 30
    static let maxStep = 1 << 20

    static func folderName(_ id: UUID) -> String { "Foldlatch Shared \(id.uuidString.prefix(8))" }
    private static func hash(_ d: Data) -> Data { Data(SHA256.hash(data: d)) }
    private static func keyInfo(_ v: UUID, _ n: Int) -> String { "foldlatch/1/shared-key|\(v.uuidString)|\(n)" }
    private static func aad(_ e: (UUID, Int, UUID, Data)) -> Data { Data("foldlatch/1/shared-entry|\(e.0.uuidString)|\(e.1)|\(e.2.uuidString)|\(e.3.base64EncodedString())".utf8) }
    private static func sign<T: Encodable>(_ v: T, _ me: Identity, _ context: Data) throws -> (Data, Data) {
        let body = try JSONEncoder().encode(v); return (try JSONEncoder().encode(Signed(body: body, signature: me.sign(body, context))), hash(body))
    }
    private static func open(_ d: Data, by card: ContactCard, _ context: Data) throws -> Data {
        guard let s = try? JSONDecoder().decode(Signed.self, from: d), card.signed(s.body, s.signature, context) else { throw VaultError.badSignature }
        return s.body
    }

    // MARK: Folder

    static func base(_ folder: URL, _ id: UUID) -> URL { folder.lastPathComponent == folderName(id) ? folder : folder.appending(path: folderName(id)) }
    static func blob(_ base: URL, _ id: UUID) -> URL { base.appending(path: "files/\(id.uuidString)") }
    private static func names(_ dir: URL) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).map { $0.hasPrefix(".") && $0.hasSuffix(".icloud") ? String($0.dropFirst().dropLast(7)) : $0 } }
    private static func load(_ u: URL) throws -> Data {
        var d = Data(); try BackupService.coordinated(u, write: false) { guard try $0.fileSize() <= maxFile else { throw VaultError.damaged }; d = try Data(contentsOf: $0) }; return d
    }
    private static func save(_ d: Data, _ u: URL) throws {
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try BackupService.coordinated(u, write: true) { try d.write(to: $0, options: .atomic) }
    }

    // MARK: Lists

    static func writeList(_ base: URL, vault: UUID, name: String, members: [Member], after old: Snapshot?, me: Identity) throws {
        let n = (old?.list.number ?? 0) + 1, keys = (old?.keys ?? []) + [SymmetricKey(size: .bits256)], bundle = try JSONEncoder().encode(keys.map(\.bytes))
        var sealed: [String: Data] = [:]
        for m in members { sealed[m.id.base64EncodedString()] = try PQBox.seal(bundle, to: m.card.agreementKey, info: keyInfo(vault, n)) }
        let u = base.appending(path: String(format: "lists/%06d", n)); guard !FileManager.default.fileExists(atPath: u.path) else { throw VaultError.busy }
        try save(sign(List(vault: vault, name: name, number: n, previous: old?.head, members: members, keys: sealed, accepted: old?.digests ?? []), me, listContext).0, u)
    }

    /// Reads and checks everything. `remembered` is the newest list this phone has accepted; anything older or different is refused.
    static func read(_ base: URL, vault: UUID, owner: ContactCard, me: Identity, remembered: (number: Int, head: Data)?) throws -> Snapshot {
        let mine = try me.card(name: "").id, files = names(base.appending(path: "lists")).filter { Int($0) != nil }.sorted()
        guard !files.isEmpty, files.count <= maxLists else { throw files.isEmpty ? VaultError.backupUnavailable : VaultError.damaged }
        var lists: [List] = [], head: Data?
        for (i, f) in files.enumerated() {
            let body = try open(load(base.appending(path: "lists/\(f)")), by: owner, listContext)
            guard let l = try? JSONDecoder().decode(List.self, from: body), l.vault == vault, l.number == i + 1, l.previous == head, l.members.filter({ $0.role == .owner }).map(\.id) == [owner.id], Set(l.members.map(\.id)).count == l.members.count else { throw VaultError.damaged }
            head = hash(body); lists.append(l)
            if let r = remembered, r.number == l.number, r.head != head { throw VaultError.rolledBack }
        }
        let now = lists.last!; if let r = remembered, now.number < r.number { throw VaultError.rolledBack }
        guard now.members.contains(where: { $0.id == mine }), let box = now.keys[mine.base64EncodedString()] else { throw VaultError.notMember }
        guard let raw = try? JSONDecoder().decode([Data].self, from: PQBox.open(box, with: me.agreement(), info: keyInfo(vault, now.number))), raw.count == now.number, raw.allSatisfy({ $0.count == 32 }) else { throw VaultError.damaged }
        let keys = raw.map { SymmetricKey(data: $0) }, accepted = Set(now.accepted)
        var all: [UUID: [Latest]] = [:], latest: [UUID: Latest] = [:], digests: [Data] = []
        let entries = names(base.appending(path: "changes")).filter { UUID(uuidString: $0) != nil }; guard entries.count <= maxEntries else { throw VaultError.damaged }
        for f in entries {
            // One bad file is skipped, so nobody with access to the folder can block the others by dropping junk in it.
            guard let d = try? load(base.appending(path: "changes/\(f)")), let s = try? JSONDecoder().decode(Signed.self, from: d), let e = try? JSONDecoder().decode(Entry.self, from: s.body),
                  e.vault == vault, e.id.uuidString == f, (1...lists.count).contains(e.list), let author = lists[e.list - 1].members.first(where: { $0.id == e.author }), author.role != .viewer,
                  (try? open(d, by: author.card, entryContext)) != nil else { continue }
            let digest = hash(s.body); guard e.list == now.number || accepted.contains(digest) else { continue }
            guard let plain = try? Padding.unwrap(Seal.open(e.sealed, KeyDerivation.hkdf(keys[e.list - 1], info: "foldlatch/1/shared-entry"), aad: aad((vault, e.list, e.id, e.author)))), let c = try? JSONDecoder().decode(Change.self, from: plain), c.counter > 0, c.counter < 1 << 40 else { continue }
            all[c.target, default: []].append(Latest(change: c, digest: digest, author: e.author))
        }
        // Counters may only climb in steps. One huge number would otherwise leave no room above it and freeze that thing for good.
        for (t, list) in all {
            for l in list.sorted(by: { $0.change.counter < $1.change.counter }) {
                guard l.change.counter <= (latest[t]?.change.counter ?? 0) + maxStep else { break }
                digests.append(l.digest); if let old = latest[t], !newer((l.change.counter, l.digest), than: (old.change.counter, old.digest)) { continue }; latest[t] = l
            }
        }
        return Snapshot(list: now, head: head!, keys: keys, latest: latest, digests: digests)
    }
    /// Every phone picks the same winner when two people change one thing at once.
    static func newer(_ a: (Int, Data), than b: (Int, Data?)) -> Bool { a.0 != b.0 ? a.0 > b.0 : b.1.map { $0.lexicographicallyPrecedes(a.1) } ?? true }

    /// Ours still has to go out if it never did, or if what counts in the folder is older, as when the owner changed the list at that moment.
    static func unsent(_ counter: Int, _ digest: Data?, _ latest: Latest?) -> Bool { guard let digest, let latest else { return true }; return newer((counter, digest), than: (latest.change.counter, latest.digest)) }
    static func fits(_ size: Int) -> Bool {
        let free = (try? URL.temporaryDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage) ?? 0
        return size <= maxBlob && Int64(size) + (200 << 20) < free
    }

    static func write(_ c: Change, _ base: URL, _ s: Snapshot, me: Identity) throws -> Data {
        let id = UUID(), author = try me.card(name: "").id, n = s.list.number
        let sealed = try Seal.seal(Padding.wrap(JSONEncoder().encode(c)), KeyDerivation.hkdf(s.keys[n - 1], info: "foldlatch/1/shared-entry"), aad: aad((s.list.vault, n, id, author)))
        let (d, digest) = try sign(Entry(vault: s.list.vault, list: n, id: id, author: author, sealed: sealed), me, entryContext)
        try save(d, base.appending(path: "changes/\(id.uuidString)")); return digest
    }
    /// Finds shared vaults in a folder without trusting them: only the id is used, and `read` checks the rest.
    static func find(_ folder: URL) -> [URL] { folder.lastPathComponent.hasPrefix("Foldlatch Shared ") ? [folder] : names(folder).filter { $0.hasPrefix("Foldlatch Shared ") }.map { folder.appending(path: $0) } }
    static func peek(_ base: URL) throws -> List { guard let f = names(base.appending(path: "lists")).filter({ Int($0) != nil }).sorted().first, let s = try? JSONDecoder().decode(Signed.self, from: load(base.appending(path: "lists/\(f)"))), let l = try? JSONDecoder().decode(List.self, from: s.body) else { throw VaultError.damaged }; return l }
}

extension PrivateRecord {
    /// A record from someone else: bounded, and stripped of anything only its owner should set.
    static func received(_ r: PrivateRecord) -> PrivateRecord {
        var o = PrivateRecord(kind: r.kind, title: r.title.plain(200), fields: r.fields.prefix(100).map { .init(label: $0.label.plain(120), value: String($0.value.prefix(100_000)), secret: $0.secret, style: $0.style) })
        o.tags = r.tags.map { $0.prefix(20).map { $0.plain(60) } }; o.expires = r.expires; o.tint = r.tint; return o
    }
    func forSharing() -> PrivateRecord { var r = self; r.id = UUID(); r.history = nil; r.favorite = nil; r.archived = nil; r.vault = nil; r.autofill = nil; r.passkeys = nil; r.passwordChanged = nil; r.trashedAt = nil; return r }
    var print: Data { Data(SHA256.hash(data: Data(([kind.rawValue, title] + (tags ?? []) + ["\(tint ?? -1)", expires.map { "\($0.timeIntervalSince1970)" } ?? ""] + fields.flatMap { [$0.label, $0.value, "\($0.secret)", $0.style?.rawValue ?? ""] }).map { "\($0.utf8.count):\($0)" }.joined().utf8))) }
}
extension VaultItem { var print: Data { Data(SHA256.hash(data: digest + Data(filename.utf8))) } }

// MARK: Keeping this phone in step

extension VaultStore {
    func shared(_ id: UUID) -> SharedVault.Link? { index.shared?.first { $0.id == id } }
    private func change(_ id: UUID, _ body: (inout SharedVault.Link) -> Void) throws { try update { x in if let i = x.shared?.firstIndex(where: { $0.id == id }) { body(&x.shared![i]) } } }
    private func inFolder<T: Sendable>(_ link: SharedVault.Link, _ body: @escaping @Sendable (URL) throws -> T) async throws -> T {
        let folder = try BackupService.resolve(link.bookmark), id = link.id
        return try await MediaTools.work { try BackupService.access(folder) { try body(SharedVault.base(folder, id)) } }
    }

    @discardableResult func createShared(_ name: String, in folder: URL) async throws -> UUID {
        let id = UUID(), me = index.identity, card = try me.card(name: index.displayName), mark = try BackupService.access(folder) { try folder.bookmarkData() }
        let s = try await MediaTools.work { try BackupService.access(folder) { () -> SharedVault.Snapshot in
            let base = SharedVault.base(folder, id); try SharedVault.writeList(base, vault: id, name: name, members: [.init(card: card, role: .owner)], after: nil, me: me)
            return try SharedVault.read(base, vault: id, owner: card, me: me, remembered: nil)
        } }
        try link(id, name, mark, card, s, .owner); return id
    }
    private func link(_ id: UUID, _ name: String, _ mark: Data, _ owner: ContactCard, _ s: SharedVault.Snapshot, _ role: SharedVault.Role) throws {
        try update { x in let a = Album(name: name, tint: 4); x.albums.append(a); x.shared = (x.shared ?? []) + [.init(id: id, name: name, album: a.id, bookmark: mark, owner: owner, number: s.list.number, head: s.head, members: s.list.members, role: role)] }
    }
    /// Joins only vaults owned by someone already in the contacts, whose keys are therefore known. Also reconnects a vault after a restore.
    func joinShared(in folder: URL) async throws -> UUID {
        let me = index.identity, mine = try me.card(name: "").id, mark = try BackupService.access(folder) { try folder.bookmarkData() }, known = index.contacts + [try me.card(name: index.displayName)], old = index.shared ?? []
        let (id, owner, s) = try await MediaTools.work { try BackupService.access(folder) { () -> (UUID, ContactCard, SharedVault.Snapshot) in
            var why: Error = VaultError.backupUnavailable
            for base in SharedVault.find(folder) {
                do {
                    let l = try SharedVault.peek(base), before = old.first { $0.id == l.vault }
                    guard before?.bookmark == nil || SharedVault.find(folder).count == 1 else { continue }
                    guard let o = before?.owner ?? known.first(where: { c in l.members.contains { $0.role == .owner && $0.id == c.id } }) else { throw VaultError.unknownOwner }
                    return (l.vault, o, try SharedVault.read(base, vault: l.vault, owner: o, me: me, remembered: before.map { ($0.number, $0.head) }))
                } catch { why = error }
            }
            throw why
        } }
        guard let role = s.list.members.first(where: { $0.id == mine })?.role else { throw VaultError.notMember }
        if old.contains(where: { $0.id == id }) { try change(id) { $0.bookmark = mark } } else { try link(id, s.list.name.plain(60), mark, owner, s, role) }
        return id
    }
    /// Adds, removes or changes people. Always makes a new key, so whoever was removed can't read what comes next.
    func setMembers(_ id: UUID, _ people: [SharedVault.Member]) async throws {
        guard let l = shared(id), l.role == .owner else { throw VaultError.notMember }
        let me = index.identity, members = [SharedVault.Member(card: try me.card(name: index.displayName), role: .owner)] + people.filter { $0.id != l.owner.id }.map { .init(card: $0.card, role: $0.role == .viewer ? .viewer : .editor) }
        // So nobody's finished work is left out of the accepted list. A photo held back here must not stop someone being removed.
        do { try await sync(id) } catch is PlaceKept {}
        guard let now = shared(id) else { throw VaultError.notFound }
        let s = try await inFolder(now) { base -> SharedVault.Snapshot in
            let old = try SharedVault.read(base, vault: id, owner: now.owner, me: me, remembered: (now.number, now.head))
            try SharedVault.writeList(base, vault: id, name: now.name, members: members, after: old, me: me)
            return try SharedVault.read(base, vault: id, owner: now.owner, me: me, remembered: (now.number, now.head))
        }
        try change(id) { $0.number = s.list.number; $0.head = s.head; $0.members = s.list.members }
    }
    /// Stops following. What was copied here stays, as ordinary private items.
    func leaveShared(_ id: UUID) throws { try update { x in x.shared?.removeAll { $0.id == id }; for i in x.records.indices where x.records[i].vault == id { x.records[i].vault = nil } } }

    func sync(_ id: UUID) async throws {
        guard let start = shared(id) else { throw VaultError.notFound }
        guard syncing.insert(id).inserted else { return }; defer { syncing.remove(id) }
        beginWork(); defer { endWork() }
        let me = index.identity, mine = try me.card(name: "").id, files = files, stop = stop, seen = start.seen
        let s = try await inFolder(start) { try SharedVault.read($0, vault: id, owner: start.owner, me: me, remembered: (start.number, start.head)) }
        let role = s.list.members.first { $0.id == mine }!.role, people = Dictionary(s.list.members.map { ($0.id, $0.card.name) }, uniquingKeysWith: { a, _ in a })

        // 1. Bring in what others did. Files are copied and checked before the index mentions them.
        let news = s.latest.filter { t, l in seen[t].map { SharedVault.newer((l.change.counter, l.digest), than: ($0.counter, $0.digest)) } ?? true }
        let haveLocal = Set(news.keys.filter { t in seen[t].map { item($0.local) != nil } ?? false })
        let fetched = try await inFolder(start) { base -> [UUID: VaultItem] in
            var out: [UUID: VaultItem] = [:]
            for (t, l) in news where l.change.kind == .item && !haveLocal.contains(t) && !stop.isOn {
                guard let b = l.change.blob, let i = l.change.item, b.key.count == 32 else { continue }
                var made: UUID?
                do {
                    var stored: (UUID, Data)?, size = 0
                    try BackupService.coordinated(SharedVault.blob(base, b.id), write: false) { let r = try BlobReader(url: $0, id: b.id, key: SymmetricKey(data: b.key)); size = r.length; guard SharedVault.fits(size) else { throw VaultError.tooBig }; stored = try files.store(reader: r) }
                    guard let (blob, digest) = stored else { continue }; made = blob
                    guard digest == b.digest else { throw VaultError.damaged }
                    var v = VaultItem.received(i, blobID: blob, digest: digest, size: size, expiresAt: nil); v.sharedBy = people[l.author] ?? "Someone who has left"
                    if v.kind == .photo, size <= 256 << 20, let img = MediaTools.downsample(try files.reader(blob).readAll(), max: 480), let d = MediaTools.encode(img, quality: 0.7) { v.thumbID = try files.store(data: d).0 }
                    out[t] = v
                } catch { made.map(files.remove) } // not there yet, or damaged: tried again next time
            }
            return out
        }
        guard !isClosed, shared(id) != nil else { for i in fetched.values { files.remove(i.blobID); i.thumbID.map(files.remove) }; throw VaultError.closed }
        try update { x in
            guard let n = x.shared?.firstIndex(where: { $0.id == id }) else { return }
            for (t, l) in news {
                let c = l.change, was = x.shared![n].seen[t]; var local = was?.local ?? UUID(), print = Data()
                switch c.kind {
                case .item:
                    if let i = x.items.firstIndex(where: { $0.id == was?.local }) { if let new = c.item { x.items[i].filename = VaultItem.received(new, blobID: UUID(), digest: Data(), size: 0, expiresAt: nil).filename }; print = x.items[i].print }
                    else if var v = fetched[t] { v.albumID = x.shared![n].album; x.items.append(v); local = v.id; print = v.print } else { continue }
                case .record:
                    guard let r = c.record else { continue }; var v = PrivateRecord.received(r); v.vault = id
                    // Taken out of the shared vault here, but not sent yet: it stays ours, and step 2 tells the others.
                    if let w = was, !w.gone, let mine = x.records.first(where: { $0.id == w.local }), mine.vault != id { x.shared![n].seen[t] = .init(counter: c.counter, digest: l.digest, local: w.local, print: mine.print, mine: false); continue }
                    // Two people changed it at once. Theirs wins, and what was typed here is kept beside it.
                    if let w = was, !w.gone, var ours = x.records.first(where: { $0.id == w.local }), ours.print != w.print, ours.print != v.print { ours.id = UUID(); ours.vault = nil; ours.passkeys = nil; ours.title = (ours.title + " (my version)").plain(200); x.records.append(ours) }
                    if let i = x.records.firstIndex(where: { $0.id == was?.local }) { v.id = x.records[i].id; v.favorite = x.records[i].favorite; v.passkeys = x.records[i].passkeys; v.autofill = x.records[i].autofill; v.archived = x.records[i].archived; let old = x.records[i]; for f in v.fields.indices { if let o = old.fields.first(where: { $0.label == v.fields[f].label }) { v.fields[f].id = o.id } }; x.records[i] = v.remembering(old) } else { x.records.append(v) }
                    local = v.id; print = v.print
                case .gone where was?.gone == true: break // already gone here. What was put back since is a new thing, and stays
                case .gone:
                    // Never erased by someone else's hand: files go to this phone's trash, records to its archive.
                    if let i = x.items.firstIndex(where: { $0.id == local }) { x.items[i].albumID = nil; if x.items[i].trashedAt == nil { x.items[i].trashedAt = .now } }
                    if let i = x.records.firstIndex(where: { $0.id == local }) { x.records[i].vault = nil; if x.records[i].trashedAt == nil { x.records[i].archived = true } }
                }
                x.shared![n].seen[t] = .init(counter: c.counter, digest: l.digest, local: local, print: print, mine: l.author == mine, gone: c.kind == .gone, blob: c.blob)
            }
            x.shared![n].number = s.list.number; x.shared![n].head = s.head; x.shared![n].members = s.list.members; x.shared![n].role = role; x.shared![n].name = s.list.name.plain(60)
        }

        // 2. Send what changed here. The plan is saved first, so an interruption repeats a step rather than doubling it.
        guard role != .viewer else { try change(id) { $0.lastSync = .now }; return }
        try update { x in
            guard let n = x.shared?.firstIndex(where: { $0.id == id }) else { return }
            let album = x.shared![n].album, taken = Set(x.shared![n].seen.values.filter { !$0.gone }.map(\.local)) // something taken out and put back is shared again, as new
            for i in x.items where i.albumID == album && i.trashedAt == nil && !i.isRestricted && !taken.contains(i.id) { x.shared![n].seen[UUID()] = .init(counter: 1, digest: nil, local: i.id, print: i.print, mine: true) }
            for r in x.records where r.vault == id && !taken.contains(r.id) { x.shared![n].seen[UUID()] = .init(counter: 1, digest: nil, local: r.id, print: r.print, mine: true) }
            for (t, v) in x.shared![n].seen where !v.gone {
                var v = v
                if let i = x.items.first(where: { $0.id == v.local }) { if i.trashedAt != nil || i.albumID != album { v.gone = true } else if i.print == v.print { continue } else { v.print = i.print } }
                else if let r = x.records.first(where: { $0.id == v.local }) { if r.vault != id { v.gone = true } else if r.print == v.print { continue } else { v.print = r.print } }
                else { continue } // missing here is not the same as deleted, so others keep theirs
                v.counter += 1; v.digest = nil; v.mine = true; x.shared![n].seen[t] = v
            }
        }
        guard let l = shared(id) else { return }
        let work = try Self.privateFolder(); defer { try? FileManager.default.removeItem(at: work) }
        var kept: PlaceKept?
        for (t, v) in l.seen where v.mine && SharedVault.unsent(v.counter, v.digest, s.latest[t]) {
            guard !stop.isOn, !isClosed else { throw VaultError.closed }
            let below = s.latest[t]?.change.counter ?? 0, counter = v.counter <= below + SharedVault.maxStep ? v.counter : below + 1
            let item = item(v.local), record = index.records.first { $0.id == v.local }
            // Something in a PIN album that's shut can't be read to send. It waits until the album is next open.
            if let a = item?.sealed, !v.gone, item?.box != nil || files.ring[a] == nil { continue }
            guard v.gone || item != nil || record != nil else { continue }
            // Where it was taken never goes in. Something it can't be taken out of is held back, and the rest still goes.
            var clean: (reader: BlobReader, digest: Data)?
            if let item, !v.gone, try await inFolder(l, { base in v.blob.map { !FileManager.default.fileExists(atPath: SharedVault.blob(base, $0.id).path) } ?? true }) {
                do { clean = try await withoutPlace(item, in: work) } catch var e as PlaceKept { e.shared = true; kept = e; continue }
            }
            let bare = clean
            let (digest, blob) = try await inFolder(l) { base -> (Data, SharedVault.Change.Blob?) in
                var c = SharedVault.Change(target: t, counter: counter, kind: v.gone ? .gone : item != nil ? .item : .record), old = v.blob
                if v.gone { if let o = old { try? FileManager.default.removeItem(at: SharedVault.blob(base, o.id)) }; old = nil }
                else if let item {
                    if old == nil || !FileManager.default.fileExists(atPath: SharedVault.blob(base, old!.id).path) {
                        let b = SharedVault.Change.Blob(id: UUID(), key: SymmetricKey(size: .bits256).bytes, digest: try bare?.digest ?? files.reader(item.blobID).digest()), part = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString); defer { try? FileManager.default.removeItem(at: part) }
                        try BlobCipher.encryptReader(bare?.reader ?? files.reader(item.blobID), to: part, id: b.id, key: SymmetricKey(data: b.key))
                        try FileManager.default.createDirectory(at: base.appending(path: "files"), withIntermediateDirectories: true)
                        try BackupService.coordinated(SharedVault.blob(base, b.id), write: true) { try FileManager.default.copyItem(at: part, to: $0) }; old = b
                    }
                    var i = item.forSharing(); if item.originalBlobID != nil { i.type = "public.heic"; i.filename = (i.filename as NSString).deletingPathExtension + ".heic" }
                    if let b = old { i.digest = b.digest }; c.item = i; c.blob = old
                } else { c.record = record!.forSharing() }
                return (try SharedVault.write(c, base, s, me: me), old)
            }
            try change(id) { $0.seen[t]?.counter = counter; $0.seen[t]?.digest = digest; $0.seen[t]?.blob = blob }
        }
        try change(id) { $0.lastSync = .now }
        if let kept { throw kept }
    }
}
