import LocalAuthentication
import SwiftUI

/// A few plain checks of how well this vault is set up, each with a way to fix it.
struct CheckUp {
    enum Fix: String { case passcode, recovery, backup, erase, decoy, breakIn, passwords, faceDown }
    struct Item: Identifiable, Equatable { var id: Fix { fix }; let fix: Fix; let ok: Bool; let title: String; let detail: String }

    static func items(_ x: VaultIndex, passcode: Bool, breakIn: Bool, faceDown: Bool, problems: Int, now: Date = .now) -> [Item] {
        func days(_ d: Date?) -> Double? { d.map { now.timeIntervalSince($0) / 86_400 } }
        return [
            Item(fix: .passcode, ok: passcode, title: passcode ? "iPhone passcode is on" : "Turn on an iPhone passcode", detail: passcode ? "Your files are locked by the phone too, as well as by Foldlatch." : "Without one, iOS doesn’t lock your files when the phone is locked."),
            Item(fix: .recovery, ok: (days(x.recoveryChecked) ?? .infinity) < 180, title: x.recoveryChecked == nil ? "Test your recovery key" : (days(x.recoveryChecked)! < 180 ? "Recovery key works" : "Test your recovery key again"), detail: "It’s the only way back in if you forget your PIN. Check every six months."),
            Item(fix: .backup, ok: (days(x.lastBackup) ?? .infinity) < 30, title: x.lastBackup == nil ? "Make an encrypted backup" : (days(x.lastBackup)! < 30 ? "Backed up this month" : "Your backup is out of date"), detail: "A lost or broken phone shouldn’t take your vault with it."),
            Item(fix: .passwords, ok: problems == 0, title: problems == 0 ? "Passwords look healthy" : .inflect("^[\(problems) password](inflect: true) to fix"), detail: "Weak, repeated or leaked passwords are the easiest way in."),
            Item(fix: .breakIn, ok: breakIn, title: breakIn ? "Break-in photos are on" : "Record failed attempts", detail: "See who tried to open your vault, with a photo and the time."),
            Item(fix: .erase, ok: x.eraseSet == true, title: x.eraseSet == true ? "Erase PIN is set" : "Set an erase PIN", detail: "A PIN that empties the vault if you’re ever forced to open it."),
            Item(fix: .decoy, ok: x.decoyVaultID != nil, title: x.decoyVaultID != nil ? "Decoy vault is ready" : "Make a decoy vault", detail: "A second PIN that opens a harmless vault instead of this one."),
            Item(fix: .faceDown, ok: faceDown, title: faceDown ? "Locks when turned face down" : "Lock when turned face down", detail: "Turn the phone over on a table and the vault closes at once."),
        ]
    }
    static func score(_ items: [Item]) -> Int { items.isEmpty ? 0 : Int((Double(items.filter(\.ok).count) / Double(items.count) * 100).rounded()) }
}

struct CheckUpView: View {
    @Environment(VaultStore.self) private var store
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var prefs = model.prefs
        let items = CheckUp.items(store.index, passcode: LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil), breakIn: prefs.breakIn, faceDown: prefs.faceDown, problems: SecretCheck.run(store.records, leaked: store.leaked, breached: store.breachedNow).count)
        let score = CheckUp.score(items), todo = items.filter { !$0.ok }
        PaperList {
            Section {
                VStack(spacing: 10) {
                    ZStack {
                        Circle().stroke(Color.inkSoft.opacity(0.15), lineWidth: 12)
                        Circle().trim(from: 0, to: Double(score) / 100).stroke(score >= 80 ? Color.green : score >= 50 ? Color.orange : Color.coral, style: StrokeStyle(lineWidth: 12, lineCap: .round)).rotationEffect(.degrees(-90))
                        VStack(spacing: 0) { Text("\(score)").font(.display(.largeTitle)).monospacedDigit(); Text("out of 100").font(.caption).foregroundStyle(Color.inkSoft) }
                    }.frame(width: 140, height: 140).padding(.top, 8).accessibilityElement(children: .ignore).accessibilityLabel("Score \(score) out of 100")
                    Text(todo.isEmpty ? "Everything’s in place." : .inflect("^[\(todo.count) thing](inflect: true) would make your vault safer.")).font(.headline).multilineTextAlignment(.center)
                }.frame(maxWidth: .infinity).padding(.bottom, 6)
            }
            if !todo.isEmpty { Section("To do") { ForEach(todo) { row($0) } } }
            if todo.count < items.count { Section("Done") { ForEach(items.filter(\.ok)) { row($0) } } }
            Section { NavigationLink { ActivityView() } label: { Label("See recent activity", systemImage: "list.bullet.rectangle") } } footer: {
                Text("For the most protection, iPhone also offers Lockdown Mode in Settings, Privacy and Security. It limits some features in return.")
            }
        }.paperBackground().navigationTitle("Security check-up")
    }
    @ViewBuilder private func row(_ i: CheckUp.Item) -> some View {
        let label = HStack(spacing: 14) {
            Image(systemName: i.ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill").font(.title2).foregroundStyle(i.ok ? Color.green : Color.coral).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) { Text(i.title).foregroundStyle(Color.ink); Text(i.detail).font(.footnote).foregroundStyle(Color.inkSoft) }
        }.padding(.vertical, 4).accessibilityElement(children: .combine).accessibilityIdentifier("check-\(i.fix.rawValue)")
        switch i.fix {
        case .passcode: Button { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } } label: { label }.disabled(i.ok)
        case .recovery: NavigationLink { RecoveryTestView() } label: { label }
        case .backup: NavigationLink { BackupView() } label: { label }
        case .passwords: NavigationLink { HealthView() } label: { label }
        case .breakIn: NavigationLink { BreakInView() } label: { label }
        case .erase: NavigationLink { EraseView() } label: { label }
        case .decoy: NavigationLink { DecoyView() } label: { label }
        case .faceDown: Toggle(isOn: .init(get: { model.prefs.faceDown }, set: { model.prefs.faceDown = $0 })) { label }.accessibilityIdentifier("check-facedown-switch")
        }
    }
}

/// What happened in this vault, newest first, and whether the record is whole.
struct ActivityView: View {
    @Environment(VaultStore.self) private var store
    @State private var notable = false
    var body: some View {
        let log = store.index.activity ?? [], broken = VaultEvent.broken(log), shown = log.reversed().filter { !notable || $0.kind.notable }
        let days = Dictionary(grouping: shown) { Calendar.current.startOfDay(for: $0.date) }.sorted { $0.key > $1.key }
        PaperList {
            Section {
                Label(broken == nil ? "This record is whole" : "Part of this record was changed", systemImage: broken == nil ? "checkmark.seal" : "exclamationmark.triangle").foregroundStyle(broken == nil ? Color.ink : Color.coral).accessibilityIdentifier("activity-state")
                Toggle("Only what’s worth a look", isOn: $notable.animation()).accessibilityIdentifier("activity-notable")
            } footer: { Text("Kept inside your encrypted vault, so only someone with your PIN can read or change it. Holds the newest \(VaultEvent.kept). Each entry is sealed to the one before it, so a damaged record shows here.") }
            if shown.isEmpty { EmptyFold(title: "Nothing yet", message: notable ? "No screenshots, recordings, exports or deletions." : "Screenshots, shares, exports and deletions will show here.") }
            ForEach(days, id: \.key) { day, all in
                Section(day.formatted(.dateTime.weekday(.wide).day().month(.wide))) {
                    ForEach(all) { a in
                        HStack(spacing: 14) {
                            Image(systemName: a.kind.symbol).font(.body.weight(.medium)).frame(width: 30).foregroundStyle(a.kind.notable ? Color.coral : Color.studio).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) { Text(a.kind.title).foregroundStyle(Color.ink); if !a.detail.isEmpty { Text(a.detail).font(.footnote).foregroundStyle(Color.inkSoft).lineLimit(1) } }
                            Spacer(); Text(a.date.formatted(date: .omitted, time: .shortened)).font(.footnote).monospacedDigit().foregroundStyle(Color.inkSoft)
                        }.accessibilityElement(children: .combine)
                    }
                }
            }
        }.paperBackground().navigationTitle("Activity")
    }
}
