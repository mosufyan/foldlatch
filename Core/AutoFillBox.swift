import CryptoKit
import Foundation
import LocalAuthentication

/// What the AutoFill extension may see: a separate sealed copy of the logins the owner allows, and nothing else.
/// Its key sits in the Keychain behind the enrolled face, so every use asks for it. The extension never has the vault's key or PIN.
enum AutoFillBox {
    static let group = "group.com.foldlatch.app"
    private static let account = "autofill", aad = Data("foldlatch/1/autofill".utf8)
    struct Login: Codable, Identifiable, Hashable, Sendable { let id: UUID, title: String, hosts: [String], username: String, password: String, code: String?; var passkeys: [Passkey]? }

    private static var file: URL? { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?.appending(path: "autofill.bin") }
    private static func query() -> [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: "com.foldlatch.autofill", kSecAttrAccount: account, kSecAttrAccessGroup: group, kSecUseDataProtectionKeychain: true] }

    /// Lets the extension seal new logins that only the opened vault can read. It is a public key, so it needs no face.
    private static func inboxQuery() -> [CFString: Any] { var q = query(); q[kSecAttrAccount] = "inbox"; return q }

    static func enable(_ key: Data, inbox: Data) throws {
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .biometryCurrentSet, nil) else { throw VaultError.unsupported }
        SecItemDelete(query() as CFDictionary); var q = query(); q[kSecValueData] = key; q[kSecAttrAccessControl] = access
        let s = SecItemAdd(q as CFDictionary, nil); guard s == errSecSuccess else { throw VaultError.keychain(s) }
        SecItemDelete(inboxQuery() as CFDictionary); var p = inboxQuery(); p[kSecValueData] = inbox; p[kSecAttrAccessible] = kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly
        let t = SecItemAdd(p as CFDictionary, nil); guard t == errSecSuccess else { throw VaultError.keychain(t) }
    }
    static func disable() { SecItemDelete(query() as CFDictionary); SecItemDelete(inboxQuery() as CFDictionary); folder.map { try? FileManager.default.removeItem(at: $0) }; file.map { try? FileManager.default.removeItem(at: $0) }; cardFile.map { try? FileManager.default.removeItem(at: $0) } }
    static func seal(_ logins: [Login], _ key: Data) throws -> Data { try Seal.seal(Padding.wrap(JSONEncoder().encode(logins)), SymmetricKey(data: key), aad: aad) }
    static func open(_ d: Data, _ key: Data) throws -> [Login] { try JSONDecoder().decode([Login].self, from: Padding.unwrap(Seal.open(d, SymmetricKey(data: key), aad: aad))) }
    static func write(_ logins: [Login], _ key: Data) throws { guard let file else { throw VaultError.unsupported }; try seal(logins, key).write(to: file, options: [.atomic, .completeFileProtection]) }

    // MARK: Logins saved from Safari and other apps

    /// One "save this password?" that was accepted, or a suggested password that was filled in and not confirmed yet.
    struct Saved: Codable, Equatable, Sendable {
        var id = UUID(), date = Date.now
        var host: String, username: String, password: String, title: String?, session: String, pending: Bool, updates: UUID?
        var passkey: Passkey?
    }
    private static let savedInfo = "foldlatch/1/saved-login"
    private static var folder: URL? { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?.appending(path: "saved") }
    static var isOn: Bool { publicKey != nil }
    private static var publicKey: Data? { var q = inboxQuery(), out: CFTypeRef?; q[kSecReturnData] = true; return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil }

    static func keep(_ s: Saved) throws {
        guard let folder, let publicKey else { throw VaultError.unsupported }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try PQBox.seal(JSONEncoder().encode(s), to: publicKey, info: savedInfo).write(to: folder.appending(path: s.id.uuidString), options: [.atomic, .completeFileProtection])
    }
    static func saved(_ key: XWingMLKEM768X25519.PrivateKey) -> [(URL, Saved)] {
        guard let folder else { return [] }
        return ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).compactMap { u in
            guard let d = try? Data(contentsOf: u), let p = try? PQBox.open(d, with: key, info: savedInfo), let s = try? JSONDecoder().decode(Saved.self, from: p) else { return nil }
            return (u, s)
        }
    }

    // MARK: Cards, only if the owner turns them on

    /// A card the owner allowed. iOS never sees these. They are inserted one detail at a time, after a face, into a box the owner tapped.
    struct Card: Codable, Identifiable, Hashable, Sendable { let id: UUID, title: String, name: String, number: String, expires: String, code: String }
    private static let cardAAD = Data("foldlatch/1/autofill-cards".utf8)
    private static var cardFile: URL? { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?.appending(path: "cards.bin") }
    /// No cards means no file at all, so turning them off leaves nothing behind.
    static func writeCards(_ cards: [Card], _ key: Data) throws {
        guard let cardFile else { throw VaultError.unsupported }
        if cards.isEmpty { try? FileManager.default.removeItem(at: cardFile); return }
        try Seal.seal(Padding.wrap(JSONEncoder().encode(cards)), SymmetricKey(data: key), aad: cardAAD).write(to: cardFile, options: [.atomic, .completeFileProtection])
    }
    static func openCards(_ d: Data, _ key: Data) throws -> [Card] { try JSONDecoder().decode([Card].self, from: Padding.unwrap(Seal.open(d, SymmetricKey(data: key), aad: cardAAD))) }

    /// What a payment form might ask for, in the order forms ask. Empty details are left out.
    static func details(_ c: Card) -> [(label: String, value: String, secret: Bool)] {
        var out: [(String, String, Bool)] = [("Card number", c.number.filter(\.isNumber), true), ("Name on card", c.name.trimmingCharacters(in: .whitespaces), false)]
        if let (m, y) = expiry(c.expires) { out += [("Expiry date", String(format: "%02d/%02d", m, y % 100), false), ("Expiry month", String(format: "%02d", m), false), ("Expiry year", String(y), false)] }
        else { out.append(("Expiry date", c.expires.trimmingCharacters(in: .whitespaces), false)) }
        out.append(("Security code", c.code.filter(\.isNumber), true))
        return out.filter { !$0.1.isEmpty }
    }
    /// Reads 12/29, 12/2029, 12-29, 2029-12 and 2029-12-31. Anything else is offered as typed.
    static func expiry(_ s: String) -> (Int, Int)? {
        let parts = s.split(whereSeparator: { !$0.isNumber }).map(String.init); guard parts.count >= 2, let a = Int(parts[0]), let b = Int(parts[1]) else { return nil }
        let (m, y) = parts[0].count == 4 ? (b, a) : (a, b < 100 ? 2000 + b : b)
        return (1...12).contains(m) && (2000...2199).contains(y) ? (m, y) : nil
    }
    static func lastFour(_ c: Card) -> String { String(c.number.filter(\.isNumber).suffix(4)) }

    struct Opened: Sendable { let key: Data; var logins: [Login]; var cards: [Card] = [] }
    static func unlock() async throws -> Opened {
        let c = LAContext(); c.localizedFallbackTitle = ""
        guard try await c.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: "Fill in from your vault") else { throw VaultError.wrongPIN }
        return try await Task.detached {
            var q = query(), out: CFTypeRef?; q[kSecReturnData] = true; q[kSecUseAuthenticationContext] = c
            let s = SecItemCopyMatching(q as CFDictionary, &out); guard s == errSecSuccess, let key = out as? Data, let file else { throw VaultError.keychain(s) }
            let cards = try cardFile.flatMap { try? Data(contentsOf: $0) }.map { try openCards($0, key) } ?? []
            return try Opened(key: key, logins: open(Data(contentsOf: file), key), cards: cards)
        }.value
    }

    /// The exact host, ignoring only "www.". Anything else, or no host at all, gives nil and then matches nothing.
    static func host(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !t.isEmpty, let c = URLComponents(string: t.contains("://") ? t : "https://" + t), let h = c.host, c.user == nil, h.contains("."), !h.hasPrefix("."), !h.hasSuffix(".") else { return nil }
        return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    }
    /// A site's name as it is safe to show: one with letters from other alphabets is written in its xn-- form,
    /// because "аpple.com" with a Cyrillic а looks exactly like the real one.
    static func shown(_ host: String) -> String {
        guard !host.allSatisfy(\.isASCII) else { return host }
        return URLComponents(string: "https://" + host)?.encodedHost.flatMap { $0.allSatisfy(\.isASCII) ? $0 : nil } ?? "an address written to look like another"
    }
    /// Nothing is filled into, or saved from, a page that anyone on the network could have changed.
    static func secureHost(_ s: String) -> String? { s.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("http://") ? nil : host(s) }
    /// Never by "contains" or "ends with": evil-example.com, example.com.evil.org and a sub-site someone else controls must all miss.
    static func matches(_ all: [Login], asking: [String]) -> [Login] {
        let hosts = Set(asking.compactMap(secureHost)); return hosts.isEmpty ? [] : all.filter { !hosts.isDisjoint(with: $0.hosts) }
    }
}
