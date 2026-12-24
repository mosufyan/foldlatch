import CryptoKit
import Foundation

/// Failed attempts are sealed with a public key while the vault is locked. Only the opened main vault can read them.
struct BreakInLog: Sendable {
    let folder: URL
    static let info = "foldlatch/1/break-in", limit = 50
    init(root: URL) { folder = root.appending(path: "attempts") }

    func record(photo: Data?, missing: String? = nil, publicKey: Data, date: Date = .now) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let box = try PQBox.seal(JSONEncoder().encode(BreakInRecord(date: date, photo: photo, missing: photo == nil ? missing : nil)), to: publicKey, info: Self.info)
        try box.write(to: folder.appending(path: "\(Int(date.timeIntervalSince1970 * 1000))"), options: [.atomic, .completeFileProtection])
        for old in names().dropLast(Self.limit) { try? FileManager.default.removeItem(at: folder.appending(path: old)) }
    }
    private func names() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted { (Int($0) ?? 0) < (Int($1) ?? 0) } }
    func read(_ identity: Identity) -> [BreakInRecord] {
        guard let key = try? identity.agreement() else { return [] }
        return names().reversed().compactMap { n in
            (try? Data(contentsOf: folder.appending(path: n))).flatMap { try? PQBox.open($0, with: key, info: Self.info) }.flatMap { try? JSONDecoder().decode(BreakInRecord.self, from: $0) }
        }
    }
    func clear() { try? FileManager.default.removeItem(at: folder) }
}

extension BreakInLog {
    /// What a decoy may show: when, and never the photo. An empty log after a wrong PIN would give it away.
    func times(after d: Date?) -> [BreakInRecord] {
        names().reversed().compactMap { Double($0) }.map { Date(timeIntervalSince1970: $0 / 1000) }.filter { $0 > d ?? .distantPast }.map { BreakInRecord(date: $0, photo: nil) }
    }
    /// Counts by file name only, so nothing has to be decrypted.
    func count(since: Double) -> Int { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { (Double($0) ?? 0) / 1000 > since }.count }
}
