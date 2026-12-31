import CryptoKit
import Foundation
import Observation

/// Runs the chats of one open vault. It listens only while the vault is open, and stops when it locks.
@MainActor @Observable final class ChatCenter {
    private(set) var talks: [Talk] = []
    private(set) var me: ChatMe
    /// Chats whose relay answered just now.
    private(set) var online: Set<UUID> = []
    /// True while this phone's screen is recorded, mirrored or shared.
    private(set) var captured = false
    /// Chats that were left while something still had to reach the relay or the other phone.
    private(set) var leaving: [Talk] = []
    @ObservationIgnored private var leaver: Task<Void, Never>?
    @ObservationIgnored private var nap: Task<Void, Never>?
    @ObservationIgnored private var running = false
    /// The session of each opening that hasn't finished, so a lost connection doesn't use up something nobody saw.
    @ObservationIgnored private var openings: [UUID: String] = [:]
    /// Two taps share one download. Otherwise the first to finish would close it for the other.
    @ObservationIgnored private var fetching: [UUID: Task<Data, Error>] = [:]
    @ObservationIgnored private var ears: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var mouths: [UUID: Task<Bool, Never>] = [:]
    @ObservationIgnored let store: VaultStore
    @ObservationIgnored let files: ChatFiles
    let server: URL?

    init(_ store: VaultStore, server: URL? = LinkShare.server) throws {
        self.store = store; self.server = server; files = try ChatFiles(store.files, store.session); me = files.me(); if me.profile.name.isEmpty { me.profile.name = store.index.displayName }
        let all = files.talks(); files.sweep(all); leaving = all.filter { $0.leftAt != nil }; talks = all.filter { $0.leftAt == nil }.sorted { ($0.last?.at ?? $0.made) > ($1.last?.at ?? $1.made) }; tidy(); Self.live.removeAll { $0.center == nil }; Self.live.append(.init(center: self))
    }
    private struct Weak { weak var center: ChatCenter? }
    private static var live: [Weak] = []
    /// A vault that locks during an upload finishes it, and may be opened again before then. Both must use one engine:
    /// two would each go on from their own copy of the keys.
    static func of(_ store: VaultStore) throws -> ChatCenter { try live.lazy.compactMap(\.center).first { $0.store === store } ?? ChatCenter(store) }
    func talk(_ id: UUID) -> Talk? { talks.first { $0.id == id } }
    var unread: Int { talks.reduce(0) { $0 + $1.unread + ($1.stage == .asking ? 1 : 0) } }
    private func relay(_ t: Talk) -> ChatRelay { .init(server: t.server) }

    /// Memory changes only after the disk did, so a chat's keys can never run ahead of what is saved.
    func change(_ id: UUID, _ f: (inout Talk) throws -> Void) throws {
        guard !store.isClosed else { throw VaultError.closed }; guard let i = talks.firstIndex(where: { $0.id == id }) else { throw VaultError.notFound }
        var t = talks[i]; let was = t.stage; try f(&t); try files.save(t); talks[i] = t
        if was != .ended, t.stage == .ended, store.index.trusted?.talk == id { try? store.update { $0.trusted?.left = true } }
    }
    #if DEBUG
    /// For tests that play the relay's part.
    func replace(_ t: Talk) throws { try change(t.id) { $0 = t } }
    #endif
    func changeMe(_ f: (inout ChatMe) -> Void) throws { guard !store.isClosed else { throw VaultError.closed }; var m = me; f(&m); try files.save(m); me = m }

    // MARK: Listening

    func start() { running = true; for t in talks { if t.stage != .ended { listen(t.id) } else if !t.deletes.isEmpty { Task { await sweep(t.id) } } }; depart() }
    /// Something half sent is allowed to finish, because the vault waits for it.
    func stop() { running = false; nap?.cancel(); for t in ears.values { t.cancel() }; ears = [:]; online = [] }
    private func listen(_ id: UUID) {
        guard ears[id] == nil else { return }
        ears[id] = Task { [weak self] in
            var pause = 1.0; self?.remind(id); self?.answer(id); Task { [weak self] in await self?.sweep(id) }; await self?.flush(id)
            while !Task.isCancelled {
                guard let self, !self.store.isClosed, let t = self.talk(id), t.stage == .open || t.stage == .invited else { break }
                do { try await self.hear(id, wait: true); self.online.insert(id); pause = 1 }
                catch is CancellationError { break } catch VaultError.closed { break }
                catch VaultError.notFound, VaultError.notForYou { self.online.remove(id); if self.talk(id)?.stage == .invited { self.forget(id) } else { try? self.end(id, byThem: true) }; break }
                catch { self.online.remove(id); try? await Task.sleep(for: .seconds(pause)); pause = min(30, pause * 2) }
            }
            if !Task.isCancelled { self?.ears[id] = nil }
        }
    }
    /// The relay forgets after 30 days, and may lose things. What was taken back is said again until the other phone confirms it.
    private func remind(_ id: UUID, now: Date = .now) { guard let t = talk(id), t.stage == .open, t.owed.contains(where: { now.timeIntervalSince($0.at) > 86_400 }) else { return }; try? change(id) { try $0.repeatOwed() } }
    /// Says what is due. At most one of each kind in ten minutes, and never so many that a person's own messages no longer fit.
    private func answer(_ id: UUID, now: Date = .now) {
        guard let t = talk(id), t.stage == .open, !t.due.taken.isEmpty || t.due.missed || t.due.again else { return }
        func rested(_ d: Date?) -> Bool { d.map { abs(now.timeIntervalSince($0)) > 600 } ?? true }
        try? change(id) { t in
            if !t.due.taken.isEmpty { try? t.queue(.taken(t.due.taken), limit: 100); t.due.taken = [] }
            if t.due.missed, rested(t.due.missedAt) { try? t.queue(.missed, limit: 100); t.due.missedAt = now }
            if t.due.again, rested(t.due.againAt) { try? t.repeatOwed(); t.due.againAt = now }
            t.due.missed = false; t.due.again = false
        }
    }
    /// Reads what has arrived. Each message is saved here before the relay is told to delete it.
    func hear(_ id: UUID, wait: Bool = false) async throws {
        guard let t = talk(id) else { return }; let late = t.pending.map { $0.until < .now } ?? false
        let got = try await relay(t).read(t.box, after: t.seen, wait: wait && !late); guard !got.isEmpty else { if late { throw VaultError.notFound }; _ = await flush(id); return }; var last = t.seen // someone may have answered an invitation just before it ran out
        for m in got { try take(m.body, n: m.n, in: id); last = max(last, m.n); if talk(id)?.stage != .open { break } }
        if let now = talk(id) { try? await relay(now).done(now.box, upTo: last); if now.stage == .ended { await relay(now).close(now.box.id, now.box.read) } else if now.stage == .open { answer(id); _ = await flush(id) } }
    }
    private func take(_ d: Data, n: Int, in id: UUID) throws {
        guard let t = talk(id), n > t.seen else { return }
        if t.stage == .invited, let p = t.pending {
            guard let (r, h) = try? ChatStart.welcome(d, store.index.identity, prekey: p.prekey, invitation: p.raw), !talks.contains(where: { $0.them?.id == h.card.id && $0.stage == .open }), !me.blocked.contains(h.card.id) else { try change(id) { $0.seen = n }; return }
            // The invitation's own key is destroyed here, so this chat's beginning can't be opened later.
            try change(id) { $0.seen = n; $0.ratchet = r; $0.words = r.words; $0.them = h.card; $0.address = h.address; $0.pending = nil; $0.stage = .asking }; Haptic.crease(); return
        }
        guard var r = t.ratchet else { return }; let print = Data(SHA256.hash(data: d)); guard !t.recent.contains(print) else { try change(id) { $0.seen = n }; return }
        guard let plain = try? r.open(d) else { try change(id) { $0.seen = n; Self.missing(&$0) }; return }
        let ratchet = r; guard let p = try? JSONDecoder().decode(ChatPacket.self, from: plain) else { try change(id) { $0.seen = n; $0.ratchet = ratchet; $0.heard += 1 }; return } // something newer than this version knows
        var dropped: [UUID?] = []
        try change(id) { t in
            t.seen = n; t.ratchet = ratchet; t.recent = (t.recent + [print]).suffix(60); guard (1...1_000_000_000).contains(p.n) else { return }
            // Something that comes late was held back on the way. Only a take-back still counts.
            if p.n <= t.heard { guard case .takeBack = p.what else { return } } else { if p.n > t.heard + 1 { Self.missing(&t); t.due.missed = true }; t.heard = p.n }
            switch p.what { case .takeBack: t.due.taken = (t.due.taken + [p.id]).suffix(200); case .missed: t.due.again = !t.owed.isEmpty; default: break }
            dropped = Self.apply(p, to: &t)
        }
        dropped.forEach(files.drop)
    }
    private static func missing(_ t: inout Talk) { if t.notes.last?.content != .event(.unreadable) { t.notes.append(.init(mine: false, content: .event(.unreadable), sent: true)) } }
    /// Applies what the other person sent. Everything in it is untrusted, and it can only touch their own messages.
    static func apply(_ p: ChatPacket, to t: inout Talk, now: Date = .now) -> [UUID?] {
        let at = max(min(p.at, now), now.addingTimeInterval(-40 * 86_400)); var drop: [UUID?] = []
        func add(_ c: ChatContent) { guard !t.notes.contains(where: { $0.id == p.id }) else { return }; t.notes.append(.init(id: p.id, mine: false, at: at, content: c, sent: true, n: p.n)); t.unread += 1; drop += t.trim() }
        func wipe(_ n: inout ChatNote) { if case .media(let m) = n.content { drop.append(m.local) }; n.content = .gone(mine: false); n.myMark = nil; n.theirMark = nil }
        switch p.what {
        case .note(let c):
            switch c {
            case .text(let s): let s = s.lines(4000); if !s.isEmpty { add(.text(s)) }
            case .media(var m): guard Data(base64URL: m.id)?.count == 16, m.id.count == 22, (1...ChatMedia.maxParts).contains(m.parts), m.size > 0, m.size <= ChatMedia.maxParts * ChatMedia.partSize, m.key?.count == 32, m.kind == .photo || (0...(ChatMedia.limit + 1.5)).contains(m.duration ?? -1) else { return [] }; if m.kind == .photo { m.duration = nil }
                m.rule = m.rule.checked(now); m.caption = m.caption.lines(500); m.wave = m.wave.map { $0.prefix(60).map { min($0, 100) } }; m.owner = nil; m.preview = nil; m.local = nil; add(.media(m))
            case .record(let r): var r = PrivateRecord.received(r); r.id = UUID(); r.expires = r.expires.map { max(.distantPast, min($0, .distantFuture)) }; add(.record(r))
            case .sticker(let n, let i): if let n, ChatSticker.allowed(n) { add(.sticker(name: n, image: nil)) } else if let i, i.count <= ChatSticker.maxBytes, MediaTools.isOrdinary(i, most: 4_000_000) { add(.sticker(name: nil, image: i)) }
            case .gone, .event: break
            }
        case .mark(let id, let s): if let i = t.notes.firstIndex(where: { $0.id == id }) { t.notes[i].theirMark = s.flatMap { $0.count == 1 && $0.utf8.count <= 40 ? $0 : nil } }
        case .takeBack(let ids, let upTo):
            let s = Set(ids); for i in t.notes.indices where !t.notes[i].mine && (s.contains(t.notes[i].id) || t.notes[i].n <= upTo) { if case .event = t.notes[i].content { continue }; wipe(&t.notes[i]) }
            if upTo > 0 { t.statuses.removeAll { $0.n <= upTo }; if t.pictureN <= upTo { t.profile.picture = nil } }
        case .opened(let id): if let i = t.notes.firstIndex(where: { $0.id == id && $0.mine }), t.notes[i].opened == nil { t.notes[i].opened = at }
        case .alert(let e): guard [.screenshot, .recordingOn, .recordingOff].contains(e) else { return [] }; if e != .screenshot { t.recording = e == .recordingOn }; if t.notes.last?.content == .event(e) { t.notes[t.notes.count - 1].at = at } else { t.notes.append(.init(mine: false, at: at, content: .event(e), sent: true)); t.unread += 1; drop += t.trim() }
        case .profile(let q): let was = t.shown, c = q.checked; t.profile = c; t.pictureN = p.n; if was != "Someone", !c.name.isEmpty, c.name != was { t.notes.append(.init(mine: false, content: .event(.renamed))) }
        case .status(var s): s.at = at; s.n = p.n; s.text = s.text.lines(300); if let q = s.picture, q.count > ChatStatus.maxPicture || !MediaTools.isOrdinary(q, most: 4_000_000) { return [] }; t.statuses = (t.statuses.filter { $0.id != s.id && $0.isLive(now) } + [s]).suffix(20)
        case .dropStatus(let id): t.statuses.removeAll { $0.id == id }
        case .trust(let c): guard c.isWellFormed else { return [] }; t.trust = c; t.trustAsk = nil; t.notes.append(.init(mine: false, at: at, content: .event(.trusted), sent: true))
        case .untrust(let id): guard t.trust?.id == id else { return [] }; t.trust = nil; t.trustAsk = nil; t.notes.append(.init(mine: false, at: at, content: .event(.untrusted), sent: true))
        case .seen(let d): t.readUpTo = max(t.readUpTo ?? .distantPast, min(d, now))
        case .taken(let ids): t.owed.removeAll { ids.contains($0.id) }
        case .missed: break
        case .bye: t.trust = nil; t.trustAsk = nil; t.stage = .ended; t.ratchet = nil; t.recording = false; t.notes.append(.init(mine: false, at: at, content: .event(.ended), sent: true))
        }
        return drop
    }

    // MARK: Saying

    /// Seals with a key that is used once, saves, then sends. Returns once the relay has it, or false if it's still waiting to go.
    @discardableResult func say(_ w: ChatPacket.What, in id: UUID, note: ChatNote? = nil) async throws -> Bool {
        var dropped: [UUID?] = []; try change(id) { t in guard t.stage == .open else { throw VaultError.notFound }; try t.queue(w, id: note?.id ?? UUID(), note: note); if note != nil { dropped = t.trim() } }; dropped.forEach(files.drop)
        return await flush(id)
    }
    /// One at a time, in order.
    @discardableResult func flush(_ id: UUID) async -> Bool {
        if let m = mouths[id] { _ = await m.value; if talk(id)?.outbox.isEmpty != false { return true } }
        store.beginWork(); defer { store.endWork() }; var closed = false
        let m = Task { [weak self] in
            while let self, let t = self.talk(id), let d = t.outbox.first, let a = t.address {
                do { try await self.relay(t).post(d, to: a) } catch VaultError.notFound, VaultError.notForYou { closed = true; return false } catch VaultError.tooBig {} catch { return false }
                do { try self.change(id) { x in if x.outbox.first == d { x.outbox.removeFirst() }; if x.outbox.isEmpty { for i in x.notes.indices where x.notes[i].mine { x.notes[i].sent = true } } } } catch { return false }
            }
            return self?.talk(id)?.outbox.isEmpty ?? false
        }
        mouths[id] = m; let ok = await m.value; if mouths[id] == m { mouths[id] = nil }; if closed { Task { await self.theyLeft(id) } }; return ok
    }
    /// Their mailbox is gone. What they said last, perhaps that they took things back, is read before the chat closes.
    private func theyLeft(_ id: UUID) async {
        // The relay hands out a few at a time, and the take-back is the last of them.
        while let t = talk(id), t.stage == .open {
            guard let got = try? await relay(t).read(t.box, after: t.seen, wait: false) else { return }; if got.isEmpty { break }
            for m in got { try? take(m.body, n: m.n, in: id) }; guard let now = talk(id), now.seen > t.seen else { return }
        }
        guard let now = talk(id), now.stage == .open || now.stage == .ended else { return }
        if now.stage == .open { try? end(id, byThem: true) }; ears[id]?.cancel(); ears[id] = nil; await relay(now).close(now.box.id, now.box.read)
    }
    func text(_ s: String, in id: UUID) async throws { let s = s.lines(4000); guard !s.isEmpty else { return }; try await say(.note(.text(s)), in: id, note: .init(mine: true, content: .text(s))) }
    func record(_ r: PrivateRecord, in id: UUID) async throws { let r = r.forSharing(); try await say(.note(.record(r)), in: id, note: .init(mine: true, content: .record(r))) }
    func sticker(name: String? = nil, image: Data? = nil, in id: UUID) async throws { let c = ChatContent.sticker(name: name, image: image); try await say(.note(c), in: id, note: .init(mine: true, content: c)) }
    func mark(_ note: UUID, _ s: String?, in id: UUID) async throws { try change(id) { t in if let i = t.notes.firstIndex(where: { $0.id == note }) { t.notes[i].myMark = s } }; try await say(.mark(note, s), in: id) }
    /// data has already had its place, camera and date removed.
    func media(_ data: Data, _ kind: ChatMedia.Kind, rule: ViewRule, caption: String = "", size: (Int, Int)? = nil, duration: Double? = nil, preview: Data? = nil, wave: [UInt8]? = nil, in id: UUID, step: @escaping @MainActor (Double) -> Void = { _ in }) async throws {
        guard let t = talk(id), t.stage == .open else { throw VaultError.notFound }; guard kind == .photo || (duration ?? 0) <= ChatMedia.limit + 0.5 else { throw VaultError.tooBig }
        store.beginWork(); defer { store.endWork() }; var m = try await relay(t).send(data, kind: kind, rule: rule, step: step); m.caption = caption.lines(500); m.width = size?.0; m.height = size?.1; m.duration = duration; m.wave = wave
        var theirs = m; theirs.owner = nil; m.key = nil; m.reader = nil; m.preview = preview
        do { try await say(.note(.media(theirs)), in: id, note: .init(mine: true, content: .media(m))) } catch { if let o = m.owner { await relay(t).takeBack(m.id, o) }; throw error }
    }

    // MARK: Looking

    /// Opens something they sent. If this screen is being recorded it stays shut and isn't used up, and they are told.
    func open(_ note: UUID, in id: UUID, step: @escaping @MainActor (Double) -> Void = { _ in }) async throws -> Data {
        guard let t = talk(id), let n = t.notes.first(where: { $0.id == note }), case .media(let m) = n.content, !n.mine else { throw VaultError.notFound }
        guard !captured else { throw VaultError.beingRecorded }; store.beginWork(); defer { store.endWork() }; if let l = m.local { return try files.kept(l) }
        if let u = m.rule.until, u <= .now { try change(id) { Self.shut(note, &$0) }; throw VaultError.expired }
        // Whatever they should know has to reach them first. Without a connection nothing opens.
        guard await flush(id) else { throw VaultError.offline }; let d: Data, s = openings[note] ?? ChatRelay.token(); openings[note] = s
        let r = relay(t), work = fetching[note] ?? Task { try await r.fetch(m, session: s, step: step) }; fetching[note] = work; defer { if fetching[note] == work { fetching[note] = nil } }
        do { d = try await work.value; openings[note] = nil } catch VaultError.notFound { try change(id) { Self.shut(note, &$0) }; throw VaultError.notFound }
        guard m.kind != .photo || MediaTools.isOrdinary(d) else { try change(id) { Self.shut(note, &$0) }; throw VaultError.unsupported }
        let local = m.rule.isKept ? try files.keep(d) : nil
        var there = false, twice = false; do { try change(id) { t in guard let i = t.notes.firstIndex(where: { $0.id == note }), case .media(var x) = t.notes[i].content else { return }; there = true; guard x.local == nil else { twice = true; return }; if t.notes[i].opened == nil { t.notes[i].opened = .now; if t.stage == .open { try? t.queue(.opened(note), limit: 600) } }; x.local = local; if x.rule.opens == 1 || local != nil { x.key = nil; x.reader = nil }; t.notes[i].content = .media(x) } } catch { files.drop(local); throw error }
        guard there else { files.drop(local); throw VaultError.notFound } // taken back in the meantime
        if twice { files.drop(local) }; Task { await flush(id) }; return d
    }
    private static func shut(_ note: UUID, _ t: inout Talk) { if let i = t.notes.firstIndex(where: { $0.id == note }), case .media(var m) = t.notes[i].content { m.key = nil; m.reader = nil; t.notes[i].content = .media(m); if t.notes[i].opened == nil { t.notes[i].opened = .now } } }
    func readAll(_ id: UUID) async { guard let t = talk(id), t.unread > 0 else { return }; try? change(id) { $0.unread = 0 }; if t.stage == .open, let last = t.notes.last(where: { !$0.mine }) { _ = try? await say(.seen(last.at), in: id) } }

    /// Tells everyone whose chat is affected. Called for every change in screen recording, and for each screenshot of a chat.
    func screen(captured on: Bool) async { captured = on; let told = talks.map(\.id).filter(noteRecording).map { id in Task { await flush(id) } }; for t in told { _ = await t.value } } // noted for everyone first, so a slow connection to one can't keep it from another
    /// Remembers what each person was told, so a recording that began or ended while the vault was locked is told too.
    private func tellRecording(_ id: UUID) async { if noteRecording(id) { await flush(id) } }
    private func noteRecording(_ id: UUID) -> Bool { let on = captured; guard let t = talk(id), t.stage == .open, t.toldRecording != on else { return false }; do { try change(id) { try $0.queue(.alert(on ? .recordingOn : .recordingOff), limit: 600); $0.toldRecording = on; $0.notes.append(.init(mine: true, content: .event(on ? .iRecordingOn : .iRecordingOff))) }; return true } catch { return false } }
    /// One screenshot is one notice, on both phones, even if iOS reports it to more than one open screen.
    private var lastShot: [UUID: Date] = [:]
    func screenshot(in id: UUID, now: Date = .now) async {
        if let t = lastShot[id], now.timeIntervalSince(t) < 2 { return }; lastShot[id] = now
        // Back-to-back notices show as one with the latest time, the same as on their phone.
        try? change(id) { if $0.notes.last?.content == .event(.iScreenshot) { $0.notes[$0.notes.count - 1].at = now } else { $0.notes.append(.init(mine: true, at: now, content: .event(.iScreenshot))) } }; _ = try? await say(.alert(.screenshot), in: id)
    }

    // MARK: Taking back

    /// Marks it, notes what the relay must delete and seals the message to the other phone, all in one save. Nothing they or the relay
    /// do can stop that. Then both are told, and told again until it's done.
    func takeBack(_ notes: Set<UUID>, in id: UUID) async throws {
        try change(id) { x in let ids = x.erase { notes.contains($0.id) }; if x.stage == .open, !ids.isEmpty { try x.queue(.takeBack(ids, upTo: 0), limit: 600) } }; await tellTakeBack(id)
    }
    func takeBackAll(in id: UUID) async throws {
        try change(id) { x in _ = x.erase { _ in true }; if x.stage == .open { try x.queue(.takeBack([], upTo: x.said), limit: 600) } }; await tellTakeBack(id)
    }
    private func tellTakeBack(_ id: UUID) async { async let gone: Void = sweep(id); await flush(id); await gone }
    /// Has the relay delete what was taken back.
    private func sweep(_ id: UUID) async {
        guard let t = talk(id), !t.deletes.isEmpty else { return }; store.beginWork(); defer { store.endWork() }; let r = relay(t)
        for d in t.deletes where await r.takeBack(d.id, d.owner) { try? change(id) { $0.deletes.removeAll { $0.id == d.id } } }
    }
    /// Ends it for both, whatever the other phone or the relay does. With `everything`, all that was ever sent is taken back first.
    /// The chat is gone from here at once. What others still have to hear is kept, sealed, and sent as soon as it can be.
    func leave(_ id: UUID, everything: Bool) async throws {
        guard talk(id) != nil else { return }; var dropped: [UUID?] = []
        // Whoever I end a chat with can't go on waiting for my recovery key. Written down first, whatever the network does.
        let trusted = store.index.trusted.flatMap { $0.talk == id ? $0 : nil }; if trusted != nil { store.dropTrust(); Task { await store.endTrusts() } }
        try change(id) { t in
            let before = t.outbox.count; if t.stage == .open || t.stage == .asking { if everything { try? t.queue(.takeBack([], upTo: t.said), limit: .max) }; if let trusted { try? t.queue(.untrust(trusted.id), limit: .max) }; try? t.queue(.bye, limit: .max) }
            if everything { _ = t.erase { _ in true }; t.farewell = Array(t.outbox.dropFirst(before)); t.farewellAt = .now }
            dropped = t.notes.map { if case .media(let m) = $0.content { m.local } else { nil } }
            t.notes = []; t.ratchet = nil; t.recent = []; t.owed = []; t.due = .init(); t.stage = .ended; t.leftAt = .now; t.statuses = []; t.profile = .init(); t.words = []
        }
        dropped.forEach(files.drop); put(aside: id)
    }
    private func put(aside id: UUID) { ears[id]?.cancel(); ears[id] = nil; online.remove(id); if let i = talks.firstIndex(where: { $0.id == id }) { leaving.append(talks.remove(at: i)) }; depart() }
    /// Finishes what leaving began, one pass at a time, and tries again while the vault is open and whenever it opens.
    private func depart() {
        nap?.cancel(); guard leaver == nil, !leaving.isEmpty else { return }
        leaver = Task { [weak self] in var pause = 2.0; while let n = await self?.pass(pause) { await n.value; pause = min(60, pause * 2) } }
    }
    private func pass(_ pause: Double) async -> Task<Void, Never>? {
        for t in leaving { await finish(t.id) }
        guard running, !store.isClosed, !leaving.isEmpty else { leaver = nil; return nil }; let n = Task { _ = try? await Task.sleep(for: .seconds(pause)) }; nap = n; return n
    }
    private func finish(_ id: UUID, now: Date = .now) async {
        guard !store.isClosed, var t = leaving.first(where: { $0.id == id }) else { return }; let saying = !t.outbox.isEmpty || !t.deletes.isEmpty; if saying { store.beginWork() }; defer { if saying { store.endWork() } }
        var waiting = false; let r = relay(t); func keep() { guard !store.isClosed, let i = leaving.firstIndex(where: { $0.id == id }) else { return }; try? files.save(t); leaving[i] = t }
        for d in t.deletes { if await r.takeBack(d.id, d.owner) { t.deletes.removeAll { $0.id == d.id } } else { waiting = true } }
        // The relay drops messages after 30 days. The last words are repeated before that.
        if t.outbox.isEmpty, !t.farewell.isEmpty, now.timeIntervalSince(t.farewellAt ?? now) > 20 * 86_400 { t.outbox = t.farewell; t.farewellAt = now }; keep()
        sending: while let d = t.outbox.first, let a = t.address {
            do { try await r.post(d, to: a) } catch VaultError.notFound, VaultError.notForYou { t.outbox = []; t.farewell = []; break sending } catch VaultError.tooBig {} catch { waiting = true; break sending }
            t.outbox.removeFirst(); keep()
        }
        if let p = t.pending { await r.cancelInvite(p.id, p.cancel) }
        // A phone that reads a goodbye closes its mailbox. Until then it may not have heard what was taken back.
        if !waiting, !t.farewell.isEmpty, let a = t.address { if await r.isGone(a) { t.farewell = [] } else { waiting = true } }
        // The own mailbox closes last. If it went first, the other phone would think the chat was over and never read the rest.
        if !waiting { waiting = await !r.close(t.box.id, t.box.read) }
        if !waiting || now.timeIntervalSince(t.leftAt ?? .distantPast) > 60 * 86_400 { guard !store.isClosed else { return }; files.remove(t); leaving.removeAll { $0.id == id } } else { keep() }
    }
    /// They can't begin a chat with this vault again, even with an invitation.
    func block(_ id: UUID, everything: Bool) async throws { guard let c = talk(id)?.them?.id else { return }; try changeMe { if !$0.blocked.contains(c) { $0.blocked.append(c) } }; try await leave(id, everything: everything) }
    private func end(_ id: UUID, byThem: Bool) throws { try change(id) { $0.stage = .ended; $0.ratchet = nil; $0.recording = false; if byThem { $0.notes.append(.init(mine: false, content: .event(.ended), sent: true)) } } }
    func forget(_ id: UUID) {
        // An invitation nobody used, or files the relay still has to delete: that is finished as if the chat were left.
        if let t = talk(id), t.stage == .invited || !t.deletes.isEmpty, (try? change(id, { $0.stage = .ended; $0.leftAt = .now; $0.notes = []; $0.ratchet = nil })) != nil { t.notes.forEach { if case .media(let m) = $0.content { files.drop(m.local) } }; put(aside: id); return }
        ears[id]?.cancel(); ears[id] = nil; if let t = talk(id) { files.remove(t) }; talks.removeAll { $0.id == id }; online.remove(id) }

    // MARK: Beginning

    func invite(minutes: Int = 1440) async throws -> Talk {
        guard let server else { throw VaultError.offline }; let r = ChatRelay(server: server), box = try await r.makeBox(), cancel = ChatRelay.token(), v = try ChatStart.invite(store.index.identity, name: me.profile.name, address: .init(id: box.id, write: box.write)); try await r.putInvite(v.ticket, v.box, cancel: cancel, minutes: minutes)
        let t = Talk(stage: .invited, server: server, box: box, pending: .init(link: v.ticket.link, id: v.ticket.id.base64URL, cancel: cancel, until: .now.addingTimeInterval(Double(minutes) * 60), prekey: v.prekey, raw: v.raw)); try files.save(t); talks.insert(t, at: 0); listen(t.id); return t
    }
    /// Reads who sent an invitation. It can be read once, so the answer is kept until the person decides.
    func look(_ link: String) async throws -> (ChatStart.Invitation, Data) {
        guard let server, let t = ChatStart.Ticket(link) else { throw VaultError.unsupported }; guard t.card != (try? store.index.identity.card(name: "").id) else { throw VaultError.ownInvite }; return try ChatStart.read(await ChatRelay(server: server).takeInvite(t), t)
    }
    @discardableResult func accept(_ v: ChatStart.Invitation, _ raw: Data) async throws -> UUID {
        guard let server else { throw VaultError.offline }; if let old = talks.first(where: { $0.them?.id == v.card.id && $0.stage == .ended }) { forget(old.id) }; try changeMe { $0.blocked.removeAll { $0 == v.card.id } }; guard !talks.contains(where: { $0.them?.id == v.card.id }) else { throw VaultError.alreadyChatting }
        let r = ChatRelay(server: server), box = try await r.makeBox(), (ratchet, hello) = try ChatStart.accept(v, raw, store.index.identity, name: me.profile.name, address: .init(id: box.id, write: box.write))
        var t = Talk(stage: .open, server: server, them: v.card, box: box, address: v.address, ratchet: ratchet, words: ratchet.words); t.notes = [.init(mine: true, content: .event(.started), sent: true)]; t.outbox = [hello]; try files.save(t); talks.insert(t, at: 0); listen(t.id); _ = try await say(.profile(me.profile), in: t.id); await tellRecording(t.id); return t.id
    }
    /// The inviter sees who answered, and nothing they wrote, until they say yes.
    func approve(_ id: UUID) async throws { try change(id) { guard $0.stage == .asking else { return }; $0.stage = .open; $0.notes = [.init(mine: true, content: .event(.started), sent: true)] }; await introduce(id); ears[id]?.cancel(); ears[id] = nil; listen(id); _ = try await say(.profile(me.profile), in: id); await tellRecording(id) }
    func verify(_ id: UUID, _ on: Bool) throws { try change(id) { $0.verified = on } }

    // MARK: Profile and status

    func setProfile(_ p: ChatProfile) async throws { try changeMe { $0.profile = p.checked }; for t in talks where t.stage == .open && t.mine == nil { _ = try? await say(.profile(me.profile), in: t.id) } }
    /// What one chat sees of me: its own name and picture, or nil for my main profile.
    func setProfile(_ p: ChatProfile?, in id: UUID) async throws { let c = p?.checked; try change(id) { $0.mine = c }; if talk(id)?.stage == .open { _ = try await say(.profile(c ?? me.profile), in: id) } }
    /// A name only this phone uses for them.
    func rename(_ id: UUID, _ n: String) throws { let s = n.plain(60); try change(id) { $0.nickname = s.isEmpty ? nil : s } }
    /// The picture and any name for this chat go once it opens; the name alone travelled in the invitation.
    private func introduce(_ id: UUID) async { guard let t = talk(id), t.stage == .open else { return }; let p = t.mine ?? me.profile; if p.picture != nil || t.mine != nil { _ = try? await say(.profile(p), in: id) } }
    func post(_ s: ChatStatus, to people: Set<UUID>) async throws { try changeMe { m in m.statuses = m.statuses.filter { $0.status.isLive() } + [.init(status: s, to: people)] }; for id in people { _ = try? await say(.status(s), in: id) } }
    func dropStatus(_ id: UUID) async throws { guard let p = me.statuses.first(where: { $0.id == id }) else { return }; try changeMe { $0.statuses.removeAll { $0.id == id } }; for t in p.to { _ = try? await say(.dropStatus(id), in: t) } }
    /// Removes what has run out: statuses after a day, and media past its date.
    func tidy(_ now: Date = .now) {
        if me.statuses.contains(where: { !$0.status.isLive(now) }) { try? changeMe { $0.statuses.removeAll { !$0.status.isLive(now) } } }
        for t in talks { let old = t.notes.contains { if case .media(let m) = $0.content, let u = m.rule.until, u <= now, m.key != nil || m.preview != nil { true } else { false } }; if old || t.statuses.contains(where: { !$0.isLive(now) }) { try? change(t.id) { x in x.statuses.removeAll { !$0.isLive(now) }; for i in x.notes.indices { if case .media(var m) = x.notes[i].content, let u = m.rule.until, u <= now { m.key = nil; m.reader = nil; m.preview = nil; x.notes[i].content = .media(m) } } } } }
    }
}

enum ChatSticker {
    static let names = ["heart", "crane", "boat", "plane", "star", "sun", "moon", "hug", "laugh", "wow", "sad", "thanks"], maxBytes = 90_000
    /// Only names from Foldlatch's own lists are drawn; anything else a phone receives is dropped.
    static func allowed(_ n: String) -> Bool { names.contains(n) || StickerPack.all[n] != nil }
}

extension String {
    /// Long text cut into messages, at line ends where it can be, so nothing is lost. The limits are the ones the other phone applies.
    func messages(characters: Int = 4000, lines: Int = 400) -> [String] {
        var out: [String] = [], part: [Substring] = [], size = 0
        func close() { let s = part.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines); if !s.isEmpty { out.append(s) }; part = []; size = 0 }
        for l in split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            var l = l; if size + l.count + 1 > characters || part.count >= lines { close() }
            while l.count > characters { let cut = l.prefix(characters), at = cut.lastIndex(where: \.isWhitespace).flatMap { cut.distance(from: cut.startIndex, to: $0) > characters / 2 ? $0 : nil } ?? cut.endIndex; part = [l[..<at]]; close(); l = l[at...] }
            part.append(l); size += l.count + 1
        }
        close(); return out
    }
    /// Like `plain`, but keeps line breaks.
    func lines(_ limit: Int) -> String { String(split(separator: "\n", omittingEmptySubsequences: false).prefix(400).map { String($0).plain(limit) }.joined(separator: "\n").prefix(limit)).trimmingCharacters(in: .whitespacesAndNewlines) }
}
