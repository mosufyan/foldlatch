import AuthenticationServices
import CoreGraphics
import Synchronization
import CryptoKit
import Foundation
import Observation
import UniformTypeIdentifiers

struct ImportProgress: Equatable { var done = 0, total = 0, failed: [String] = [] }

/// One opened vault. The index lives in memory only while it is unlocked.
@MainActor @Observable
final class VaultStore {
    static let trashDays = 30
    let session: VaultSession
    let files: VaultFiles
    private(set) var index: VaultIndex
    private(set) var isClosed = false
    /// The screen is locked but work already under way is being finished.
    private(set) var isClosing = false
    @ObservationIgnored private var work = 0
    @ObservationIgnored var syncing: Set<UUID> = []
    /// Tells long jobs that can be repeated, such as a backup, to stop at the next file.
    let stop = StopFlag()
    @ObservationIgnored private var rotate = true
    /// True if the newest index was unreadable and the one before it was used.
    let openedFromPrevious: Bool
    var progress: ImportProgress?
    var openedAlbums: Set<UUID> = []
    /// The keys of PIN albums that are open, kept only in memory.
    @ObservationIgnored var albumSecrets: [UUID: AlbumSeal.Keys] = [:]
    /// While set, files waiting to go under an album's key are collected here and moved off the main thread.
    @ObservationIgnored var held: [AlbumSeal.Shift]?
    /// Above zero while files are being moved under or out of an album's key. A backup taken meanwhile doesn't count them as done.
    @ObservationIgnored var rekeyingNow = 0
    /// Goes up whenever files begin to change key, so work prepared before then isn't trusted afterwards.
    @ObservationIgnored var rekeyStamp = 0
    /// Set only while a change prepared off the main thread is being saved.
    @ObservationIgnored var ready: AlbumSeal.Ready?
    @ObservationIgnored var rekeyMark: UUID?
    /// A long move into or out of a PIN album, shown at the top of the screen.
    var rekeyProgress: ImportProgress?
    #if DEBUG
    /// Lets a test act in the middle of a move: once files have left an album's key but that isn't saved, or once it is saved but no
    /// file has gone under the next key.
    enum Midway { case left, saved }
    @ObservationIgnored var midway: ((Midway) -> Void)?
    #endif
    /// Records whose passwords were found in a leak. Kept only while the vault is open.
    var leaked: Set<UUID> = []
    @ObservationIgnored let thumbnails = NSCache<NSUUID, CGImageBox>()

    init(root: URL, session: VaultSession, identity: Identity? = nil) throws {
        self.session = session; files = try VaultFiles(root: root, session: session)
        if let (i, old) = try files.load() { index = i; openedFromPrevious = old; if old { index.needsRescue = true; rotate = false } }
        else { index = VaultIndex(identity: try identity ?? Identity()); openedFromPrevious = false; try files.save(index) }
        thumbnails.countLimit = 600
        loadRetired()
        purge()
        if index.needsRescue != true { sweep() }
    }

    // MARK: Saving

    /// Applies a change and saves it. If saving fails, memory goes back to what is on disk.
    func update(_ change: (inout VaultIndex) throws -> Void) throws {
        guard !isClosed else { throw VaultError.closed }
        var next = index; try change(&next); let late = settle(&next); try files.save(next, rotate: rotate); rotate = true
        // Saved once more before any file goes under a key, so the spare copy of the index knows that key too.
        if !late.isEmpty { try files.save(next) }
        let fill = next.autofill != nil && (next.records != index.records || next.autofill != index.autofill || next.suggest != index.suggest || next.fillCards != index.fillCards)
        // Only the main vault sets reminders, so opening the decoy never changes them.
        let dates = session.isPrimary && (next.remind != index.remind || (next.remind == true && Self.dated(next.records) != Self.dated(index.records))); index = next
        if fill { try? refreshAutoFill() }
        if dates { let r = next.records, on = next.remind == true; Task { await ExpiryReminders.schedule(r, on: on) } }
        if held != nil { held! += late } else { for s in late { _ = files.shift(s.file, from: s.from, to: s.to) } }
    }
    nonisolated static func dated(_ r: [PrivateRecord]) -> [UUID: Date] { Dictionary(r.compactMap { x in x.isActive ? x.expires.map { (x.id, $0) } : nil }, uniquingKeysWith: { a, _ in a }) }
    private func refreshAutoFill() throws { if let k = index.autofill, session.isPrimary { try AutoFillBox.write(Self.logins(index.records), k); try AutoFillBox.writeCards(index.fillCards == true ? Self.cards(index.records) : [], k); suggest() } }
    /// Cards the owner hasn't hidden from AutoFill, and that have a number. Archived and deleted cards stay out.
    nonisolated static func cards(_ records: [PrivateRecord]) -> [AutoFillBox.Card] {
        records.compactMap { r in
            guard r.kind == .card, r.isActive, r.autofill != false, r.value("Number").filter(\.isNumber).count >= 12 else { return nil }
            return .init(id: r.id, title: r.title.isEmpty ? "Card" : r.title, name: r.value("Name on card"), number: r.value("Number"), expires: r.value("Expires"), code: r.value("Security code"))
        }
    }
    func setFillCards(_ on: Bool) throws { try update { x in if session.isPrimary { x.fillCards = on ? true : nil } else { var s = x.shown ?? [:]; s["cards"] = on; x.shown = s } } }
    nonisolated static func logins(_ records: [PrivateRecord]) -> [AutoFillBox.Login] {
        records.compactMap { r in
            let hosts = r.fields.filter { $0.style == .url }.compactMap { AutoFillBox.host($0.value) }, code = r.fields.first { $0.style == .code && !$0.value.isEmpty }?.value
            guard r.kind == .login, r.isActive, r.autofill != false, !r.value("Password").isEmpty || code != nil || r.passkeys?.isEmpty == false else { return nil }
            return .init(id: r.id, title: r.title.isEmpty ? hosts.first ?? "Login" : r.title, hosts: hosts, username: r.value("Username"), password: r.value("Password"), code: code, passkeys: r.passkeys)
        }
    }
    func setAutoFill(_ on: Bool) throws {
        guard !on || !index.mustWait else { throw VaultError.mustWait }
        guard session.isPrimary else { try update { var s = $0.shown ?? [:]; s["autofill"] = on; $0.shown = s }; return }
        guard on else { try absorbSaved(); AutoFillBox.disable(); try update { $0.autofill = nil; $0.suggest = nil; $0.fillCards = nil }; suggest(); return }
        let k = Data.random(32)
        do { try AutoFillBox.enable(k, inbox: index.identity.agreement().publicKey.rawRepresentation); try AutoFillBox.write(Self.logins(index.records), k); try AutoFillBox.writeCards(index.fillCards == true ? Self.cards(index.records) : [], k); try update { $0.autofill = k } } catch { AutoFillBox.disable(); throw error }
    }
    func rebaseSlow() { var s = index.slow; s?.rebase(); if s != index.slow { try? update { $0.slow = s } } }
    func setSuggest(_ on: Bool) throws { try update { x in if session.isPrimary { x.suggest = on ? true : nil } else { var s = x.shown ?? [:]; s["suggest"] = on; x.shown = s } } }
    /// Off unless asked for, because iOS then holds the sites and usernames, though never a password.
    private func suggest() {
        guard session.isPrimary else { return }
        let list: [any ASCredentialIdentity] = index.suggest == true && index.autofill != nil ? Self.logins(index.records).flatMap { l in (l.passkeys ?? []).map { ASPasskeyCredentialIdentity(relyingPartyIdentifier: $0.site, userName: $0.user, credentialID: $0.id, userHandle: $0.handle, recordIdentifier: l.id.uuidString) } + l.hosts.flatMap { h -> [any ASCredentialIdentity] in
            let site = ASCredentialServiceIdentifier(identifier: h, type: .domain)
            return (l.password.isEmpty ? [] : [ASPasswordCredentialIdentity(serviceIdentifier: site, user: l.username, recordIdentifier: l.id.uuidString)]) + (l.code == nil ? [] : [ASOneTimeCodeCredentialIdentity(serviceIdentifier: site, label: l.username.isEmpty ? l.title : l.username, recordIdentifier: l.id.uuidString)])
        } } : []
        Task { if list.isEmpty { try? await ASCredentialIdentityStore.shared.removeAllCredentialIdentities() } else { try? await ASCredentialIdentityStore.shared.replaceCredentialIdentities(list) } }
    }
    /// Keychain entries outlive a deleted app. A new vault must never send passwords to an old one's key.
    nonisolated static func forgetAutoFill() { AutoFillBox.disable(); Task { try? await ASCredentialIdentityStore.shared.removeAllCredentialIdentities() } }
    nonisolated static let suggested = "Suggested while signing up. Check that the site accepted it."
    /// Brings in logins saved from Safari and other apps while the vault was shut. Each is deleted only after the vault holds it.
    @discardableResult func absorbSaved() throws -> Int {
        guard session.isPrimary, index.autofill != nil else { return 0 }
        let found = try AutoFillBox.saved(index.identity.agreement()); guard !found.isEmpty else { return 0 }
        let next = Self.merging(index.records, found.map(\.1)); let n = next.filter { r in index.records.first { $0.id == r.id } != r }.count
        if n > 0 { try update { $0.records = next } }
        for (u, _) in found { try? FileManager.default.removeItem(at: u) }
        return n
    }
    /// Never overwrites a login unless its owner chose Update, and then the old password stays in the login's history.
    nonisolated static func merging(_ records: [PrivateRecord], _ saved: [AutoFillBox.Saved]) -> [PrivateRecord] {
        var out = records
        // A login in Recently Deleted is left alone: what was saved since is a new one.
        func at(_ r: PrivateRecord, _ s: AutoFillBox.Saved) -> Bool { r.kind == .login && r.trashedAt == nil && r.fields.contains { $0.style == .url && AutoFillBox.host($0.value) == s.host } }
        let done = Set(saved.filter { !$0.pending }.map { [$0.session, $0.host, $0.password] })
        for s in saved.sorted(by: { $0.date < $1.date }) where !(s.pending && done.contains([s.session, s.host, s.password])) {
            if let k = s.passkey {
                // A passkey joins the login it was made for. Making another for the same account replaces the first, as it does on the site.
                guard !out.contains(where: { $0.passkeys?.contains { $0.id == k.id } == true }) else { continue }
                if let i = out.firstIndex(where: { $0.id == s.updates && $0.trashedAt == nil }) ?? out.firstIndex(where: { $0.vault == nil && $0.archived != true && at($0, s) && !k.user.isEmpty && $0.value("Username").caseInsensitiveCompare(k.user) == .orderedSame }) { out[i].keepPasswordDate(); out[i].passkeys = (out[i].passkeys ?? []).filter { !($0.site == k.site && $0.handle == k.handle) } + [k]; out[i].updatedAt = s.date }
                else { var r = PrivateRecord.blank(.login); r.id = s.id; r.updatedAt = s.date; r.title = k.site; r.set("Website", "https://" + k.site); r.set("Username", k.user.plain(200)); r.passkeys = [k]; out.append(r) }
                continue
            }
            if let u = s.updates, let i = out.firstIndex(where: { $0.id == u && at($0, s) }) { var r = out[i]; r.set("Password", s.password); r.updatedAt = s.date; out[i] = r.remembering(out[i], now: s.date); continue }
            // The same password again: a repeat, or the sign-up that a suggested password was waiting for.
            if let i = out.firstIndex(where: { at($0, s) && $0.value("Password") == s.password && ($0.value("Username") == s.username || $0.value("Username").isEmpty || s.username.isEmpty) }) {
                if out[i].value("Username").isEmpty, !s.username.isEmpty { out[i].keepPasswordDate(); out[i].set("Username", s.username); if out[i].value("Notes") == suggested { out[i].set("Notes", "") } }; continue
            }
            guard !out.contains(where: { $0.id == s.id }) else { continue }
            var r = PrivateRecord.blank(.login); r.id = s.id; r.updatedAt = s.date; r.title = (s.title ?? "").plain(80); if r.title.isEmpty { r.title = s.host }
            r.set("Website", "https://" + s.host); r.set("Username", s.username.plain(200)); r.set("Password", s.password); r.passwordChanged = s.date
            if s.pending { r.set("Notes", suggested) }
            out.append(r)
        }
        return out
    }
    /// Keeps the vault from closing under an import or capture that has already begun.
    func beginWork() { work += 1 }
    func endWork() { work -= 1; if work == 0, isClosing { close() } }
    /// Closes now if idle, otherwise as soon as current work is saved.
    func finishAndClose() { isClosing = true; stop.isOn = true; openedAlbums = []; albumSecrets = [:]; files.ring.clear(); thumbnails.removeAllObjects(); if work == 0 { close() } }
    /// The owner came back while the last save was still running.
    func reopen() { guard !isClosed else { return }; isClosing = false; stop.isOn = false; loadRetired() }
    func close() { isClosing = true; stop.isOn = true; isClosed = true; openedAlbums = []; albumSecrets = [:]; files.ring.clear(); thumbnails.removeAllObjects() }

    private func edit(_ ids: Set<UUID>, _ change: (inout VaultItem) -> Void) throws {
        try update { x in for i in x.items.indices where ids.contains(x.items[i].id) { change(&x.items[i]) } }
    }

    // MARK: Reading

    /// Items in an album whose PIN hasn't been entered never appear elsewhere in the vault.
    func isVisible(_ i: VaultItem) -> Bool {
        guard let a = i.albumID, let album = album(a), album.lock != nil else { return true }
        return openedAlbums.contains(a)
    }
    var live: [VaultItem] { index.items.filter { $0.trashedAt == nil } }
    var visible: [VaultItem] { live.filter(isVisible).sorted { $0.createdAt > $1.createdAt } }
    var trash: [VaultItem] { index.items.filter { $0.trashedAt != nil && isVisible($0) }.sorted { $0.trashedAt! > $1.trashedAt! } }
    func items(in album: UUID) -> [VaultItem] { live.filter { $0.albumID == album }.sorted { $0.createdAt > $1.createdAt } }
    /// Once: photos added before dates were read this carefully get the date in their own file, so they sort where they were taken.
    func redate() async {
        guard index.redated != true, !isClosed else { return }
        let suspect = index.items.filter { $0.kind == .photo && abs($0.createdAt.timeIntervalSince($0.addedAt)) < 120 && $0.byteCount < 80_000_000 }
        var found: [UUID: Date] = [:]
        for i in suspect { guard !isClosed else { return }; if let d = try? await data(i), let t = await Task.detached(priority: .background, operation: { MediaTools.taken(in: d) }).value { found[i.id] = t } }
        try? update { x in for n in x.items.indices { if let t = found[x.items[n].id] { x.items[n].createdAt = t } }; x.redated = true }
    }
    /// Once: reads where older photos were taken, in memory, inside the vault, for the map.
    func locate() async {
        guard index.placed != true, !isClosed else { return }
        let missing = index.items.filter { $0.kind == .photo && $0.place == nil && $0.byteCount < 80_000_000 }
        var found: [UUID: [Double]] = [:]
        for i in missing { guard !isClosed else { return }; if let d = try? await data(i), let p = await Task.detached(priority: .background, operation: { MediaTools.place(in: d) }).value { found[i.id] = p } }
        try? update { x in for n in x.items.indices { if let p = found[x.items[n].id] { x.items[n].place = p } }; x.placed = true }
    }
    /// How a year, month or collection is shown. Colour unless someone chose otherwise.
    func coverStyle(_ key: String) -> CoverStyle { index.covers?[key] ?? .colour }
    /// The photos on a card's front: none for colour, one picked automatically, or the chosen ones still among the items.
    func coverPhotos(_ key: String, in items: [VaultItem]) -> [VaultItem] {
        switch coverStyle(key) {
        case .colour: return []
        case .automatic: return (items.first { $0.favorite && $0.kind != .document } ?? items.first { $0.kind == .photo } ?? items.first { $0.kind != .document }).map { [$0] } ?? []
        case .photos(let ids): let shown = ids.compactMap { id in items.first { $0.id == id } }; return shown.isEmpty ? coverPhotos(key, automaticIn: items) : shown
        }
    }
    private func coverPhotos(_ key: String, automaticIn items: [VaultItem]) -> [VaultItem] { (items.first { $0.kind == .photo } ?? items.first { $0.kind != .document }).map { [$0] } ?? [] }
    func setCover(_ key: String, _ style: CoverStyle) throws {
        try update { x in
            var c = x.covers ?? [:]; c[key] = style == .colour ? nil : style; x.covers = c.isEmpty ? nil : c
            // A choice made here replaces a cover picked the old way, in the album's editor.
            if key.hasPrefix("album:"), let id = UUID(uuidString: String(key.dropFirst(6))), let k = x.albums.firstIndex(where: { $0.id == id }) { x.albums[k].coverID = nil }
        }
    }
    static func coverKey(_ a: Album) -> String { "album:\(a.id.uuidString)" }
    /// An album's front: painted colour unless a cover was chosen. A cover picked before covers had styles still shows.
    func albumCover(_ a: Album) -> [VaultItem] {
        let all = items(in: a.id), key = Self.coverKey(a)
        if index.covers?[key] == nil, let old = all.first(where: { $0.id == a.coverID }) { return [old] }
        return coverPhotos(key, in: all)
    }
    func item(_ id: UUID) -> VaultItem? { index.items.first { $0.id == id } }
    func album(_ id: UUID) -> Album? { index.albums.first { $0.id == id } }
    var storedBytes: Int { index.items.reduce(0) { $0 + $1.byteCount } }

    func search(_ query: String) -> [VaultItem] {
        let words = query.lowercased().split(separator: " ")
        guard !words.isEmpty else { return [] }
        return visible.filter { i in
            let hay = ([i.filename, i.text ?? "", i.note ?? "", i.albumID.flatMap(album)?.name ?? "", i.kind.rawValue, i.createdAt.formatted(.dateTime.month(.wide).year())] + i.labels).joined(separator: " ").lowercased()
            return words.allSatisfy { hay.contains($0) }
        }
    }

    func duplicates() -> [[VaultItem]] { Self.duplicates(in: visible) }
    /// Exact copies share a digest; near copies have hashes within a few bits. Every item is compared with the rest, so a large library
    /// is looked through off the main thread.
    nonisolated static func duplicates(in items: [VaultItem]) -> [[VaultItem]] {
        var left = items.sorted { $0.addedAt < $1.addedAt }, groups: [[VaultItem]] = []
        while let first = left.first {
            left.removeFirst()
            let same = left.filter { o in
                o.digest == first.digest || (o.kind == .photo && first.kind == .photo && zipHash(o, first))
            }
            if !same.isEmpty { groups.append([first] + same); let ids = Set(same.map(\.id)); left.removeAll { ids.contains($0.id) } }
        }
        return groups
    }
    private nonisolated static func zipHash(_ a: VaultItem, _ b: VaultItem) -> Bool {
        // Flat images hash to all zeros or ones and would all look alike.
        guard let x = a.visualHash, let y = b.visualHash, x != 0, x != .max else { return false }
        return (x ^ y).nonzeroBitCount <= 4
    }

    func data(_ item: VaultItem) async throws -> Data {
        let files = files, id = item.blobID
        return try await Task.detached(priority: .userInitiated) { try files.reader(id).readAll() }.value
    }
    func thumbnail(_ item: VaultItem) async -> CGImage? {
        guard let id = item.thumbID else { return nil }
        if let hit = thumbnails.object(forKey: id as NSUUID) { return hit.image }
        let files = files
        let image = await MediaTools.work { (try? files.reader(id).readAll()).flatMap { MediaTools.downsample($0, max: 480) } }
        if let image, !isClosed, isVisible(item) { thumbnails.setObject(CGImageBox(image), forKey: id as NSUUID) }
        return image
    }

    // MARK: Importing

    struct Incoming: Sendable { let url: URL, name: String, type: UTType; var deleteAfter = true
        /// The moving half of a Live Photo.
        var motion: URL?
        /// A Live Photo whose moving half couldn't be read, so its original must stay in Photos.
        var stillOnly = false
        /// When Photos says it was taken. Used before what the file itself says, as Photos sorts by it.
        var takenAt: Date?
        /// Where Photos says it was taken, used when the file itself doesn't say.
        var place: [Double]?
    }

    @discardableResult
    func add(_ incoming: Incoming, to album: UUID? = nil) async throws -> VaultItem {
        defer { if incoming.deleteAfter { try? FileManager.default.removeItem(at: incoming.url); incoming.motion.map { try? FileManager.default.removeItem(at: $0) } } }
        guard !isClosed else { throw VaultError.closed }
        beginWork(); defer { endWork() }
        let files = files, kind = MediaTools.kind(of: incoming.type)
        let item = try await Task.detached(priority: .userInitiated) { () -> VaultItem in
            let size = try incoming.url.fileSize()
            let info = await MediaTools.inspect(incoming.url, kind: kind, type: incoming.type)
            let (blob, digest) = try files.store(file: incoming.url); var film: UUID?
            do {
                // Read back and compare before anyone is offered the chance to delete the original.
                guard try files.reader(blob).digest() == digest else { throw VaultError.damaged }
                let thumb = try info.thumbnail.map { try files.store(data: $0).0 }
                var motion: VaultItem.Motion?
                if let m = incoming.motion { let (id, d) = try files.store(file: m); film = id; guard try files.reader(id).digest() == d else { throw VaultError.damaged }; motion = .init(id: id, digest: d, size: try m.fileSize()) }
                var made = VaultItem(kind: kind, filename: incoming.name, type: incoming.type.identifier, byteCount: size, width: info.width, height: info.height, duration: info.duration,
                                 createdAt: incoming.takenAt ?? info.createdAt ?? (try? incoming.url.resourceValues(forKeys: [.creationDateKey]).creationDate).flatMap { $0 < .now.addingTimeInterval(-120) ? $0 : nil } ?? .now, albumID: album, blobID: blob, thumbID: thumb, digest: digest, visualHash: info.visualHash, labels: info.labels, text: info.text)
                made.motion = motion; made.place = info.place ?? incoming.place; return made
            } catch { files.remove(blob); film.map(files.remove); throw error }
        }.value
        do { try update { $0.items.append(item) } } catch { item.files.forEach(files.remove); throw error }
        return item
    }

    /// Saves a picture made inside the app. It goes from memory into the vault, never through a readable file.
    /// With `replacing`, the new picture takes the old one's place and the old one waits in the trash.
    @discardableResult
    func add(picture d: Data, name: String, type: UTType, from old: VaultItem? = nil, replacing: Bool = false, to album: UUID? = nil) async throws -> VaultItem {
        guard !isClosed else { throw VaultError.closed }; guard old?.isRestricted != true else { throw VaultError.unsupported }
        beginWork(); defer { endWork() }; let files = files, info = await MediaTools.inspect(photo: d)
        guard info.width != nil else { throw VaultError.unsupported }
        let (blob, digest, thumb) = try await Task.detached(priority: .userInitiated) { () -> (UUID, Data, UUID?) in
            let (blob, digest) = try files.store(data: d)
            do { guard try files.reader(blob).digest() == digest else { throw VaultError.damaged }; return (blob, digest, try info.thumbnail.map { try files.store(data: $0).0 }) } catch { files.remove(blob); throw error }
        }.value
        var i = VaultItem(kind: .photo, filename: name, type: type.identifier, byteCount: d.count, width: info.width, height: info.height, createdAt: old?.createdAt ?? .now, albumID: old?.albumID ?? album, blobID: blob, thumbID: thumb, digest: digest, visualHash: info.visualHash, labels: info.labels, text: info.text)
        i.expiresAt = old?.expiresAt; if replacing { i.favorite = old?.favorite ?? false; i.note = old?.note }
        do { try update { x in x.items.append(i); if replacing, let k = x.items.firstIndex(where: { $0.id == old?.id }) { x.items[k].trashedAt = .now } } } catch { files.remove(blob); thumb.map(files.remove); throw error }
        return i
    }

    /// Gives an edited copy its original's date and place in the vault.
    /// Something made from several items stays behind the same album PIN, and goes when the first of them would.
    func shelter(_ made: VaultItem, for used: [VaultItem]) throws {
        let now = used.compactMap { item($0.id) }, album = now.compactMap(\.albumID).first { self.album($0)?.lock != nil }, end = now.compactMap(\.expiresAt).min()
        guard album != nil || end != nil else { return }
        try update { x in guard let i = x.items.firstIndex(where: { $0.id == made.id }) else { return }; if let album { x.items[i].albumID = album }; if let end { x.items[i].expiresAt = end } }
    }
    func inherit(_ new: UUID, from old: VaultItem, replacing: Bool) throws {
        try update { x in
            guard let k = x.items.firstIndex(where: { $0.id == new }) else { return }; x.items[k].createdAt = old.createdAt; x.items[k].expiresAt = old.expiresAt
            if replacing { x.items[k].favorite = old.favorite; x.items[k].note = old.note; if let o = x.items.firstIndex(where: { $0.id == old.id }) { x.items[o].trashedAt = .now } }
        }
    }

    /// After a damaged index, lists files the older index didn't know about, so nothing imported is lost.
    func rescue() async throws -> Int {
        guard index.needsRescue == true else { return 0 }
        // Listed before anything else can run, so a file being imported right now isn't mistaken for a lost one.
        func known(_ x: VaultIndex) -> Set<UUID> { Set(x.items.flatMap(\.files) + x.heldFiles) }
        let files = files, stop = stop, mine = known(index), unknown = files.storedIDs().compactMap(UUID.init(uuidString:)).filter { !mine.contains($0) }
        let (found, unreadable) = await MediaTools.work { () -> ([VaultItem], Int) in
            var out: [VaultItem] = [], unreadable = 0
            for id in unknown where !stop.isOn {
                guard let r = try? files.reader(id), let digest = try? r.digest(), let head = try? r.read(offset: 0, count: 16) else { unreadable += 1; continue }
                var kind = ItemKind.document, type = UTType.data, thumb: UUID?
                if head.dropFirst(4).prefix(4) == Data("ftyp".utf8), !head.dropFirst(8).starts(with: Data("hei".utf8)), !head.dropFirst(8).starts(with: Data("mif".utf8)) { kind = .video; type = .mpeg4Movie }
                else if head.starts(with: Data("%PDF".utf8)) { type = .pdf }
                else if r.length < 200 << 20, let d = try? r.readAll(), let img = MediaTools.downsample(d, max: 1000) {
                    type = MediaTools.imageType(d) ?? .image
                    if max(img.width, img.height) <= 480, type == .heic { continue } // a thumbnail this app made
                    kind = .photo
                    thumb = MediaTools.resize(img, max: 480).flatMap { MediaTools.encode($0, quality: 0.7) }.flatMap { try? files.store(data: $0).0 }
                }
                out.append(VaultItem(kind: kind, filename: "Recovered \(out.count + 1).\(type.preferredFilenameExtension ?? "data")", type: type.identifier, byteCount: r.length, createdAt: .now, blobID: id, thumbID: thumb, digest: digest))
            }
            return (out, unreadable)
        }
        guard !stop.isOn, !isClosed else { return 0 } // tried again at the next unlock
        var added = 0
        // While anything is unreadable the flag stays, which stops the sweep from deleting it.
        try update { let now = known($0), new = found.filter { !now.contains($0.blobID) }; added = new.count; $0.items += new; if unreadable == 0 { $0.needsRescue = nil } }
        return added
    }

    // MARK: Changing items

    func setFavorite(_ ids: Set<UUID>, _ on: Bool) throws { try edit(ids) { $0.favorite = on } }
    func setNote(_ id: UUID, _ note: String) throws { try edit([id]) { $0.note = note.isEmpty ? nil : note } }
    func rename(_ id: UUID, _ name: String) throws { try edit([id]) { $0.filename = name } }
    func move(_ ids: Set<UUID>, to album: UUID?) throws { try edit(ids) { $0.albumID = album } }
    func moveToTrash(_ ids: Set<UUID>) throws { try edit(ids) { $0.trashedAt = .now } }
    func restore(_ ids: Set<UUID>) throws { try edit(ids) { $0.trashedAt = nil } }

    func deleteForever(_ ids: Set<UUID>) throws {
        let gone = index.items.filter { ids.contains($0.id) }
        try update { x in x.items.removeAll { ids.contains($0.id) }; x.activity = VaultEvent.adding(.deleted, .inflect("^[\(gone.count) item](inflect: true)"), to: x.activity ?? []) }
        for i in gone { i.files.forEach(files.remove) }
    }
    /// Clears trash past its 30 days and received shares past their end date.
    func purge(now: Date = .now) {
        let cutoff = now.addingTimeInterval(-Double(Self.trashDays) * 86_400)
        let ids = index.items.filter { ($0.trashedAt.map { $0 < cutoff } ?? false) || ($0.expiresAt.map { $0 <= now } ?? false) }.map(\.id)
        if !ids.isEmpty { try? deleteForever(Set(ids)) }
        try? deleteRecordsForever(Set(index.records.filter { $0.trashedAt.map { $0 < cutoff } ?? false }.map(\.id)))
    }
    /// Removes files left behind by an interrupted import.
    private func sweep() {
        let used = Set((index.items.flatMap(\.files) + index.heldFiles).map(\.uuidString))
        for name in files.storedIDs() where !used.contains(name) { try? FileManager.default.removeItem(at: files.directory.appending(path: "blobs/\(name)")) }
    }

    func setExpiry(_ ids: Set<UUID>, _ date: Date?) throws { try edit(ids.filter { item($0)?.isRestricted == false }.asSet) { $0.expiresAt = date } }
    func save(_ record: PrivateRecord) throws {
        var r = record; r.updatedAt = .now; if let old = index.records.first(where: { $0.id == r.id }) { r = r.remembering(old) } else if r.passwordChanged == nil, r.mainPassword != nil { r.passwordChanged = .now }
        try update { x in if let i = x.records.firstIndex(where: { $0.id == r.id }) { x.records[i] = r } else { x.records.append(r) } }
    }
    /// Every record in use or archived. Anything that shows, counts, fills in or sends records starts here, not from the index.
    var records: [PrivateRecord] { index.records.filter { $0.trashedAt == nil } }
    var trashedRecords: [PrivateRecord] { index.records.filter { $0.trashedAt != nil }.sorted { $0.trashedAt! > $1.trashedAt! } }
    /// Moves it to Recently Deleted, where it can be put back for 30 days. There it belongs to no shared vault.
    func deleteRecord(_ id: UUID) throws {
        try update { x in
            // A record shared with others is marked, so the next sync removes it for them too.
            for n in x.shared?.indices ?? 0..<0 { for (t, v) in x.shared![n].seen where v.local == id && !v.gone && x.shared![n].role != .viewer { x.shared![n].seen[t]!.gone = true; x.shared![n].seen[t]!.counter += 1; x.shared![n].seen[t]!.digest = nil; x.shared![n].seen[t]!.mine = true } }
            if let i = x.records.firstIndex(where: { $0.id == id }) { x.records[i].vault = nil; x.records[i].trashedAt = .now }
        }
    }
    func restoreRecords(_ ids: Set<UUID>) throws { try update { x in for i in x.records.indices where ids.contains(x.records[i].id) { x.records[i].trashedAt = nil } } }
    /// For good, with its earlier passwords and its passkeys. Only what is already in Recently Deleted.
    func deleteRecordsForever(_ ids: Set<UUID>) throws {
        let gone = Set(trashedRecords.map(\.id)).intersection(ids); guard !gone.isEmpty else { return }
        try update { x in
            x.records.removeAll { gone.contains($0.id) }; x.breached = x.breached?.filter { !gone.contains($0.key) }; if x.breached?.isEmpty == true { x.breached = nil }
            x.activity = VaultEvent.adding(.deleted, .inflect("^[\(gone.count) record](inflect: true)"), to: x.activity ?? [])
        }
        leaked.subtract(gone)
        // Saved once more, so the spare copy of the index no longer holds them either. A spare copy still needed for a rescue is left alone.
        if index.needsRescue != true { try? update { _ in } }
    }

    func edit(_ id: UUID, _ change: (inout PrivateRecord) -> Void) throws { try update { x in if let i = x.records.firstIndex(where: { $0.id == id }) { change(&x.records[i]) } } }
    /// Skips anything already here, so importing the same file twice does no harm.
    func add(_ new: [PrivateRecord]) throws -> Int {
        func mark(_ r: PrivateRecord) -> [String] { [r.kind.rawValue, r.title] + r.fields.filter { !$0.value.isEmpty }.map { $0.label + "\u{0}" + $0.value }.sorted() + (r.passkeys ?? []).map { $0.id.base64EncodedString() }.sorted() }
        var seen = Set(records.map(mark)); let fresh = new.filter { seen.insert(mark($0)).inserted }
        try update { $0.records += fresh }; return fresh.count
    }

    // MARK: Albums

    @discardableResult
    /// The album browser downloads go to: the one chosen last, or "From the web", made when first needed.
    func webAlbum() throws -> UUID {
        if let id = index.webAlbum, album(id) != nil { return id }
        let a = try createAlbum("From the web", tint: 3); try update { $0.webAlbum = a.id }; return a.id
    }
    func setWebAlbum(_ id: UUID) throws { guard album(id) != nil else { return }; try update { $0.webAlbum = id } }
    func createAlbum(_ name: String, tint: Int = 0) throws -> Album { let a = Album(name: name, tint: tint); try update { $0.albums.append(a) }; return a }
    func editAlbum(_ id: UUID, _ change: (inout Album) -> Void) throws { try update { x in if let i = x.albums.firstIndex(where: { $0.id == id }) { change(&x.albums[i]) } } }
    /// Items go to the trash, keeping them recoverable for 30 days.
    func deleteAlbum(_ id: UUID) throws {
        // A PIN album's files can only come back under the vault's key while the album is open.
        let locked = album(id)?.lock?.keys != nil
        guard !locked || files.ring[id] != nil else { throw VaultError.albumShut }
        let old = locked ? try retire(id) : nil
        var done = false; defer { if locked, done { keepRetired(id) } }
        try update { Self.trashAlbum(id, retiring: old, in: &$0) }
        done = true
    }
    static func trashAlbum(_ id: UUID, retiring old: RetiredKey?, in x: inout VaultIndex) {
        if let old { x.retired = (x.retired ?? []) + [old] }
        unfollow(id, in: &x)
        for i in x.items.indices where x.items[i].albumID == id { x.items[i].albumID = nil; if x.items[i].trashedAt == nil { x.items[i].trashedAt = .now } }
        x.albums.removeAll { $0.id == id }
    }
    /// Deleting the album here only stops following a shared vault. Nobody else loses anything.
    static func unfollow(_ id: UUID, in x: inout VaultIndex) {
        for s in x.shared ?? [] where s.album == id { for i in x.records.indices where x.records[i].vault == s.id { x.records[i].vault = nil } }
        x.shared?.removeAll { $0.album == id }
    }

    // MARK: Export and sharing

    /// `smaller` counts items whose full-size original couldn't be fetched from the backup folder.
    /// `films` holds the moving halves of Live Photos, only when asked for.
    struct Exported { var urls: [URL] = [], films: [URL] = [], smaller = 0 }
    /// Keeps the photo and lets its moving half go.
    func dropMotion(_ id: UUID) throws { guard let m = item(id)?.motion else { return }; try update { x in if let i = x.items.firstIndex(where: { $0.id == id }) { x.items[i].motion = nil } }; files.remove(m.id) }
    /// A name every disk accepts, cut between letters if it's too long.
    nonisolated static func fit(_ s: String, _ bytes: Int) -> String {
        var out = "", n = 0
        for c in s { n += String(c).decomposedStringWithCanonicalMapping.utf8.count; if n > bytes { break }; out.append(c) }
        return out
    }
    /// Writes decrypted copies one at a time, so thousands of items don't fill memory. Whatever stops it, the copies already made are
    /// in the activity record. With `noted` false, the caller records them.
    func export(_ items: [VaultItem], to folder: URL, moving: Bool = false, noted: Bool = true, step: (Int) -> Void = { _ in }) async throws -> Exported {
        guard !isClosed else { throw VaultError.closed }
        // If the vault locks, the file being written is finished and recorded before it closes.
        beginWork(); defer { endWork() }
        var made = 0; defer { if noted, made > 0 { note(.exported, .inflect("^[\(made) file](inflect: true)")) } }
        /// Part of a plain copy is never left lying about.
        func write(_ u: URL, _ body: @escaping @Sendable () throws -> Void) async throws { do { try await Task.detached(operation: body).value } catch { try? FileManager.default.removeItem(at: u); throw error } }
        var out = Exported(), names = Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
        for (n, i) in items.enumerated() where !i.isRestricted {
            guard !isClosing else { throw VaultError.closed }
            let safe = i.filename.replacingOccurrences(of: "/", with: "-"), base = Self.fit((safe as NSString).deletingPathExtension, 200), ext = Self.fit((safe as NSString).pathExtension, 20)
            func unique(_ base: String, _ ext: String) -> String {
                var name = ext.isEmpty ? base : "\(base).\(ext)", k = 2
                while names.contains(name) { name = ext.isEmpty ? "\(base) \(k)" : "\(base) \(k).\(ext)"; k += 1 }
                names.insert(name); return name
            }
            let name = safe.isEmpty || safe.hasPrefix(".") ? unique("Item", "") : unique(base, ext)
            var url = folder.appending(path: name); let files = files, blob = i.blobID
            if i.originalBlobID != nil {
                do { try await BackupService.exportOriginal(i, in: self, to: url) } catch {
                    try? FileManager.default.removeItem(at: url)
                    // The backup folder is out of reach, so say plainly that this is the smaller copy.
                    url = folder.appending(path: unique("\(base) (smaller copy)", "heic")); out.smaller += 1; let u = url
                    try await write(u) { _ = try files.reader(blob).copy(to: u) }
                }
            } else { let u = url; try await write(u) { _ = try files.reader(blob).copy(to: u) } }
            out.urls.append(url); made += 1
            if moving, let m = i.motion { let u = folder.appending(path: unique((url.lastPathComponent as NSString).deletingPathExtension, "mov")); try await write(u) { _ = try files.reader(m.id).copy(to: u) }; out.films.append(u) }
            step(n + 1)
        }
        return out
    }

    /// Where things were taken stays behind unless `place` says otherwise. If it can't be taken out of one of them, nothing is sent.
    func share(_ items: [VaultItem], to contact: ContactCard, expiresAt: Date?, place: Bool = false) async throws -> URL {
        let allowed = items.filter { !$0.isRestricted }
        guard !allowed.isEmpty else { throw VaultError.unsupported }
        let url = FileManager.default.temporaryDirectory.appending(path: "Private share \(UUID().uuidString.prefix(4)).foldlatch")
        let files = files, me = index.identity, name = index.displayName
        beginWork(); defer { endWork() }
        let work = try Self.privateFolder(); defer { try? FileManager.default.removeItem(at: work) }
        var clean: [UUID: (reader: BlobReader, digest: Data)] = [:]
        if !place { for i in allowed { guard !isClosing else { throw VaultError.closed }; clean[i.id] = try await withoutPlace(i, in: work) } }
        let sending = clean
        try await Task.detached {
            try SecureShare.write(items: allowed.map { i in
                var s = i; if i.originalBlobID != nil { s.type = UTType.heic.identifier; s.filename = (i.filename as NSString).deletingPathExtension + ".heic" }
                // The mark of the vault's own file would let someone check a guess at the place.
                if let c = sending[i.id] { s.digest = c.digest; s.byteCount = c.reader.length }
                return (s, try sending[i.id]?.reader ?? files.reader(i.blobID))
            }, place: place, from: me, name: name, to: contact, expiresAt: expiresAt, output: url)
        }.value
        return url
    }

    /// Seals a few words to one person, for example a recovery sheet.
    func share(text: String, name: String, to contact: ContactCard) async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "Private share \(UUID().uuidString.prefix(4)).foldlatch"), me = index.identity, from = index.displayName
        try await Task.detached {
            let id = UUID(), key = SymmetricKey(size: .bits256), blob = FileManager.default.temporaryDirectory.appending(path: id.uuidString); defer { try? FileManager.default.removeItem(at: blob) }
            let d = Data(text.utf8), digest = try BlobCipher.encrypt(d, to: blob, id: id, key: key)
            let item = VaultItem(kind: .document, filename: name, type: UTType.plainText.identifier, byteCount: d.count, createdAt: .now, blobID: id, digest: digest)
            try SecureShare.write(items: [(item, BlobReader(url: blob, id: id, key: key))], from: me, name: from, to: contact, expiresAt: nil, output: url)
        }.value
        return url
    }
    func isVerified(_ c: ContactCard) -> Bool { index.verified?.contains(c.id) ?? false }

    func receive(_ url: URL) async throws -> (count: Int, sender: ContactCard, known: Bool) {
        beginWork(); defer { endWork() }
        let files = files, identity = index.identity, me = try identity.card(name: "").id
        let (items, sender) = try await MediaTools.work { () -> ([VaultItem], ContactCard) in
            var items: [VaultItem] = [], sender: ContactCard?
            do {
                try SecureShare.read(url, identity: identity, me: me) { m, e, reader in
                    sender = m.sender
                    let (blob, digest) = try files.store(reader: reader)
                    var i = VaultItem.received(e.item, blobID: blob, digest: digest, size: reader.length, expiresAt: m.expiresAt)
                    items.append(i)
                    if i.kind == .photo, let img = MediaTools.downsample(try reader.readAll(), max: 480), let t = MediaTools.encode(img, quality: 0.7) { i.thumbID = try files.store(data: t).0 }
                    items[items.count - 1] = i
                }
            } catch { for i in items { files.remove(i.blobID); i.thumbID.map(files.remove) }; throw error }
            guard let sender else { throw VaultError.damaged }
            return (items, sender)
        }
        let known = index.contacts.first { $0.id == sender.id }
        try update { x in x.items += items.map { var i = $0; i.sharedBy = known.map { isVerified($0) ? $0.name : "\($0.name) (not verified)" } ?? "Unknown sender"; return i } }
        return (items.count, known ?? sender, known != nil)
    }
}

final class StopFlag: Sendable {
    private let on = Atomic(false)
    var isOn: Bool { get { on.load(ordering: .relaxed) } set { on.store(newValue, ordering: .relaxed) } }
}

final class CGImageBox { let image: CGImage; init(_ i: CGImage) { image = i } }

extension BlobReader {
    func digest() throws -> Data {
        var h = SHA256(), pos = 0
        while pos < length { try autoreleasepool { let d = try read(offset: pos, count: 1 << 20); h.update(data: d); pos += d.count } }
        return Data(h.finalize())
    }
}

extension Sequence where Element: Hashable { var asSet: Set<Element> { Set(self) } }
