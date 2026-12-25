import ActivityKit
import AppIntents
import Foundation

enum VaultAction: String, Sendable { case open, importPhotos = "import", camera, scan, search, lock, voice, chats }

/// Siri and widgets only ask the app to do something. They never hold keys or see vault contents.
@MainActor enum VaultCommands { static var handler: ((VaultAction) -> Void)?; static var pending: VaultAction?
    static func send(_ a: VaultAction) { if let handler { handler(a) } else { pending = a } }
}

struct VaultActivity: ActivityAttributes {
    enum State: Codable, Hashable { case open, locking(Date), working(done: Int, total: Int) }
    struct ContentState: Codable, Hashable { var state: State }
}

struct LockVaultIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Lock Vault"
    static let description = IntentDescription("Locks Foldlatch straight away.")
    func perform() async throws -> some IntentResult { await VaultCommands.send(.lock); return .result() }
}
