import SwiftUI

/// Every passkey in the vault, by site. Each one still lives with its login; this is the one place to see them all.
struct PasskeysView: View {
    struct Entry: Identifiable, Hashable { let record: PrivateRecord, key: Passkey; var id: Data { key.id } }
    @Environment(VaultStore.self) private var store
    @State private var query = ""
    @State private var dropping: Entry?
    @State private var failure: Failure?

    /// Passkeys on logins that aren't archived, by site and then account. A search matches the site, the account or the login's name.
    static func entries(_ records: [PrivateRecord], matching query: String = "") -> [Entry] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return records.filter { $0.archived != true }
            .flatMap { r in (r.passkeys ?? []).map { Entry(record: r, key: $0) } }
            .filter { e in q.isEmpty || e.key.site.lowercased().contains(q) || e.key.user.lowercased().contains(q) || e.record.title.lowercased().contains(q) }
            .sorted { ($0.key.site, $0.key.user.lowercased(), $0.key.made) < ($1.key.site, $1.key.user.lowercased(), $1.key.made) }
    }
    /// The same colour for a site every time, so a list of them is easy to scan.
    static func tint(_ site: String) -> Int { site.utf8.reduce(0) { ($0 &* 31 &+ Int($1)) & 0xFFFF } }

    var body: some View {
        let all = Self.entries(store.index.records), shown = Self.entries(store.index.records, matching: query)
        PaperList {
            if all.isEmpty { empty } else {
                Section {
                    ForEach(shown) { e in
                        NavigationLink { RecordView(id: e.record.id) } label: { row(e) }
                            .swipeActions { Button("Delete", systemImage: "trash", role: .destructive) { dropping = e } }
                            .contextMenu { Button("Delete passkey", systemImage: "trash", role: .destructive) { dropping = e } }
                    }
                    if shown.isEmpty { Text("No passkeys match “\(query)”.").foregroundStyle(Color.inkSoft) }
                } header: { Text(shown.count == all.count ? String.inflect("^[\(all.count) passkey](inflect: true)") : "\(shown.count) of \(all.count)") } footer: {
                    Text("Each passkey works only on its own site, and only after your face. The site keeps just a public key, so a break-in there gives nothing away. Passkeys never go into a shared vault or a link.")
                }
                Section { make; bring }
            }
        }
        .paperBackground().navigationTitle("Passkeys")
        .searchable(text: $query, prompt: "Search sites and accounts")
        .confirmationDialog("Delete this passkey?", isPresented: .init(get: { dropping != nil }, set: { if !$0 { dropping = nil } }), titleVisibility: .visible, presenting: dropping) { e in
            Button("Delete passkey", role: .destructive) { drop(e) }
        } message: { e in Text("You won’t be able to sign in to \(e.key.site) with it again. Remove it from the site’s security settings too.") }
        .failureAlert($failure)
    }

    private var empty: some View {
        Group {
            Section {
                VStack(spacing: 12) {
                    Image(systemName: "person.badge.key").font(.system(size: 44)).foregroundStyle(Color.coral).accessibilityHidden(true)
                    Text("Sign in with your face").font(.display(.title3))
                    Text("A passkey replaces a password. It works only on the real site, so a fake page can’t catch it, and the site keeps nothing a thief could use.")
                        .multilineTextAlignment(.center).foregroundStyle(Color.inkSoft)
                }.frame(maxWidth: .infinity).padding(.vertical, 10)
            }
            Section { make; bring }
        }
    }
    @ViewBuilder private var make: some View {
        if store.index.autofill == nil {
            NavigationLink { AutoFillView() } label: { Label { VStack(alignment: .leading, spacing: 2) { Text("Turn on Foldlatch for sign-ins"); Text("Then, when a site offers to make a passkey, choose Foldlatch.").font(.subheadline).foregroundStyle(Color.inkSoft) } } icon: { Image(systemName: "key") } }
        } else {
            Label { VStack(alignment: .leading, spacing: 2) { Text("Make one on a site"); Text("In a site’s security settings, choose to add a passkey, then pick Foldlatch.").font(.subheadline).foregroundStyle(Color.inkSoft) } } icon: { Image(systemName: "plus.circle") }
        }
    }
    private var bring: some View {
        Label { VStack(alignment: .leading, spacing: 2) { Text("Bring them from another app"); Text("In your other password app, choose to export, then pick Foldlatch. They arrive sealed, never as a file.").font(.subheadline).foregroundStyle(Color.inkSoft) } } icon: { Image(systemName: "square.and.arrow.down") }
    }
    private func row(_ e: Entry) -> some View {
        let t = Color.tint(Self.tint(e.key.site))
        return HStack(spacing: 14) {
            Text(String(e.key.site.prefix(1)).uppercased()).font(.system(.headline, design: .rounded)).foregroundStyle(.white)
                .frame(width: 40, height: 40).background(t.front, in: .rect(cornerRadius: 10)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(e.key.site).font(.headline).lineLimit(1)
                Text(e.key.user.isEmpty ? e.record.title : e.key.user).font(.subheadline).foregroundStyle(Color.inkSoft).lineLimit(1)
                Text("Made \(e.key.made.formatted(date: .abbreviated, time: .omitted))").font(.caption).foregroundStyle(Color.inkSoft)
            }
        }.padding(.vertical, 2).accessibilityElement(children: .combine)
    }
    private func drop(_ e: Entry) {
        do {
            try store.edit(e.record.id) { r in r.passkeys?.removeAll { $0.id == e.key.id }; if r.passkeys?.isEmpty == true { r.passkeys = nil } }
            Haptic.tap()
        } catch { failure = .init(error) }
    }
}

/// The card on Records that leads to every passkey.
struct PasskeysEntry: View {
    @Environment(VaultStore.self) private var store
    var body: some View {
        let n = PasskeysView.entries(store.index.records).count
        NavigationLink(value: RecordsView.Page.passkeys) { SheetCard { HStack(spacing: 16) {
            Image(systemName: "person.badge.key").font(.title2).foregroundStyle(Color.coral).frame(width: 54, height: 46).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) { Text("Passkeys").font(.headline); Text(n == 0 ? "Sign in with your face, no password" : .inflect("^[\(n) passkey](inflect: true)")).font(.subheadline).foregroundStyle(Color.inkSoft) }
            Spacer(); Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.inkSoft).accessibilityHidden(true)
        } } }.buttonStyle(.plain)
    }
}
