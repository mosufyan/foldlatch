import CryptoKit
import Foundation

/// Gives every message its own key and forgets it afterwards. This is the published double ratchet, with each key exchange done by a
/// hybrid KEM (X-Wing: ML-KEM-768 and X25519) instead of plain Diffie-Hellman, as described by Alwen, Coretti and Dodis, "The Double
/// Ratchet" (2019). So a stolen phone doesn't reveal old messages, a break heals after a reply, and a quantum computer doesn't change that.
struct Ratchet: Codable, Sendable, Equatable {
    struct Chain: Codable, Sendable, Equatable {
        var key: Data, n: UInt32 = 0
        mutating func next() -> SymmetricKey { let k = SymmetricKey(data: key), m = KeyDerivation.hkdf(k, info: "foldlatch/1/chat-message"); key = KeyDerivation.hkdf(k, info: "foldlatch/1/chat-chain").bytes; n += 1; return m }
    }
    struct Skipped: Codable, Sendable, Equatable { let turn: Data, n: UInt32, key: Data, at: Date }
    private struct Head { let n: UInt32, before: UInt32, pub: Data, ct: Data, raw: Data }
    static let maxSkip: UInt32 = 1000, keepSkipped = 2000, keepDays = 31.0

    private var root: Data
    private var mine: Data?
    private var theirs: Data?
    private var sending: Chain?
    private var receiving: Chain?
    private var pub = Data(), ct = Data(), before: UInt32 = 0
    private var mustTurn: Bool
    private var skipped: [Skipped] = []
    /// Hides the ratchet's own details from the relay, which then sees nothing but random bytes.
    private let outside: Data, inside: Data
    let words: [String]

    /// secret: what both phones worked out from the invitation. first: the one who accepted, and so writes first.
    init(secret: SymmetricKey, first: Bool, mine: Data? = nil, theirs: Data? = nil, pub: Data) {
        func k(_ s: String) -> Data { KeyDerivation.hkdf(secret, info: "foldlatch/1/chat-" + s).bytes }
        root = k("root"); self.mine = mine; self.theirs = theirs; mustTurn = !first; self.pub = first ? pub : Data()
        if first { sending = .init(key: k("first")) } else { receiving = .init(key: k("first")) }
        let w = k("words"); words = (0..<4).map { KnownPerson.words[Int(w.int(at: $0 * 4, as: UInt32.self)) % KnownPerson.words.count] }
        outside = k(first ? "wrap-a" : "wrap-b"); inside = k(first ? "wrap-b" : "wrap-a")
    }
    private static func turn(_ root: Data, _ shared: SymmetricKey) -> (Data, Chain) {
        let b = HKDF<SHA512>.deriveKey(inputKeyMaterial: shared, salt: root, info: Data("foldlatch/1/chat-turn".utf8), outputByteCount: 64).bytes; return (Data(b.prefix(32)), .init(key: Data(b.suffix(32))))
    }

    mutating func seal(_ message: Data) throws -> Data {
        if mustTurn {
            guard let t = theirs else { throw VaultError.damaged }
            let e = try XWingMLKEM768X25519.PublicKey(rawRepresentation: t).encapsulate(), new = try XWingMLKEM768X25519.PrivateKey()
            before = sending?.n ?? 0; let (r, c) = Self.turn(root, e.sharedSecret); root = r; sending = c; mine = new.seedRepresentation; pub = new.publicKey.rawRepresentation; ct = e.encapsulated; mustTurn = false
        }
        guard var c = sending else { throw VaultError.damaged }
        var h = Data(); h.appendInt(c.n); h.appendInt(before); h.appendInt(UInt16(pub.count)); h += pub; h.appendInt(UInt16(ct.count)); h += ct
        let k = c.next(); sending = c
        return try Seal.seal(h + Seal.seal(Padding.wrap(message), k, aad: h), .init(data: outside), aad: Data("foldlatch/1/chat-wrap".utf8))
    }
    /// Changes nothing if the message turns out to be false, repeated or damaged.
    mutating func open(_ sealed: Data, now: Date = .now) throws -> Data {
        let d = try Seal.open(sealed, .init(data: inside), aad: Data("foldlatch/1/chat-wrap".utf8)), h = try Self.head(d), body = Data(d.dropFirst(h.raw.count)); var next = self
        let k = try next.key(for: h, now: now), plain = try Padding.unwrap(Seal.open(body, k, aad: h.raw)); self = next; return plain
    }
    private static func head(_ d: Data) throws -> Head {
        guard d.count > 12 else { throw VaultError.damaged }; let a = Int(d.int(at: 8, as: UInt16.self)); guard d.count > 12 + a else { throw VaultError.damaged }
        let b = Int(d.int(at: 10 + a, as: UInt16.self)); guard d.count > 12 + a + b else { throw VaultError.damaged }
        return .init(n: d.int(at: 0, as: UInt32.self), before: d.int(at: 4, as: UInt32.self), pub: Data(d[(10)..<(10 + a)]), ct: Data(d[(12 + a)..<(12 + a + b)]), raw: Data(d.prefix(12 + a + b)))
    }
    private mutating func key(for h: Head, now: Date) throws -> SymmetricKey {
        skipped.removeAll { now.timeIntervalSince($0.at) > Self.keepDays * 86_400 }
        let turn = Data(SHA256.hash(data: h.pub)); if let i = skipped.firstIndex(where: { $0.turn == turn && $0.n == h.n }) { return SymmetricKey(data: skipped.remove(at: i).key) }
        if h.pub != theirs {
            // A key that can't be used is refused here. Accepted, it would stop this phone from ever sealing again, even a goodbye.
            guard let m = mine, !h.ct.isEmpty, (try? XWingMLKEM768X25519.PublicKey(rawRepresentation: h.pub).encapsulate()) != nil else { throw VaultError.damaged }
            try skip(to: h.before, now: now); let shared = try XWingMLKEM768X25519.PrivateKey(seedRepresentation: m, publicKey: nil).decapsulate(h.ct)
            let (r, c) = Self.turn(root, shared); root = r; receiving = c; theirs = h.pub; mustTurn = true
        }
        try skip(to: h.n, now: now); guard var c = receiving, c.n == h.n else { throw VaultError.damaged }; let k = c.next(); receiving = c; return k
    }
    /// Keeps the keys of messages that are still on their way.
    private mutating func skip(to n: UInt32, now: Date) throws {
        guard var c = receiving else { return }; guard n <= c.n || n - c.n <= Self.maxSkip else { throw VaultError.damaged }
        let turn = Data(SHA256.hash(data: theirs ?? Data())); while c.n < n { let at = c.n; skipped.append(.init(turn: turn, n: at, key: c.next().bytes, at: now)) }
        receiving = c; if skipped.count > Self.keepSkipped { skipped.removeFirst(skipped.count - Self.keepSkipped) }
    }
}

/// Where to leave messages for someone: a mailbox on the relay, and the key that may write to it.
struct ChatAddress: Codable, Sendable, Equatable { let id: String, write: String }

/// Starting a chat. Ben makes an invitation, Ana accepts it, and both phones reach the same secret. The relay stores the invitation sealed,
/// and the key to it is only in the code or link. Both sides sign, and the code names the inviter's own card, so nobody can step in between.
enum ChatStart {
    struct Invitation: Codable, Sendable { let card: ContactCard, prekey: Data, address: ChatAddress, made: Date }
    struct Hello: Codable, Sendable { let card: ContactCard, address: ChatAddress, first: Data, second: Data, pub: Data }
    private struct Signed: Codable { let body: Data, signature: Data }
    /// What's in the code or link: 16 bytes of address, a 32-byte key and the inviter's 32-byte card id.
    struct Ticket: Equatable, Identifiable, Sendable {
        let id: Data, key: Data, card: Data
        static let start = "foldlatch://invite#"
        var link: String { Self.start + (id + key + card).base64URL }
        init(id: Data, key: Data, card: Data) { self.id = id; self.key = key; self.card = card }
        /// The same ticket behind an ordinary web address, which messaging apps make tappable. What follows the # is never sent to the server.
        func web(_ server: URL) -> String { server.appending(path: "i").absoluteString + "#" + link.dropFirst(Self.start.count) }
        /// Finds the invitation anywhere in pasted text, such as the whole "Join me…" message, as a web link or an app link.
        init?(_ s: String, server: URL) {
            let w = server.appending(path: "i").absoluteString + "#"
            for prefix in [w, Self.start] {
                var rest = s[...]
                while let r = rest.range(of: prefix) {
                    let token = rest[r.upperBound...].prefix { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
                    if let t = Self(Self.start + token), token.allSatisfy(\.isASCII) { self = t; return }
                    rest = rest[r.upperBound...]
                }
            }
            return nil
        }
        init?(_ s: String) { guard s.hasPrefix(Self.start), let d = Data(base64URL: String(s.dropFirst(Self.start.count))), d.count == 80 else { return nil }; id = Data(d.prefix(16)); key = Data(d[16..<48]); card = Data(d.suffix(32)) }
        var take: String { KeyDerivation.hkdf(key, info: "foldlatch/1/chat-take").bytes.base64URL }
    }

    static func invite(_ i: Identity, name: String, address: ChatAddress, now: Date = .now) throws -> (ticket: Ticket, box: Data, prekey: Data, raw: Data) {
        let card = try i.card(name: name), pre = try XWingMLKEM768X25519.PrivateKey(), t = Ticket(id: .random(16), key: .random(32), card: card.id)
        let body = try JSONEncoder().encode(Invitation(card: card, prekey: pre.publicKey.rawRepresentation, address: address, made: now))
        let signed = try JSONEncoder().encode(Signed(body: body, signature: i.sign(body, Data("foldlatch/1/chat-invite".utf8)))); return (t, try Seal.seal(Padding.wrap(signed), .init(data: t.key), aad: t.id + t.card), pre.seedRepresentation, body)
    }
    static func read(_ box: Data, _ t: Ticket) throws -> (Invitation, Data) {
        let d = try Padding.unwrap(Seal.open(box, .init(data: t.key), aad: t.id + t.card)); guard let s = try? JSONDecoder().decode(Signed.self, from: d), let v = try? JSONDecoder().decode(Invitation.self, from: s.body) else { throw VaultError.unsupported }
        let card = try ContactCard.decode(JSONEncoder().encode(v.card)); guard card.id == t.card, card.signed(s.body, s.signature, Data("foldlatch/1/chat-invite".utf8)), good(v.address) else { throw VaultError.badSignature }
        return (.init(card: card, prekey: v.prekey, address: v.address, made: v.made), s.body)
    }
    static func good(_ a: ChatAddress) -> Bool { Data(base64URL: a.id)?.count == 16 && Data(base64URL: a.write)?.count == 32 && a.id.count == 22 && a.write.count == 43 }
    private static func secret(_ a: SymmetricKey, _ b: SymmetricKey, _ invitation: Data, _ card: Data) -> SymmetricKey { KeyDerivation.hkdf(a.bytes + b.bytes, salt: Data(SHA512.hash(data: invitation + card)), info: "foldlatch/1/chat-start") }

    /// Two secrets: one only the inviter's own long-term key can open, and one from a key made for this invitation alone and then deleted.
    static func accept(_ v: Invitation, _ raw: Data, _ i: Identity, name: String, address: ChatAddress) throws -> (Ratchet, Data) {
        let me = try i.card(name: name), a = try XWingMLKEM768X25519.PublicKey(rawRepresentation: v.card.agreementKey).encapsulate(), b = try XWingMLKEM768X25519.PublicKey(rawRepresentation: v.prekey).encapsulate(), mine = try XWingMLKEM768X25519.PrivateKey()
        let body = try JSONEncoder().encode(Hello(card: me, address: address, first: a.encapsulated, second: b.encapsulated, pub: mine.publicKey.rawRepresentation)), sig = try i.sign(body + Data(SHA512.hash(data: raw)), Data("foldlatch/1/chat-hello".utf8))
        return (Ratchet(secret: secret(a.sharedSecret, b.sharedSecret, raw, me.id), first: true, mine: mine.seedRepresentation, theirs: nil, pub: mine.publicKey.rawRepresentation), try PQBox.seal(JSONEncoder().encode(Signed(body: body, signature: sig)), to: v.prekey, info: "foldlatch/1/chat-hello"))
    }
    static func welcome(_ sealed: Data, _ i: Identity, prekey: Data, invitation raw: Data) throws -> (Ratchet, Hello) {
        guard let ours = try? JSONDecoder().decode(Invitation.self, from: raw), ours.card.id == (try i.card(name: "").id) else { throw VaultError.notForYou }
        let pre = try XWingMLKEM768X25519.PrivateKey(seedRepresentation: prekey, publicKey: nil), d = try PQBox.open(sealed, with: pre, info: "foldlatch/1/chat-hello"); guard let s = try? JSONDecoder().decode(Signed.self, from: d), let h = try? JSONDecoder().decode(Hello.self, from: s.body) else { throw VaultError.unsupported }
        let card = try ContactCard.decode(JSONEncoder().encode(h.card)); guard card.signed(s.body + Data(SHA512.hash(data: raw)), s.signature, Data("foldlatch/1/chat-hello".utf8)), good(h.address), (try? XWingMLKEM768X25519.PublicKey(rawRepresentation: h.pub)) != nil else { throw VaultError.badSignature }
        let a = try i.agreement().decapsulate(h.first), b = try pre.decapsulate(h.second)
        return (Ratchet(secret: secret(a, b, raw, card.id), first: false, mine: nil, theirs: h.pub, pub: Data()), .init(card: card, address: h.address, first: h.first, second: h.second, pub: h.pub))
    }
}
