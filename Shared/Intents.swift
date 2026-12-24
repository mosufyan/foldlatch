import AppIntents

// Each opens the app, needs an unlocked iPhone, and then still meets the vault's own lock.
struct OpenVaultIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Vault"; static let openAppWhenRun = true
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    func perform() async throws -> some IntentResult { await VaultCommands.send(.open); return .result() }
}
struct AddPhotosIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Photos to Vault"; static let openAppWhenRun = true
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    func perform() async throws -> some IntentResult { await VaultCommands.send(.importPhotos); return .result() }
}
struct VaultCameraIntent: AppIntent {
    static let title: LocalizedStringResource = "Take a Private Photo"; static let openAppWhenRun = true
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    func perform() async throws -> some IntentResult { await VaultCommands.send(.camera); return .result() }
}
struct ScanIntent: AppIntent {
    static let title: LocalizedStringResource = "Scan into Vault"; static let openAppWhenRun = true
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    func perform() async throws -> some IntentResult { await VaultCommands.send(.scan); return .result() }
}
