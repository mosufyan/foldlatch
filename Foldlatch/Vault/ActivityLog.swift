import CryptoKit
import Foundation

/// One thing that happened in the vault, chained to the entry before it, so a damaged record shows.
/// The log lives inside the encrypted vault index: only someone who can open the vault can read or change it.
/// Openings aren't recorded: a decoy opened rarely would look different from a vault used every day.
struct VaultEvent: Codable, Identifiable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable, CaseIterable {
        case opened, screenshot, recorded, shared, stopped, exported, deleted, pinChanged, recoveryShown
        var title: String {
            switch self {
            case .opened: "Vault opened"; case .screenshot: "Screenshot taken"; case .recorded: "Screen recorded or mirrored"; case .shared: "Shared by link"; case .stopped: "Link stopped"
            case .exported: "Plain copy exported"; case .deleted: "Deleted forever"; case .pinChanged: "PIN changed"; case .recoveryShown: "Recovery key shown"
            }
        }
        var symbol: String {
            switch self {
            case .opened: "lock.open"; case .screenshot: "camera.viewfinder"; case .recorded: "record.circle"; case .shared: "link"; case .stopped: "link.badge.plus"
            case .exported: "square.and.arrow.up.trianglebadge.exclamationmark"; case .deleted: "trash.slash"; case .pinChanged: "key"; case .recoveryShown: "lifepreserver"
            }
        }
        /// Worth a second look when it wasn't you.
        var notable: Bool { [.screenshot, .recorded, .exported, .deleted, .pinChanged, .recoveryShown].contains(self) }
    }
    var id = UUID()
    let date: Date
    let kind: Kind
    var detail = ""
    /// SHA-256 of the previous entry's link and this entry.
    var link: Data

    static let kept = 500
    static func digest(_ kind: Kind, _ detail: String, _ date: Date, after previous: Data) -> Data {
        var h = SHA256(); h.update(data: previous); h.update(data: Data("\(Int64(date.timeIntervalSince1970 * 1000))|\(kind.rawValue)|\(detail)".utf8)); return Data(h.finalize())
    }
    static func make(_ kind: Kind, _ detail: String, at date: Date = .now, after previous: Data) -> VaultEvent {
        let d = Date(timeIntervalSince1970: (date.timeIntervalSince1970 * 1000).rounded() / 1000)
        return VaultEvent(date: d, kind: kind, detail: detail, link: digest(kind, detail, d, after: previous))
    }
    /// Adds one entry and keeps the newest few hundred.
    static func adding(_ kind: Kind, _ detail: String, to log: [VaultEvent], at date: Date = .now) -> [VaultEvent] {
        var a = log; a.append(make(kind, String(detail.prefix(120)), at: date, after: a.last?.link ?? Data())); if a.count > kept { a.removeFirst(a.count - kept) }; return a
    }
    /// The first entry whose link doesn't follow from the one before, if any. The oldest kept entry is taken as it is.
    static func broken(_ log: [VaultEvent]) -> Int? {
        for i in log.indices.dropFirst() where digest(log[i].kind, log[i].detail, log[i].date, after: log[i - 1].link) != log[i].link { return i }
        return nil
    }
}

extension VaultStore {
    /// Records something in this vault's own log. A decoy keeps its own, so neither shows the other.
    func note(_ kind: VaultEvent.Kind, _ detail: String = "") {
        guard !isClosed else { return }
        if kind == .screenshot || kind == .recorded, let last = index.activity?.last, last.kind == kind, Date.now.timeIntervalSince(last.date) < 5 { return }
        try? update { $0.activity = VaultEvent.adding(kind, detail, to: $0.activity ?? []) }
    }
}
