import AVFoundation
import CryptoKit
import Foundation
import UniformTypeIdentifiers

/// A link this vault made, kept so it can be sent again, checked or stopped.
struct LinkRecord: Codable, Identifiable, Hashable, Sendable {
    let id: String, secret: String, owner: String, server: URL
    let title: String, people: [String], created: Date
    var expires: Date
    let once: Bool, hasPassword: Bool
    /// Kept in the encrypted vault index so the owner can pass it on later. Never sent to the server.
    var password: String? = nil
    /// What went in it, for the history.
    var names: [String]? = nil
    /// The vault items sent, so the history can show them. Only ids: the files stay where they are.
    var items: [UUID]? = nil
    /// The key is after "#", a part of a link that browsers never send.
    var link: String { "\(server.absoluteString)/s/\(id)#\(hasPassword ? "p." : "")\(secret)" }
}

/// Shares by link. Items are sealed on the phone with a key that exists only in the link, using AES-256, which a quantum
/// computer doesn't break. The server keeps the sealed copy and emails the one-time code. It is never given the key,
/// and that is why the link goes out through the owner's own mail or messages.
enum LinkShare {
    static let partSize = 4 << 20, maxParts = 26, maxPeople = 10
    static var server: URL? {
        #if DEBUG
        return URL(string: ProcessInfo.processInfo.environment["FOLDLATCH_LINK_SERVER"] ?? "http://localhost:8787")
        #else
        // Set once the service is running. Until then the feature isn't offered.
        return (Bundle.main.object(forInfoDictionaryKey: "FoldlatchLinkServer") as? String).flatMap { $0.hasPrefix("https://") ? URL(string: $0) : nil }
        #endif
    }

    struct File: Codable, Equatable { let name: String, type: String, size: Int }
    struct Detail: Codable { let name: String, value: String, secret: Bool, long: Bool }
    struct Card: Codable { let title: String, fields: [Detail] }
    struct List: Codable { var from: String, files: [File], records: [Card] }
    struct Options { var people: [String], lifetime: TimeInterval, once = false, password = "" }

    /// Why a link can't be made with this password, or nil when it can. Passwords, cards and other records always need one:
    /// without it, the link and one opened inbox would be enough. One that's easy to guess protects nothing, so it's refused too.
    enum Weakness { case missing, guessable }
    static func weakness(of password: String, records: Bool) -> Weakness? {
        if password.isEmpty { return records ? .missing : nil }
        return password.count < 8 || PasswordStrength.of(password) == .weak ? .guessable : nil
    }

    // MARK: Sealing

    struct Keys { let content: SymmetricKey, access: String
        /// Sent before the first part. The page checks it, so one link can't be made to show different people different things.
        let commit: Data }
    static func keys(secret: Data, id: String, password: String) throws -> Keys {
        let salt = Data(id.utf8); var material = secret
        if !password.isEmpty { material += try KeyDerivation.pbkdf2(password.precomposedStringWithCompatibilityMapping, salt: Data("foldlatch/1/link-password|\(id)".utf8), iterations: KeyDerivation.iterations) }
        return Keys(content: KeyDerivation.hkdf(material, salt: salt, info: "foldlatch/1/link-content"), access: KeyDerivation.hkdf(secret, salt: salt, info: "foldlatch/1/link-access").bytes.base64URL, commit: KeyDerivation.hkdf(material, salt: salt, info: "foldlatch/1/link-commit").bytes)
    }
    /// Part n uses nonce n, which is safe because each link has its own key. The id, position and count are authenticated.
    static func seal(_ part: Data, _ n: Int, of count: Int, id: String, key: SymmetricKey) throws -> Data {
        let b = try AES.GCM.seal(part, using: key, nonce: BlobCipher.nonce(n), authenticating: Data("foldlatch/1/link|\(id)|\(n)|\(count)".utf8)); return b.ciphertext + b.tag
    }

    /// The list and the files as one stream, read a part at a time so large videos don't fill memory.
    struct Payload {
        let head: Data, files: [URL], length: Int, total: Int
        init(_ list: List, files: [URL]) throws {
            let json = try JSONEncoder().encode(list); var h = Data(); h.appendInt(UInt32(json.count)); head = h + json; self.files = files
            length = head.count + list.files.reduce(0) { $0 + $1.size }; total = Padding.size(length)
        }
        var count: Int { (total + LinkShare.partSize - 1) / LinkShare.partSize }
        func forEachPart(_ body: (Int, Data) async throws -> Void) async throws {
            var rest = head, n = 0
            for f in files {
                let h = try FileHandle(forReadingFrom: f); defer { try? h.close() }
                while true {
                    if rest.count >= LinkShare.partSize { try await body(n, rest.prefix(LinkShare.partSize)); rest = Data(rest.dropFirst(LinkShare.partSize)); n += 1; continue }
                    guard let d = try h.read(upToCount: LinkShare.partSize - rest.count), !d.isEmpty else { break }
                    rest.append(d)
                }
            }
            rest.append(Data(count: total - length))
            while !rest.isEmpty { try await body(n, rest.prefix(LinkShare.partSize)); rest = Data(rest.dropFirst(LinkShare.partSize)); n += 1 }
            guard n == count else { throw VaultError.damaged }
        }
    }

    // MARK: Preparing copies

    /// Copies for a browser: photos as JPEG and videos as MP4, both without place, camera or date details.
    @MainActor static func prepare(_ items: [VaultItem], in store: VaultStore, folder: URL) async throws -> ([File], [URL]) {
        var out: [File] = [], urls: [URL] = []; let files = store.files
        for i in items where !i.isRestricted {
            guard !store.isClosing else { throw VaultError.closed }
            let base = (i.filename as NSString).deletingPathExtension, to = folder.appending(path: UUID().uuidString), blob = i.blobID
            var name = i.filename, type = "application/octet-stream"
            switch i.kind {
            case .photo:
                try await MediaTools.work { () throws -> Void in
                    guard let img = MediaTools.downsample(try files.reader(blob).readAll(), max: 4096), let d = MediaTools.encode(img, type: .jpeg, quality: 0.9) else { throw VaultError.unsupported }
                    try d.write(to: to, options: .completeFileProtection)
                }
                name = base + ".jpg"; type = "image/jpeg"
            case .video:
                let plain = folder.appending(path: UUID().uuidString + "." + (i.utType.preferredFilenameExtension ?? "mov")); defer { try? FileManager.default.removeItem(at: plain) }
                _ = try await Task.detached { try files.reader(blob).copy(to: plain) }.value
                guard let e = AVAssetExportSession(asset: AVURLAsset(url: plain), presetName: AVAssetExportPreset1920x1080) else { throw VaultError.unsupported }
                e.metadataItemFilter = .forSharing(); e.shouldOptimizeForNetworkUse = true
                try await e.export(to: to, as: .mp4); name = base + ".mp4"; type = "video/mp4"
            case .document:
                let bare = try await store.withoutPlace(i, in: folder)?.reader
                _ = try await Task.detached { try (bare ?? files.reader(blob)).copy(to: to) }.value
            }
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: to.path)
            out.append(.init(name: String(name.prefix(120)), type: type, size: try to.fileSize())); urls.append(to)
        }
        return (out, urls)
    }
    static func card(_ r: PrivateRecord) -> Card {
        // A one-time-code setup key would let the reader make codes for ever, and a card's PIN or security code is never needed. They stay behind.
        .init(title: r.title.isEmpty ? r.kind.rawValue : r.title, fields: r.fields.filter { !$0.value.isEmpty && $0.style != .code && !((r.kind == .card || r.kind == .bank) && ["PIN", "Security code"].contains($0.label)) }.map { .init(name: $0.label, value: $0.value, secret: $0.secret, long: $0.style == .long) })
    }
    static func isEmail(_ s: String) -> Bool { s.count <= 254 && s.range(of: #"^[^\s@<>"',;:\\]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$"#, options: .regularExpression) != nil }

    // MARK: Server

    private struct Made: Decodable { let owner: String, expires: Double }
    struct Status: Decodable, Equatable { let expires: Double, opened: [Double], used: Bool; var undelivered: Int? = nil, asked: Int? = nil, strangers: Int? = nil, loaded: Int? = nil }

    @MainActor static func create(items: [VaultItem], records: [PrivateRecord], options o: Options, in store: VaultStore, server: URL? = LinkShare.server, step: @escaping @MainActor (Double) -> Void = { _ in }) async throws -> LinkRecord {
        guard let server else { throw VaultError.offline }
        guard weakness(of: o.password, records: !records.isEmpty) == nil else { throw VaultError.weakLinkPassword }
        let people = o.people.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        guard !people.isEmpty, people.count <= maxPeople, people.allSatisfy(isEmail) else { throw VaultError.badEmail }
        store.beginWork(); defer { store.endWork() }
        let work = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString); defer { try? FileManager.default.removeItem(at: work) }
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
        let (list, files) = try await prepare(items, in: store, folder: work)
        guard !list.isEmpty || !records.isEmpty else { throw VaultError.unsupported }
        let payload = try Payload(.init(from: store.index.displayName, files: list, records: records.map(card)), files: files)
        guard payload.count <= maxParts else { throw VaultError.tooBig }
        let id = Data.random(16).base64URL, secret = Data.random(32), k = try await Task.detached { try keys(secret: secret, id: id, password: o.password) }.value
        let made = try JSONDecoder().decode(Made.self, from: await send("POST", server, id, body: JSONSerialization.data(withJSONObject: ["access": k.access, "emails": people, "lifetime": o.lifetime * 1000, "once": o.once, "parts": payload.count])))
        do {
            try await payload.forEachPart { n, d in
                guard !store.isClosing else { throw VaultError.closed }
                _ = try await send("PUT", server, id + "/parts/\(n)", body: (n == 0 ? k.commit : Data()) + seal(d, n, of: payload.count, id: id, key: k.content), token: made.owner); step(Double(n + 1) / Double(payload.count))
            }
            let names = items.map(\.filename) + records.map(\.title), title = names.count == 1 ? names[0] : "\(names.count) things"
            let r = LinkRecord(id: id, secret: secret.base64URL, owner: made.owner, server: server, title: title, people: people, created: .now, expires: Date(timeIntervalSince1970: made.expires / 1000), once: o.once, hasPassword: !o.password.isEmpty, password: o.password.isEmpty ? nil : o.password, names: Array(names.prefix(100)), items: items.map(\.id))
            try store.update { $0.links = [r] + ($0.links ?? []); $0.activity = VaultEvent.adding(.shared, r.title, to: $0.activity ?? []) }
            return r
        } catch { _ = try? await send("DELETE", server, id, token: made.owner); throw error }
    }
    /// Nil once the link has ended.
    static func status(_ l: LinkRecord) async throws -> Status? { do { return try JSONDecoder().decode(Status.self, from: await send("GET", l.server, l.id, token: l.owner)) } catch VaultError.notFound { return nil } }
    @MainActor static func stop(_ l: LinkRecord, in store: VaultStore) async throws {
        do { _ = try await send("DELETE", l.server, l.id, token: l.owner) } catch VaultError.notFound {}
        try store.update { $0.links?.removeAll { $0.id == l.id }; $0.activity = VaultEvent.adding(.stopped, l.title, to: $0.activity ?? []) }
    }
    private static func send(_ method: String, _ server: URL, _ path: String, body: Data? = nil, token: String? = nil) async throws -> Data {
        var r = URLRequest(url: server.appending(path: "api/shares/\(path)")); r.httpMethod = method; r.httpBody = body; r.timeoutInterval = 60; r.httpShouldHandleCookies = false; r.cachePolicy = .reloadIgnoringLocalCacheData
        if let token { r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let s = URLSession(configuration: .ephemeral); defer { s.finishTasksAndInvalidate() }
        guard let (d, a) = try? await s.data(for: r), let h = a as? HTTPURLResponse else { throw VaultError.offline }
        switch h.statusCode { case 200..<300: return d; case 404: throw VaultError.notFound; case 413: throw VaultError.tooBig; case 429: throw VaultError.lockedOut; case 507: throw VaultError.chatBusy; default: throw VaultError.offline }
    }
}

extension Data {
    init?(base64URL s: String) { let t = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/"); self.init(base64Encoded: t + String(repeating: "=", count: (4 - t.count % 4) % 4)) }
    var base64URL: String { base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
}
