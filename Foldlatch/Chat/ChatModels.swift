import CryptoKit
import Foundation

/// What the sender allows for one photo, video or voice message.
struct ViewRule: Codable, Hashable, Sendable {
    /// How many times it opens. Nil means as often as they like.
    var opens: Int?
    /// It closes by itself after this many seconds.
    var seconds: Int?
    var until: Date?
    /// They may put a copy in their own vault.
    var save = false
    static let once = ViewRule(opens: 1), keep = ViewRule()
    static func brief(_ s: Int) -> ViewRule { .init(opens: 1, seconds: s) }
    /// Only something with no limit at all is ever stored on the other phone.
    var isKept: Bool { opens == nil && seconds == nil && until == nil }
    var title: String { if let s = seconds { return "\(s) seconds, once" }; if opens == 1 { return "Opens once" }; if let u = until { return "Until \(u.formatted(.dateTime.day().month().hour().minute()))" }; return save ? "Stays, and can be saved" : "Stays in this chat" }
    var icon: String { seconds != nil ? "timer" : opens == 1 ? "1.circle" : until != nil ? "calendar" : save ? "square.and.arrow.down" : "infinity" }
    /// Rules from the other phone are only ever made stricter.
    func checked(_ now: Date) -> ViewRule { .init(opens: opens.map { min(max($0, 1), 100) }, seconds: seconds.map { min(max($0, 1), 60) }, until: until.map { max(now.addingTimeInterval(-86_400), min($0, now.addingTimeInterval(30 * 86_400))) }, save: save && opens == nil && seconds == nil && until == nil) }
}

struct ChatMedia: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable { case photo, video, voice; var title: String { switch self { case .photo: "Photo"; case .video: "Video"; case .voice: "Voice message" } }; var icon: String { switch self { case .photo: "photo"; case .video: "video"; case .voice: "waveform" } } }
    let id: String, kind: Kind, size: Int, digest: Data, parts: Int
    var width: Int?
    var height: Int?
    var duration: Double?
    var rule: ViewRule
    var caption = ""
    /// The shape of a voice message, for drawing.
    var wave: [UInt8]?
    /// Erased as soon as it can't be opened again.
    var key: Data?
    var reader: String?
    /// Only on the sender's phone: the right to delete it, and a tiny picture to remember it by.
    var owner: String?
    var preview: Data?
    /// The sealed copy on this phone, for things that stay.
    var local: UUID?
    static let limit = 60.0, partSize = 4 << 20, maxParts = 16
}

enum ChatContent: Codable, Hashable, Sendable {
    case text(String), media(ChatMedia), record(PrivateRecord), sticker(name: String?, image: Data?)
    case gone(mine: Bool), event(ChatEvent)
}
enum ChatEvent: String, Codable, Hashable, Sendable {
    case screenshot, recordingOn, recordingOff, iScreenshot, iRecordingOn, iRecordingOff, started, ended, unreadable, renamed, trusted, untrusted
    func words(_ them: String) -> String {
        switch self {
        case .screenshot: "\(them) tried to take a screenshot. It came out empty."; case .recordingOn: "\(them)’s screen is being recorded or shared."; case .recordingOff: "\(them)’s screen is no longer being recorded."
        case .iScreenshot: "You tried to take a screenshot. \(them) was told."; case .iRecordingOn: "Your screen is being recorded or shared. \(them) was told."; case .iRecordingOff: "Your screen is no longer being recorded."
        case .started: "Only you and \(them) can read what’s here."; case .ended: "\(them) ended this chat."; case .unreadable: "A message is missing or couldn’t be opened."; case .renamed: "They changed the name they show you. It’s now \(them)."
        case .trusted: "\(them) chose you as their trusted contact. If something happens to them, you can ask for access in their details."; case .untrusted: "\(them) no longer has you as their trusted contact."
        }
    }
}

struct ChatNote: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    let mine: Bool
    var at = Date.now
    var content: ChatContent
    var myMark: String?
    var theirMark: String?
    /// It has left this phone.
    var sent = false
    var opened: Date?
    /// The number of the packet that brought it. A take-back says up to which number it reaches.
    var n = 0
    /// Roughly how much room it takes in the chat's file.
    var cost: Int { 200 + { switch content { case .text(let s): s.utf8.count; case .media(let m): (m.preview?.count ?? 0) + m.caption.utf8.count; case .record(let r): r.fields.reduce(r.title.utf8.count) { $0 + $1.label.utf8.count + $1.value.utf8.count + 100 }; case .sticker(_, let i): i?.count ?? 0; case .gone, .event: 0 } }() }
}

struct ChatProfile: Codable, Hashable, Sendable {
    var name = ""
    var picture: Data?
    static let maxPicture = 90_000
    var checked: ChatProfile { .init(name: name.plain(60), picture: picture.flatMap { $0.count <= Self.maxPicture && MediaTools.isOrdinary($0, most: 4_000_000) ? $0 : nil }) } }
struct ChatStatus: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var at = Date.now
    var text = ""
    var picture: Data?
    var tint = 0
    var n = 0
    static let life = 86_400.0, maxPicture = 150_000
    func isLive(_ now: Date = .now) -> Bool { now.timeIntervalSince(at) < Self.life } }

/// What travels, sealed, from one phone to the other.
struct ChatPacket: Codable, Sendable {
    enum What: Codable, Sendable {
        case note(ChatContent), mark(UUID, String?), takeBack([UUID], upTo: Int), opened(UUID), alert(ChatEvent), profile(ChatProfile), status(ChatStatus), dropStatus(UUID), seen(Date), bye
        /// "I've done those take-backs", and "something you sent never came".
        case taken([UUID]), missed
        /// I chose you as my trusted contact, and later: not any more.
        case trust(TrustCard), untrust(String)
    }
    var id = UUID()
    /// Counts up by one, so the relay can't leave something out or change the order unnoticed.
    var n = 0
    var at = Date.now
    var what: What
}

/// One chat with one person.
struct Talk: Codable, Identifiable, Sendable {
    enum Stage: String, Codable, Sendable { case invited, asking, open, ended }
    struct Box: Codable, Sendable { let id: String, read: String, write: String }
    struct Pending: Codable, Sendable { let link: String, id: String, cancel: String, until: Date, prekey: Data, raw: Data }
    var id = UUID()
    var stage: Stage
    let server: URL
    var them: ContactCard?
    var box: Box
    var address: ChatAddress?
    var pending: Pending?
    var ratchet: Ratchet?
    /// Four words both phones worked out. If they match, nobody is in between.
    var words: [String] = []
    var verified = false
    /// They chose me as their trusted contact, and where my asking stands.
    var trust: TrustCard?
    var trustAsk: TrustAsk?
    var seen = 0
    var outbox: [Data] = []
    /// Numbers of the last packet said and heard.
    var said = 0
    var heard = 0
    /// Fingerprints of what came lately. A phone that lost its connection may send the same thing twice.
    var recent: [Data] = []
    /// Take-backs the other phone hasn't confirmed. They're sent again until it has.
    var owed: [Owed] = []
    struct Owed: Codable, Sendable { let id: UUID, at: Date, ids: [UUID], upTo: Int }
    /// Sealed files the relay still has to delete.
    var deletes: [Delete] = []
    struct Delete: Codable, Sendable { let id: String, owner: String }
    /// What to answer. Saved together with what caused it, and sent once for everything that came at the same time.
    var due = Due()
    struct Due: Codable, Sendable {
        var taken: [UUID] = []
        var missed = false
        var again = false
        var missedAt: Date?
        var againAt: Date?
    }
    /// The last words of a chat that was left with everything taken back. They're repeated until the other phone has read them.
    var farewell: [Data] = []
    var farewellAt: Date?
    /// The number of the packet that brought their picture.
    var pictureN = 0
    /// The person left this chat. What the relay and the other phone still have to hear is kept until they have.
    var leftAt: Date?
    /// What the other phone was last told about recording here.
    var toldRecording = false
    var notes: [ChatNote] = []
    var profile = ChatProfile()
    /// A name only this phone uses for them. They can't see or change it.
    var nickname: String?
    /// What this chat sees of me, if it isn't my main profile.
    var mine: ChatProfile?
    var statuses: [ChatStatus] = []
    var recording = false
    var unread = 0
    var readUpTo: Date?
    var made = Date.now
    var name: String { if let n = nickname, !n.isEmpty { return n }; return shown }
    /// The name they chose for themselves.
    var shown: String { profile.name.isEmpty ? them?.name.isEmpty == false ? them!.name : "Someone" : profile.name }
    var last: ChatNote? { notes.last }

    static let maxNotes = 5000, maxBytes = 10_000_000
    /// Seals with a key that is used once. Part of the same save as whatever caused it, so the two can't come apart.
    mutating func queue(_ w: ChatPacket.What, id: UUID = UUID(), note: ChatNote? = nil, limit: Int = 300) throws {
        guard var r = ratchet, address != nil else { throw VaultError.notFound }; guard outbox.count < limit else { throw VaultError.chatBusy }
        said += 1; let d = try JSONEncoder().encode(ChatPacket(id: id, n: said, what: w)); guard d.count < 280_000 else { throw VaultError.tooBig }
        outbox.append(try r.seal(d)); ratchet = r; if let note { notes.append(note) }
        if case .takeBack(let ids, let upTo) = w { owed.append(.init(id: id, at: .now, ids: ids, upTo: upTo)) }
    }
    /// Everything unconfirmed, said again as one. What was sent after it isn't touched.
    mutating func repeatOwed() throws {
        guard !owed.isEmpty else { return }; var t = self; t.owed = []; try t.queue(.takeBack(Array(Set(owed.flatMap(\.ids)).prefix(Self.maxNotes)), upTo: owed.map(\.upTo).max() ?? 0), limit: 600); self = t
    }
    /// Turns own notes into "taken back" and remembers which files the relay has to delete.
    mutating func erase(_ which: (ChatNote) -> Bool) -> [UUID] {
        var ids: [UUID] = []
        for i in notes.indices where notes[i].mine && which(notes[i]) {
            switch notes[i].content { case .event, .gone: continue; case .media(let m): if let o = m.owner { deletes.append(.init(id: m.id, owner: o)) }; default: break }
            ids.append(notes[i].id); notes[i].content = .gone(mine: true); notes[i].myMark = nil; notes[i].theirMark = nil
        }
        return ids
    }
    /// Keeps a chat from growing without end, oldest first. What this person sent and can still take back is never dropped,
    /// and neither is what came last. The relay keeps a file for 30 days, so after that there's nothing left to take back from it.
    /// Returns files that nothing points to any more.
    mutating func trim(_ now: Date = .now) -> [UUID?] {
        var bytes = notes.reduce(0) { $0 + $1.cost }, extra = notes.count - Self.maxNotes; guard extra > 0 || bytes > Self.maxBytes else { return [] }; var drop: [UUID?] = []
        // Own thumbnails go first, or many of them would push out everything else.
        var thumbs = notes.reduce(0) { if $1.mine, case .media(let m) = $1.content { $0 + (m.preview?.count ?? 0) } else { $0 } }
        for i in notes.indices where thumbs > Self.maxBytes / 2 { if notes[i].mine, case .media(var m) = notes[i].content, let p = m.preview { thumbs -= p.count; bytes -= p.count; m.preview = nil; notes[i].content = .media(m) } }
        let last = Set(notes.suffix(20).map(\.id))
        notes.removeAll { n in
            guard extra > 0 || bytes > Self.maxBytes, !last.contains(n.id) else { return false }
            if case .media(let m) = n.content { if n.mine, m.owner != nil, now.timeIntervalSince(n.at) < 31 * 86_400 { return false }; drop.append(m.local) }
            extra -= 1; bytes -= n.cost; return true
        }
        return drop
    }
}

/// The owner's side: their picture, name, status and own stickers, for all their chats.
struct ChatMe: Codable, Sendable {
    var profile = ChatProfile()
    var statuses: [Posted] = []
    var stickers: [Data] = []
    /// They have read that a second camera always works.
    var warned = false
    /// Which kinds of thing they have been warned about before sending: photo, video, voice, mixed.
    var warnedKinds: [String]? = nil
    var agreed = false
    /// Card ids of people who may not start a chat again.
    var blocked: [Data] = []
    struct Posted: Codable, Identifiable, Sendable { let status: ChatStatus, to: Set<UUID>; var id: UUID { status.id } } }

/// Chats are sealed files of their own. They are never part of a backup: an old copy of a chat's keys must not come back to life,
/// and what someone took back must not either.
struct ChatFiles: Sendable {
    let directory: URL
    private let key: SymmetricKey, vault: UUID
    init(_ files: VaultFiles, _ session: VaultSession) throws {
        directory = files.directory.appending(path: "chats"); key = session.key("chats"); vault = session.vaultID
        try FileManager.default.createDirectory(at: directory.appending(path: "media"), withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete]); var u = directory, v = URLResourceValues(); v.isExcludedFromBackup = true; try? u.setResourceValues(v)
    }
    private func url(_ n: String) -> URL { directory.appending(path: n) }
    private func aad(_ n: String) -> Data { Data("foldlatch/1/chat-file|\(vault.uuidString)|\(n)".utf8) }
    private func write(_ v: some Encodable, _ n: String) throws { try Seal.seal(Padding.wrap(JSONEncoder().encode(v)), key, aad: aad(n)).write(to: url(n), options: [.atomic, .completeFileProtection]) }
    private func read<T: Decodable>(_ n: String, _ t: T.Type) throws -> T { try JSONDecoder().decode(T.self, from: Padding.unwrap(Seal.open(Data(contentsOf: url(n)), key, aad: aad(n)))) }
    func save(_ t: Talk) throws { try write(t, "talk-" + t.id.uuidString) }
    func save(_ m: ChatMe) throws { try write(m, "me") }
    func me() -> ChatMe { (try? read("me", ChatMe.self)) ?? ChatMe() }
    func talks() -> [Talk] { ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).filter { $0.hasPrefix("talk-") }.compactMap { try? read($0, Talk.self) } }
    func remove(_ t: Talk) { try? FileManager.default.removeItem(at: url("talk-" + t.id.uuidString)); for n in t.notes { if case .media(let m) = n.content { drop(m.local) } } }
    private func media(_ id: UUID) -> URL { directory.appending(path: "media/\(id.uuidString)") }
    func keep(_ d: Data) throws -> UUID { let id = UUID(); _ = try BlobCipher.encrypt(d, to: media(id), id: id, key: key); return id }
    func kept(_ id: UUID) throws -> Data { try BlobReader(url: media(id), id: id, key: key).readAll() }
    /// Deletes kept files that no chat knows, left by a crash. Does nothing if a chat can't be read, because its files would look lost too.
    func sweep(_ known: [Talk]) {
        guard ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).filter({ $0.hasPrefix("talk-") }).count == known.count else { return }
        let used = Set(known.flatMap(\.notes).compactMap { if case .media(let m) = $0.content { m.local?.uuidString } else { nil } }), all = (try? FileManager.default.contentsOfDirectory(atPath: directory.appending(path: "media").path)) ?? []
        for n in all where !used.contains(n) { try? FileManager.default.removeItem(at: directory.appending(path: "media/" + n)) }
    }
    func drop(_ id: UUID?) { if let id { try? FileManager.default.removeItem(at: media(id)) } }
}
