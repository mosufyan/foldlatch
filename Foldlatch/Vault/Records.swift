import Foundation

/// Anything kept as text rather than a file: logins, keys, cards, notes.
struct PrivateRecord: Codable, Identifiable, Hashable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable {
        case login, apiKey, token, sshKey, note, card, bank, identity, wifi, server, database, license, membership, wallet, contact
    }
    struct Field: Codable, Hashable, Identifiable, Sendable {
        /// Older records have no style. They are shown as plain text.
        enum Style: String, Codable, Sendable { case text, url, long, code, date }
        var id = UUID(); var label: String; var value = ""; var secret = false; var style: Style?
    }
    struct Change: Codable, Hashable, Sendable { let label: String, value: String, date: Date }
    var id = UUID()
    var kind: Kind
    var title = ""
    var fields: [Field]
    var updatedAt = Date.now
    var tags: [String]?
    var favorite: Bool?
    var archived: Bool?
    /// Set while it waits in Recently Deleted. From then on it counts nowhere else.
    var trashedAt: Date?
    /// Secrets this record used to hold, newest first.
    var history: [Change]?
    /// When this record stops being valid, for reminders.
    var expires: Date?
    /// The shared vault this belongs to, if any.
    var vault: UUID?
    /// False keeps this login out of AutoFill.
    var autofill: Bool?
    /// Passkeys for this login. They never leave in a link or a shared vault.
    var passkeys: [Passkey]?
    /// When the password itself last changed, whatever else was edited since. Older records don't have it.
    var passwordChanged: Date?
    /// Colour of a card or account.
    var tint: Int?

    static func blank(_ kind: Kind) -> PrivateRecord {
        typealias F = (String, Bool, Field.Style?)
        let f: [F] = switch kind {
        case .login: [("Website", false, .url), ("Username", false, nil), ("Password", true, nil), ("One-time code", true, .code), ("Notes", false, .long)]
        case .apiKey: [("Service", false, .url), ("Key ID", false, nil), ("API key", true, nil), ("Secret", true, nil), ("Environment", false, nil), ("Notes", false, .long)]
        case .token: [("Service", false, .url), ("Account", false, nil), ("Token", true, nil), ("Refresh token", true, nil), ("Scopes", false, nil), ("Notes", false, .long)]
        case .sshKey: [("Host", false, nil), ("Username", false, nil), ("Private key", true, .long), ("Public key", false, .long), ("Passphrase", true, nil)]
        case .note: [("Note", false, .long)]
        case .card: [("Type", false, nil), ("Name on card", false, nil), ("Number", true, nil), ("Expires", false, .date), ("Security code", true, nil), ("PIN", true, nil), ("Notes", false, .long)]
        case .bank: [("Bank", false, nil), ("Name on account", false, nil), ("Account number", true, nil), ("Sort or routing number", false, nil), ("IBAN", true, nil), ("SWIFT or BIC", false, nil), ("PIN", true, nil), ("Notes", false, .long)]
        case .identity: [("Full name", false, nil), ("Number", true, nil), ("Issued by", false, nil), ("Expires", false, .date), ("Where the original is", false, nil)]
        case .wifi: [("Network", false, nil), ("Password", true, nil), ("Router address", false, .url), ("Router password", true, nil)]
        case .server: [("Address", false, .url), ("Username", false, nil), ("Password", true, nil), ("Notes", false, .long)]
        case .database: [("Type", false, nil), ("Host", false, nil), ("Port", false, nil), ("Database", false, nil), ("Username", false, nil), ("Password", true, nil), ("Connection string", true, .long)]
        case .license: [("Product", false, nil), ("License key", true, nil), ("Registered to", false, nil), ("Website", false, .url)]
        case .membership: [("Organisation", false, nil), ("Member number", true, nil), ("Expires", false, .date), ("PIN", true, nil)]
        case .wallet: [("Wallet", false, nil), ("Recovery phrase", true, .long), ("Password", true, nil), ("Address", false, nil)]
        case .contact: [("Name", false, nil), ("Phone", false, nil), ("Email", false, nil), ("Address", false, .long)]
        }
        return .init(kind: kind, fields: f.map { .init(label: $0.0, secret: $0.1, style: $0.2) })
    }

    func value(_ label: String) -> String { fields.first { $0.label == label }?.value ?? "" }
    /// The password this record is for: the first one that isn't empty.
    var mainPassword: String? { fields.first { $0.secret && $0.style == nil && !$0.value.isEmpty && $0.label.localizedCaseInsensitiveContains("password") }?.value }
    mutating func set(_ label: String, _ value: String) { if let i = fields.firstIndex(where: { $0.label == label }) { fields[i].value = value } else if !value.isEmpty { fields.append(.init(label: label, value: value)) } }
    /// True when a one-time code typed or changed in this edit can't be read. One brought in from another app that way stays as it is,
    /// so it never stands in the way of changing something else.
    func badCode(since was: PrivateRecord?) -> Bool {
        fields.contains { f in f.style == .code && !f.value.isEmpty && OneTimeCode(f.value) == nil && was?.fields.first { $0.id == f.id }?.value != f.value }
    }
    /// Call before a change that leaves the password alone but moves `updatedAt`. Older records only have that date to go by.
    mutating func keepPasswordDate() { if passwordChanged == nil, mainPassword != nil { passwordChanged = BreachWatch.changed(self) } }
    /// In use: neither archived nor in Recently Deleted.
    var isActive: Bool { archived != true && trashedAt == nil }
    var subtitle: String { for l in ["Username", "Account", "Key ID", "Network", "Host", "Name on card", "Full name", "Bank", "Member number", "Website", "URL", "Server"] { if let f = fields.first(where: { $0.label == l && !$0.secret && !$0.value.isEmpty }) { return f.value } }; return "" }
    var website: String? { fields.first { $0.style == .url && !$0.value.isEmpty }?.value }
    /// "https://www.Example.com/login" and "example.com" both give "example.com".
    static func host(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let h = URLComponents(string: t.contains("://") ? t : "https://" + t)?.host, h.contains(".") || h == "localhost" else { return nil }
        return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    }

    /// Search covers everything except secrets, so a password can't be confirmed by typing guesses over someone's shoulder.
    func matches(_ words: [Substring]) -> Bool {
        let hay = ([title, kind.rawValue] + (tags ?? []) + fields.filter { !$0.secret }.flatMap { [$0.label, $0.value] }).joined(separator: " ").lowercased()
        return words.allSatisfy { hay.contains($0) }
    }
    /// Keeps replaced secrets, so a password changed by mistake or refused by a site isn't lost.
    func remembering(_ old: PrivateRecord, now: Date = .now) -> PrivateRecord {
        var r = self
        let gone = old.fields.filter { o in o.secret && !o.value.isEmpty && fields.first { $0.id == o.id }?.value != o.value }
        r.history = Array((gone.map { Change(label: $0.label, value: $0.value, date: now) } + (old.history ?? [])).prefix(20)); if r.history!.isEmpty { r.history = nil }
        // Only a new password counts as a change, or someone saying it was changed. A new title, note or code leaves the date as it was.
        r.passwordChanged = r.mainPassword == nil ? nil : r.mainPassword == old.mainPassword ? max(BreachWatch.changed(old), passwordChanged ?? .distantPast) : now
        return r
    }
}
