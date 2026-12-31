import SwiftUI

/// In a person's details: make them my trusted contact, or, if they chose me, ask for access.
struct TrustSection: View {
    @Environment(ChatCenter.self) private var center
    @Environment(VaultStore.self) private var store
    let id: UUID
    /// Shown by the details page itself: a sheet started from inside a list row can close the page it sits on.
    @Binding var sheet: TrustSheet?
    @State private var asking = false
    @State private var stopping = false
    @State private var refusing = false
    @State private var busy = false
    @State private var failure: Failure?

    var body: some View {
        if let t = center.talk(id) {
            let mine = store.index.trusted?.talk == id ? store.index.trusted : nil
            Section {
                if let c = t.trust { theirs(t, c) }
                ForEach((store.index.trustEnding ?? []).filter { $0.talk == id }, id: \.id) { _ in TrustEnding(name: t.name) }
                if let s = mine {
                    Label("\(t.name) is your trusted contact", systemImage: "person.badge.shield.checkmark").foregroundStyle(Color.ink)
                    if let a = s.asked, let o = s.opens {
                        Text("They asked on \(a.formatted(date: .abbreviated, time: .shortened)). They’ll get your recovery key on \(o.formatted(date: .abbreviated, time: .shortened)) unless you refuse.").foregroundStyle(Color.orange)
                        Button("Refuse", systemImage: "hand.raised") { refusing = true }.accessibilityIdentifier("trust-refuse")
                    }
                    Button("Stop trusting them", systemImage: "person.badge.minus", role: .destructive) { stopping = true }
                } else if t.stage == .open {
                    Button("Make them my trusted contact", systemImage: "person.badge.shield.checkmark") { sheet = .setUp }.disabled(!t.verified).accessibilityIdentifier("trust-make")
                }
            } header: { Text("Emergency access") } footer: { Text(footer(t, mine)) }
            .confirmationDialog("Ask for access?", isPresented: $asking, titleVisibility: .visible) { Button("Ask now") { ask() } } message: { Text(String.inflect("\(t.name) will be told. If they don’t refuse within ^[\(t.trust?.days ?? 1) day](inflect: true), you’ll get their recovery key.")) }
            .confirmationDialog("Stop trusting \(t.name)?", isPresented: $stopping, titleVisibility: .visible) { Button("Stop", role: .destructive) { Task { await center.untrust() } } } message: { Text("The sealed key is deleted, and they’re told. Without a connection, that happens the next time Foldlatch opens online.") }
            .confirmationDialog("Refuse this time?", isPresented: $refusing, titleVisibility: .visible) { Button("Refuse") { Task { do { try await store.refuseTrust() } catch { failure = .init(error) } } } } message: { Text("They won’t get your key now. They can still ask again later.") }
            .task(id: t.trust?.id) { if t.trust != nil { await center.refreshAccess(id) } }
            .failureAlert($failure)
        }
    }

    @ViewBuilder private func theirs(_ t: Talk, _ c: TrustCard) -> some View {
        Label("\(t.name) chose you as their trusted contact", systemImage: "person.badge.shield.checkmark").foregroundStyle(Color.ink)
        if let a = t.trustAsk, let o = a.opens, a.asked != nil {
            if o <= .now { Button(busy ? "Opening…" : "Open their recovery key", systemImage: "key") { open() }.disabled(busy).accessibilityIdentifier("trust-open") }
            else { Text("You asked. It opens on \(o.formatted(date: .abbreviated, time: .shortened)) unless they refuse.").foregroundStyle(Color.inkSoft) }
        } else {
            if let r = t.trustAsk?.refused { Text("They refused on \(r.formatted(date: .abbreviated, time: .omitted)).").foregroundStyle(Color.inkSoft) }
            Button("Ask for access", systemImage: "hand.raised") { asking = true }.disabled(busy).accessibilityIdentifier("trust-ask")
        }
    }
    private func footer(_ t: Talk, _ mine: TrustSet?) -> String {
        if let s = mine { return String.inflect("If they ask, you have ^[\(s.days) day](inflect: true) to refuse before they get your recovery key.") }
        if let c = t.trust { return String.inflect("Only ask if something has happened to them. They’re told, and have ^[\(c.days) day](inflect: true) to refuse.") }
        return t.verified ? "If something happens to you, they can ask for your recovery key. You choose how long you have to refuse." : "Check the four words with them first."
    }
    private func ask() { busy = true; Task { defer { busy = false }; do { try await center.askAccess(id) } catch { failure = .init(error) } } }
    private func open() { busy = true; Task { defer { busy = false }; do { sheet = .gift(try await center.openAccess(id)) } catch { failure = .init(error) } } }
}

enum TrustSheet: Identifiable {
    case setUp, gift(TrustGift)
    var id: String { switch self { case .setUp: "set-up"; case .gift(let g): g.key } }
}

/// Choosing the wait, an optional email, a note, and proving the recovery key.
struct TrustSetUpView: View {
    @Environment(ChatCenter.self) private var center
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    @State private var days = 7
    @State private var mail = ""
    @State private var note = ""
    @State private var key = ""
    @State private var second = ""
    @State private var sheets = false
    @State private var busy = false
    @State private var failure: Failure?
    var body: some View {
        let name = center.talk(id)?.name ?? "them"
        NavigationStack {
            PaperForm {
                Section { Text("If something happens to you, \(name) can ask for your recovery key. You’re told, and if you don’t refuse in time, it’s theirs. With your backup, they can then open your vault.").foregroundStyle(Color.inkSoft) }
                Section { Picker("Time to refuse", selection: $days) { ForEach(Trusted.days, id: \.self) { Text(String.inflect("^[\($0) day](inflect: true)")).tag($0) } } } footer: { Text("Longer is safer. You’ll see their ask when you open Foldlatch.") }
                Section { TextField("Your email, optional", text: $mail).keyboardType(.emailAddress).textContentType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled() } footer: { Text("So you hear at once, even if you don’t open the app. It’s sealed so our server can read it only when they ask.") }
                Section { TextField("Where your backup is, and anything they should know", text: $note, axis: .vertical).lineLimit(2...5) } footer: { Text("Sealed with your key. Only they can read it.") }
                Section { Picker("I have", selection: $sheets) { Text("Recovery key").tag(false); Text("Two sheets").tag(true) }.pickerStyle(.segmented) }
                Section(sheets ? "First sheet" : "Recovery key") { field($key) }
                if sheets { Section("Second sheet") { field($second) } }
                Section { Button(busy ? "Sealing…" : "Make \(name) my trusted contact") { go() }.disabled(busy || key.isEmpty) } footer: { Text("Your key is sealed for them alone, with post-quantum encryption, and never kept on this phone.") }
            }
            .paperBackground().navigationTitle("Trusted contact").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } } }.failureAlert($failure)
        }
    }
    private func field(_ b: Binding<String>) -> some View { TextField("XXXX-XXXX-…", text: b, axis: .vertical).font(.system(.body, design: .monospaced)).textInputAutocapitalization(.characters).autocorrectionDisabled() }
    private func go() {
        busy = true; let m = model.manager
        Task { defer { busy = false }; do {
            let r = try sheets ? RecoverySheets.combine(key, second) : RecoveryKey(text: key)
            try await center.trust(id, key: r, manager: m, days: days, mail: mail, note: note); key = ""; second = ""; Haptic.unfold(); dismiss()
        } catch { failure = .init(error); Haptic.refuse() } }
    }
}

/// What the trusted person sees once access opens.
struct TrustGiftView: View {
    @Environment(\.dismiss) private var dismiss
    let gift: TrustGift
    @State private var copied = false
    var body: some View {
        NavigationStack {
            PaperForm {
                Section { Text("\(gift.from.isEmpty ? "They" : gift.from) left you their recovery key. Use it with their backup to open their vault.").foregroundStyle(Color.inkSoft) }
                Section("Recovery key") {
                    Text(gift.key).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                    Button(copied ? "Copied for 1 minute" : "Copy", systemImage: "doc.on.doc") { UIPasteboard.general.setItems([["public.utf8-plain-text": gift.key]], options: [.localOnly: true, .expirationDate: Date.now.addingTimeInterval(60)]); copied = true }
                }
                if !gift.note.isEmpty { Section("Their note") { Text(gift.note) } }
                Section("What to do") {
                    Label("Find their backup folder, from the note or their computer.", systemImage: "1.circle")
                    Label("On a phone without a vault, open Foldlatch and choose Restore from a backup.", systemImage: "2.circle")
                    Label("Type this key when asked.", systemImage: "3.circle")
                }
            }
            .paperBackground().navigationTitle("Emergency access").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

/// Shown while the relay hasn't yet confirmed that a stopped contact's key is gone. Until then they could still ask for it.
struct TrustEnding: View {
    @Environment(VaultStore.self) private var store
    let name: String
    @State private var busy = false
    var body: some View {
        Label("\(name)’s sealed key isn’t deleted yet, because our server couldn’t be reached. Until it is, they could still ask for it. Foldlatch tries again each time it opens.", systemImage: "exclamationmark.triangle").foregroundStyle(Color.orange)
        Button(busy ? "Trying…" : "Try now", systemImage: "arrow.clockwise") { busy = true; Task { defer { busy = false }; await store.endTrusts(); if store.index.trustEnding == nil { Haptic.crease() } else { Haptic.refuse() } } }.disabled(busy).accessibilityIdentifier("trust-ending")
    }
}

/// Settings, Trusted contact: who it is, and refusing or stopping, without going to the chat.
struct TrustStatusView: View {
    @Environment(VaultStore.self) private var store
    @State private var refusing = false
    @State private var stopping = false
    @State private var failure: Failure?
    var body: some View {
        PaperForm {
            ForEach(store.index.trustEnding ?? [], id: \.id) { s in Section { TrustEnding(name: s.name) } }
            if let s = store.index.trusted {
                if s.left == true { Section { Label("\(s.name) ended the chat, so they can no longer ask for your key. Choose someone else.", systemImage: "exclamationmark.triangle").foregroundStyle(Color.orange) } }
                Section {
                    LabeledContent("Trusted contact", value: s.name)
                    LabeledContent("Time to refuse", value: String.inflect("^[\(s.days) day](inflect: true)"))
                    LabeledContent("Email when they ask", value: s.mailed ? "On" : "Off")
                }
                if let a = s.asked, let o = s.opens {
                    Section {
                        Text("\(s.name) asked on \(a.formatted(date: .abbreviated, time: .shortened)). They’ll get your recovery key on \(o.formatted(date: .abbreviated, time: .shortened)) unless you refuse.").foregroundStyle(Color.orange)
                        Button("Refuse", systemImage: "hand.raised") { refusing = true }
                    }
                }
                Section { Button("Stop trusting \(s.name)", role: .destructive) { stopping = true } } footer: { Text("The sealed key is deleted from our server.") }
            } else {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Image(systemName: "person.badge.shield.checkmark").font(.system(size: 34)).foregroundStyle(Color.coral).accessibilityHidden(true)
                        Text("Choose someone who can ask for your recovery key if something happens to you. You’re told, and you choose how long you have to refuse.")
                    }.padding(.vertical, 6)
                }
                Section { Label("In Chats, open a chat you’ve checked, tap their name, then Make them my trusted contact.", systemImage: "bubble.left.and.bubble.right") } footer: { Text("Your key is sealed for them alone with post-quantum encryption. Our server can’t open it, and only lets it go after your waiting time.") }
            }
        }
        .paperBackground().navigationTitle("Trusted contact")
        .task { await store.checkTrust() }
        .confirmationDialog("Refuse this time?", isPresented: $refusing, titleVisibility: .visible) { Button("Refuse") { Task { do { try await store.refuseTrust() } catch { failure = .init(error) } } } }
        .confirmationDialog("Stop trusting them?", isPresented: $stopping, titleVisibility: .visible) { Button("Stop", role: .destructive) { Task { await store.cancelTrust() } } }
        .failureAlert($failure)
    }
}
