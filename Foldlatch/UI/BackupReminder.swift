import SwiftUI

/// A quiet card in the Library when nothing has been backed up for 30 days. It goes only by the vault that's open,
/// so it says the same in a decoy, and it never appears outside the app.
struct BackupReminder: View {
    @Environment(VaultStore.self) private var store
    @Binding var failure: Failure?
    static let days = 30.0
    static func due(_ x: VaultIndex, now: Date = .now) -> Bool {
        let there = x.items.filter { $0.trashedAt == nil }
        guard !there.isEmpty else { return false }
        // Dates from a clock that was once set ahead don't count, or the card would stay away for years.
        let since = [x.lastBackup ?? there.map(\.addedAt).min(), x.backupHushed].compactMap { $0 }.filter { $0 <= now }.max() ?? .distantPast
        return now.timeIntervalSince(since) >= days * 86_400
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Time for a backup").font(.headline)
                Text("Nothing has been backed up for 30 days. If this phone is lost, a backup brings your vault back.").font(.subheadline).foregroundStyle(Color.inkSoft).fixedSize(horizontal: false, vertical: true)
            }.accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
            ViewThatFits(in: .horizontal) { HStack(spacing: 22) { buttons }; VStack(alignment: .leading, spacing: 0) { buttons } }.font(.subheadline.weight(.semibold))
        }
        .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 4).frame(maxWidth: 520, alignment: .leading)
        .background { ZStack { FoldedSheet(fold: 20).fill(Color.sheet); FoldFlap(fold: 20).fill(Color.tint(2).front) }.shadow(color: .black.opacity(0.12), radius: 10, y: 3) }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2).padding(.horizontal).transition(.opacity).accessibilityElement(children: .contain).accessibilityIdentifier("backup-reminder")
    }
    @ViewBuilder private var buttons: some View {
        NavigationLink { BackupView() } label: { Text("Back up").frame(minHeight: 44) }.foregroundStyle(Color.coral).accessibilityIdentifier("backup-reminder-open")
        Button { do { try withAnimation { try store.update { $0.backupHushed = .now } }; Haptic.tap() } catch { failure = .init(error) } } label: { Text("Not now").frame(minHeight: 44) }.foregroundStyle(Color.inkSoft).accessibilityHint("Hides this for 30 days").accessibilityIdentifier("backup-reminder-hide")
    }
}
