import SwiftUI

/// Settings, Travel mode. Chosen albums and records leave the phone's vault before a border or a search, and only the recovery key brings them back.
struct TravelView: View {
    @Environment(VaultStore.self) private var store
    @Environment(AppModel.self) private var model
    @State private var key = ""
    @State private var second = ""
    @State private var sheets = false
    @State private var albums: Set<UUID> = []
    @State private var records = false
    @State private var asking = false
    @State private var busy: String?
    @State private var notice: String?
    @State private var failure: Failure?
    /// Left half sealed by an earlier version, which didn't keep what is needed to finish.
    @State private var open = false

    var body: some View {
        PaperForm {
            if let t = store.index.travel { away(t) } else if store.index.travelKey == nil { setUp } else { choose }
        }
        .paperBackground().navigationTitle("Travel mode")
        .disabled(busy != nil).overlay { if let busy { ProgressView(busy).padding(24).background(.regularMaterial, in: .rect(cornerRadius: 16)) } }
        .confirmationDialog("Leave these behind?", isPresented: $asking, titleVisibility: .visible) {
            Button("Leave them behind", role: .destructive) { leave() }
        } message: { Text("\(summary) will leave this vault. Only your recovery key brings them back, so make sure you can reach it.") }
        .alert("Foldlatch", isPresented: .init(get: { notice != nil }, set: { if !$0 { notice = nil } })) { Button("OK") {} } message: { Text(notice ?? "") }
        .failureAlert($failure)
    }

    // MARK: First time

    @ViewBuilder private var setUp: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: "airplane.departure").font(.system(size: 36)).foregroundStyle(Color.coral).accessibilityHidden(true)
                Text("Before a border, or anywhere you might be made to open your phone, leave chosen albums and records behind. Anyone who opens Foldlatch then sees a smaller vault, and nothing on the phone can open the rest.")
            }.padding(.vertical, 6)
        }
        keyFields("Set it up once with your recovery key. It’s checked against this vault, and never kept.")
        Section { Button("Set up travel mode") { setUpNow() }.disabled(key.isEmpty) }
    }

    // MARK: Choosing

    @ViewBuilder private var choose: some View {
        let mine = store.index.albums
        Section {
            if mine.isEmpty { Text("No albums yet.").foregroundStyle(Color.inkSoft) }
            ForEach(mine) { a in
                Toggle(isOn: .init(get: { albums.contains(a.id) }, set: { if $0 { albums.insert(a.id) } else { albums.remove(a.id) } })) {
                    VStack(alignment: .leading, spacing: 2) { Text(a.name); Text(String.inflect("^[\(count(a.id)) item](inflect: true)")).font(.subheadline).foregroundStyle(Color.inkSoft) }
                }
            }
        } header: { Text("Albums to leave behind") }
        if !store.travellingRecords.isEmpty { Section {
            Toggle(isOn: $records) { VStack(alignment: .leading, spacing: 2) { Text("Passwords and records"); Text(String.inflect("^[\(store.travellingRecords.count) record](inflect: true)")).font(.subheadline).foregroundStyle(Color.inkSoft) } }
        } footer: { Text("Records in a shared vault stay, because the others keep them too.") } }
        Section {
            Button("Leave them behind", systemImage: "airplane.departure") { asking = true }.disabled(albums.isEmpty && !records)
        } footer: { Text("They’re sealed with a new key, and that key is sealed so only your recovery key opens it. Your backup is updated straight away and keeps them sealed the same way. Chats stay as they are, so end any you don’t want seen. Anyone who opens this screen can see that travel mode is on.") }
    }

    // MARK: While away

    @ViewBuilder private func away(_ t: TravelState) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Label("Left behind", systemImage: "airplane").font(.headline).foregroundStyle(Color.coral)
                Text("\(Self.list([t.albums > 0 ? String.inflect("^[\(t.albums) album](inflect: true)") : nil, t.items > 0 ? String.inflect("^[\(t.items) item](inflect: true)") : nil, t.records > 0 ? String.inflect("^[\(t.records) record](inflect: true)") : nil])), since \(t.since.formatted(date: .abbreviated, time: .shortened)).").foregroundStyle(Color.inkSoft)
            }.padding(.vertical, 4).task(id: t) { open = await store.leftOpen() }
        }
        if t.pending != nil {
            Section { Button("Finish sealing", systemImage: "lock") { finish() } } header: { Text("Not sealed yet") } footer: { Text("Foldlatch was stopped before every file was sealed, so some could still be opened on this phone. Finish this before you travel.") }
        } else if open {
            Section { Label("Some of these could still be opened on this phone, because sealing them was interrupted. Bring them back, then leave them behind again.", systemImage: "exclamationmark.triangle").foregroundStyle(Color.coral) }
        }
        keyFields("When you’re through, type your recovery key to bring everything back.")
        Section { Button("Bring them back", systemImage: "airplane.arrival") { back() }.disabled(key.isEmpty) }
    }

    // MARK: Parts

    @ViewBuilder private func keyFields(_ footer: String) -> some View {
        Section { Picker("I have", selection: $sheets) { Text("Recovery key").tag(false); Text("Two sheets").tag(true) }.pickerStyle(.segmented) }
        Section { field($key, "travel-key") } header: { Text(sheets ? "First sheet" : "Recovery key") } footer: { if !sheets { Text(footer) } }
        if sheets { Section { field($second, "travel-key-2") } header: { Text("Second sheet") } footer: { Text(footer) } }
    }
    private func field(_ b: Binding<String>, _ id: String) -> some View {
        TextField("XXXX-XXXX-…", text: b, axis: .vertical).font(.system(.body, design: .monospaced)).textInputAutocapitalization(.characters).autocorrectionDisabled().accessibilityIdentifier(id)
    }
    static func list(_ parts: [String?]) -> String { (parts.compactMap { $0 }).formatted(.list(type: .and)) }
    private func count(_ album: UUID) -> Int { store.index.items.filter { $0.albumID == album }.count }
    private var summary: String {
        let n = store.index.items.filter { $0.albumID.map(albums.contains) ?? false }.count, r = records ? store.travellingRecords.count : 0
        return [albums.isEmpty ? nil : String.inflect("^[\(albums.count) album](inflect: true) with ^[\(n) item](inflect: true)"), records ? String.inflect("^[\(r) record](inflect: true)") : nil].compactMap { $0 }.joined(separator: " and ")
    }
    private func typed() throws -> RecoveryKey { try sheets ? RecoverySheets.combine(key, second) : RecoveryKey(text: key) }
    private func setUpNow() {
        busy = "Checking…"; let m = model.manager
        Task { defer { busy = nil }; do { let r = try typed(); try store.setUpTravel(r, manager: m); key = ""; second = ""; Haptic.unfold() } catch { failure = .init(error); Haptic.refuse() } }
    }
    private func leave() {
        busy = "Sealing…"; let a = albums, r = records
        Task { defer { busy = nil }; do {
            let sealed = try await store.leave(albums: a, records: r); albums = []; records = false; Haptic.unfold()
            // An older backup still lists what left, so the backup is brought up to date at once.
            var note = sealed ? "Done. What you chose is sealed away. Bring it back here with your recovery key." : Self.unfinished
            if store.index.backupBookmark != nil {
                busy = "Updating your backup…"
                do { try await BackupService.run(store, envelope: model.manager.header().recovery) } catch { note += " Your backup couldn’t be updated, so run it again from Backup before you travel." }
            }
            notice = note
        } catch { failure = .init(error) } }
    }
    private static let unfinished = "What you chose has left this vault, but some files couldn’t be sealed yet. Tap Finish sealing before you travel."
    private func finish() {
        busy = "Sealing…"
        Task { defer { busy = nil }; if await store.finishLeaving() { Haptic.unfold(); notice = "Everything you left behind is sealed." } else { failure = .init(Self.unfinished); Haptic.refuse() } }
    }
    private func back() {
        busy = "Bringing back…"
        Task { defer { busy = nil }; do { let r = try typed(); try await store.bringBack(r); key = ""; second = ""; Haptic.unfold(); notice = "Everything is back." } catch { failure = .init(error); Haptic.refuse() } }
    }
}
