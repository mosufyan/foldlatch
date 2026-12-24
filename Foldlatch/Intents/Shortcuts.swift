import AppIntents

struct FoldlatchShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: OpenVaultIntent(), phrases: ["Open \(.applicationName)", "Open my \(.applicationName) vault"], shortTitle: "Open Vault", systemImageName: "lock.open")
        AppShortcut(intent: AddPhotosIntent(), phrases: ["Add photos to \(.applicationName)"], shortTitle: "Add Photos", systemImageName: "photo.badge.plus")
        AppShortcut(intent: VaultCameraIntent(), phrases: ["Take a private photo with \(.applicationName)"], shortTitle: "Private Photo", systemImageName: "camera")
        AppShortcut(intent: ScanIntent(), phrases: ["Scan into \(.applicationName)"], shortTitle: "Scan", systemImageName: "doc.viewfinder")
        AppShortcut(intent: LockVaultIntent(), phrases: ["Lock \(.applicationName)"], shortTitle: "Lock Vault", systemImageName: "lock")
    }
}
