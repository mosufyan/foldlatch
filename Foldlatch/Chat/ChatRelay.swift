import CryptoKit
import Foundation

/// Talks to the relay, which carries sealed data and nothing else. No cookies, no account, nothing that says who is asking.
struct ChatRelay: Sendable {
    let server: URL
    private static let session: URLSession = { let c = URLSessionConfiguration.ephemeral; c.httpCookieStorage = nil; c.urlCache = nil; c.urlCredentialStorage = nil; c.timeoutIntervalForRequest = 40; c.timeoutIntervalForResource = 300; c.httpMaximumConnectionsPerHost = 30; c.httpAdditionalHeaders = ["User-Agent": "Foldlatch", "Accept-Language": "en"]; return URLSession(configuration: c) }()
    static func token() -> String { Data.random(32).base64URL }
    static func address() -> String { Data.random(16).base64URL }

    @discardableResult private func ask(_ method: String, _ path: String, _ token: String? = nil, body: Data? = nil, query: [URLQueryItem] = []) async throws -> Data {
        var u = server.appending(path: "api/chat/\(path)"); if !query.isEmpty { u.append(queryItems: query) }
        var r = URLRequest(url: u); r.httpMethod = method; r.httpBody = body; if let token { r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        guard let (d, h) = try? await Reply.of(r, Self.session) else { try Task.checkCancellation(); throw VaultError.offline }
        switch h.statusCode { case 200..<300: return d; case 404, 410: struct Said: Decodable { let error: String }; throw (try? JSONDecoder().decode(Said.self, from: d)) == nil ? VaultError.offline : .notFound; // only the relay itself can say that something is gone, not a broken server in its place
         case 413: throw VaultError.tooBig; case 403: throw VaultError.notForYou; case 429, 507: throw VaultError.chatBusy; default: throw VaultError.offline }
    }
    private func json(_ o: [String: Any]) throws -> Data { try JSONSerialization.data(withJSONObject: o) }

    func makeBox() async throws -> Talk.Box { let b = Talk.Box(id: Self.address(), read: Self.token(), write: Self.token()); try await ask("POST", "box/\(b.id)", body: json(["read": b.read, "write": b.write])); return b }
    func post(_ d: Data, to a: ChatAddress) async throws { try await ask("POST", "box/\(a.id)/messages", a.write, body: d) }
    func read(_ b: Talk.Box, after: Int, wait: Bool) async throws -> [(n: Int, body: Data)] {
        let d = try await ask("GET", "box/\(b.id)/messages", b.read, query: [.init(name: "after", value: "\(after)")] + (wait ? [.init(name: "wait", value: "1")] : [])); var out: [(Int, Data)] = [], i = 0
        while i + 8 <= d.count { let n = Int(d.int(at: i, as: UInt32.self)), l = Int(d.int(at: i + 4, as: UInt32.self)); guard i + 8 + l <= d.count else { throw VaultError.damaged }; out.append((n, Data(d[(i + 8)..<(i + 8 + l)]))); i += 8 + l }; return out
    }
    func done(_ b: Talk.Box, upTo n: Int) async throws { try await ask("DELETE", "box/\(b.id)/messages/\(n)", b.read) }
    /// True once the mailbox is gone.
    @discardableResult func close(_ id: String, _ token: String) async -> Bool { do { try await ask("DELETE", "box/\(id)", token); return true } catch VaultError.notFound, VaultError.notForYou { return true } catch { return false } } // "not for you": it was closed, and someone made another under its name
    /// True if the mailbox someone reads is no longer there. The key for writing can't read it, so the relay refuses, and that tells the two apart.
    func isGone(_ a: ChatAddress) async -> Bool { do { try await ask("GET", "box/\(a.id)/messages", a.write); return false } catch VaultError.notFound { return true } catch { return false } }

    func putInvite(_ t: ChatStart.Ticket, _ box: Data, cancel: String, minutes: Int) async throws { try await ask("POST", "invite/\(t.id.base64URL)", body: json(["take": t.take, "cancel": cancel, "minutes": minutes, "box": box.base64EncodedString()])) }
    func takeInvite(_ t: ChatStart.Ticket) async throws -> Data { try await ask("POST", "invite/\(t.id.base64URL)/take", t.take) }
    func cancelInvite(_ id: String, _ cancel: String) async { _ = try? await ask("DELETE", "invite/\(id)", cancel) }

    // MARK: Media. Sealed on the phone with a key that only travels inside a chat message.

    static func seal(_ d: Data, _ n: Int, of count: Int, id: String, key: SymmetricKey) throws -> Data { let b = try AES.GCM.seal(d, using: key, nonce: BlobCipher.nonce(n), authenticating: Data("foldlatch/1/chat-media|\(id)|\(n)|\(count)".utf8)); return b.ciphertext + b.tag }
    static func open(_ d: Data, _ n: Int, of count: Int, id: String, key: SymmetricKey) throws -> Data { guard d.count > 16 else { throw VaultError.damaged }; do { return try AES.GCM.open(.init(nonce: BlobCipher.nonce(n), ciphertext: d.dropLast(16), tag: d.suffix(16)), using: key, authenticating: Data("foldlatch/1/chat-media|\(id)|\(n)|\(count)".utf8)) } catch { throw VaultError.damaged } }

    /// `step` hears how much has gone, from 0 to 1.
    func send(_ data: Data, kind: ChatMedia.Kind, rule: ViewRule, now: Date = .now, step: @escaping @MainActor (Double) -> Void = { _ in }) async throws -> ChatMedia {
        let all = Padding.wrap(data), n = (all.count + ChatMedia.partSize - 1) / ChatMedia.partSize; guard n <= ChatMedia.maxParts else { throw VaultError.tooBig }
        let id = Self.address(), key = SymmetricKey(size: .bits256), owner = Self.token(), reader = Self.token(), days = rule.until.map { max(0.01, min(30, $0.timeIntervalSince(now) / 86_400)) } ?? 30
        try await ask("POST", "media/\(id)", body: json(["owner": owner, "reader": reader, "parts": n, "opens": rule.opens.map { $0 as Any } ?? NSNull(), "days": days]))
        do { for i in 0..<n { try await ask("PUT", "media/\(id)/parts/\(i)", owner, body: Self.seal(Data(all[(i * ChatMedia.partSize)..<min(all.count, (i + 1) * ChatMedia.partSize)]), i, of: n, id: id, key: key)); await step(Double(i + 1) / Double(n)) } } catch { await takeBack(id, owner); throw error }
        return ChatMedia(id: id, kind: kind, size: data.count, digest: Data(SHA256.hash(data: data)), parts: n, rule: rule, key: key.bytes, reader: reader, owner: owner)
    }
    /// Uses up one opening, reads everything into memory and tells the relay it's done. With the same session it can be tried again for a few minutes.
    func fetch(_ m: ChatMedia, session s: String = token(), step: @escaping @MainActor (Double) -> Void = { _ in }) async throws -> Data {
        guard let k = m.key, let reader = m.reader, (1...ChatMedia.maxParts).contains(m.parts) else { throw VaultError.notFound }
        try await ask("POST", "media/\(m.id)/open", reader, body: json(["session": s])); var all = Data()
        for i in 0..<m.parts { all += try await Self.open(ask("GET", "media/\(m.id)/parts/\(i)", s), i, of: m.parts, id: m.id, key: .init(data: k)); await step(Double(i + 1) / Double(m.parts)) }
        _ = try? await ask("POST", "media/\(m.id)/close", s); let d = try Padding.unwrap(all); guard d.count == m.size, Data(SHA256.hash(data: d)) == m.digest else { throw VaultError.damaged }; return d
    }
    /// True once the relay no longer has it.
    @discardableResult func takeBack(_ id: String, _ owner: String) async -> Bool { do { try await ask("DELETE", "media/\(id)", owner); return true } catch VaultError.notFound, VaultError.notForYou { return true } catch { return false } }
}

/// Reads an answer and hangs up if it's larger than the relay ever sends, so a false relay can't fill the phone's memory.
private final class Reply: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    static let most = 6 << 20
    private var data = Data()
    private var done: CheckedContinuation<(Data, HTTPURLResponse), Error>?
    static func of(_ r: URLRequest, _ s: URLSession) async throws -> (Data, HTTPURLResponse) {
        let me = Reply(), t = s.dataTask(with: r); t.delegate = me
        return try await withTaskCancellationHandler { try await withCheckedThrowingContinuation { me.done = $0; t.resume() } } onCancel: { t.cancel() }
    }
    func urlSession(_ s: URLSession, dataTask t: URLSessionDataTask, didReceive d: Data) { if data.count + d.count > Self.most { t.cancel() } else { data += d } }
    func urlSession(_ s: URLSession, task t: URLSessionTask, didCompleteWithError e: Error?) { if let h = t.response as? HTTPURLResponse, e == nil { done?.resume(returning: (data, h)) } else { done?.resume(throwing: e ?? URLError(.badServerResponse)) }; done = nil }
}

/// Emergency access on the relay. It holds a box it can't open and releases it after the owner's waiting time.
extension ChatRelay {
    struct TrustState: Decodable, Equatable, Sendable {
        let days: Int, asked: Double?, opens: Double?, refused: Double?
        var askedAt: Date? { asked.map { Date(timeIntervalSince1970: $0 / 1000) } }
        var opensAt: Date? { opens.map { Date(timeIntervalSince1970: $0 / 1000) } }
    }
    private func state(_ d: Data) throws -> TrustState { guard let s = try? JSONDecoder().decode(TrustState.self, from: d) else { throw VaultError.offline }; return s }
    func makeTrust(id: String, owner: String, contact: String, days: Int, box: Data, mail: String?) async throws {
        var o: [String: Any] = ["owner": owner, "contact": contact, "days": days, "box": box.base64EncodedString()]; if let mail { o["mail"] = mail }
        try await ask("POST", "trust/\(id)", body: json(o))
    }
    func trustStatus(_ id: String, owner: String) async throws -> TrustState { try state(await ask("GET", "trust/\(id)", owner)) }
    func refuseTrust(_ id: String, owner: String) async throws -> TrustState { try state(await ask("POST", "trust/\(id)/refuse", owner)) }
    /// True once the relay no longer has it.
    func cancelTrust(_ id: String, owner: String) async -> Bool { do { try await ask("DELETE", "trust/\(id)", owner); return true } catch VaultError.notFound, VaultError.notForYou { return true } catch { return false } }
    func trustAsked(_ id: String, contact: String) async throws -> TrustState { try state(await ask("GET", "trust/\(id)/asked", contact)) }
    func askTrust(_ id: String, contact: String) async throws -> TrustState { try state(await ask("POST", "trust/\(id)/ask", contact)) }
    func openTrust(_ id: String, contact: String) async throws -> Data { try await ask("POST", "trust/\(id)/open", contact) }
}
