import AuthenticationServices
import SwiftUI

extension PrivateRecord { var codes: [(field: Field, code: OneTimeCode)] { fields.compactMap { f in f.style == .code ? OneTimeCode(f.value).map { (f, $0) } : nil } } }

/// Every two-factor code in one place.
struct CodesView: View {
    @Environment(VaultStore.self) private var store
    @State private var adding: CodeSetup?
    @State private var scanning = false
    @State private var typing = false
    @State private var key = ""
    @State private var notice: String?
    @State private var failure: Failure?
    var body: some View {
        let list = store.records.filter { $0.archived != true && !$0.codes.isEmpty }.sorted { $0.title.lowercased() < $1.title.lowercased() }
        ScrollView {
            LazyVStack(spacing: 14) {
                if list.isEmpty { EmptyFold(title: "Two-factor codes", message: "When a site offers an authenticator app, scan its QR code here. Foldlatch then makes the 6-digit codes, even with no signal.").padding(.top, 30); Button("Scan a QR code") { scanning = true }.buttonStyle(PrimaryButton()).frame(maxWidth: 420) }
                ForEach(list) { r in SheetCard { VStack(alignment: .leading, spacing: 6) { NavigationLink { RecordView(id: r.id) } label: { VStack(alignment: .leading) { Text(r.title.isEmpty ? "Login" : r.title).font(.headline); if !r.subtitle.isEmpty { Text(r.subtitle).font(.subheadline).foregroundStyle(Color.inkSoft) } }.frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect) }.buttonStyle(.plain); ForEach(r.codes, id: \.field.id) { CodeRow(label: $0.field.label, code: $0.code) } } } }
                if !list.isEmpty { Text("Keeping codes beside passwords is handy, and far safer than no codes. For your most important accounts, a separate key or app is stronger still.").font(.footnote).foregroundStyle(Color.inkSoft).padding(.horizontal) }
            }.padding()
        }.foregroundStyle(Color.ink).paperBackground().navigationTitle("Two-factor codes")
        .toolbar { Menu("Add", systemImage: "plus") { Button("Scan a QR code", systemImage: "qrcode.viewfinder") { scanning = true }; Button("Move from Google Authenticator", systemImage: "arrow.right.arrow.left") { scanning = true }; Button("Type a setup key", systemImage: "keyboard") { key = ""; typing = true } } }
        .fullScreenCover(isPresented: $scanning) { ScanSheet(hint: "Point at the QR code the site shows") { t in
            if let many = CodeMigration.batch(t) { bring(many.codes, left: many.left); return true }
            guard let c = CodeSetup(t) else { return false }; Task { try? await Task.sleep(for: .milliseconds(700)); adding = c }; return true
        } }
        .alert("Setup key", isPresented: $typing) { TextField("Key from the site", text: $key).textInputAutocapitalization(.characters).autocorrectionDisabled(); Button("Next") { if let c = CodeSetup(key) { adding = c } else { failure = .init("That setup key isn’t valid. Copy it again from the site.") }; key = "" }; Button("Cancel", role: .cancel) { key = "" } }
        .sheet(item: $adding) { AddCodeView(setup: $0) }.failureAlert($failure).modifier(CallNotice())
        .alert("Google Authenticator", isPresented: .init(get: { notice != nil }, set: { if !$0 { notice = nil } })) { Button("OK") {} } message: { Text(notice ?? "") }
    }
    /// Google Authenticator splits long lists over several codes, so each scan adds what it holds and skips what is already here.
    private func bring(_ all: [CodeSetup], left: Int) {
        let known = Set(store.records.flatMap(\.codes).map(\.code.secret)), new = all.filter { !known.contains($0.code.secret) }
        let r = new.map { s in var r = PrivateRecord.blank(.login); r.title = s.issuer.isEmpty ? s.account.plain(80) : s.issuer.plain(80); r.set("Username", s.account.plain(120)); r.set("One-time code", s.link); return r }
        do { let n = r.isEmpty ? 0 : try store.add(r); notice = "Added \(n) of \(all.count + left). " + (left == 0 ? "" : String.inflect("^[\(left) account](inflect: true) can’t be used here, so keep Google Authenticator for that. ")) + "If Google Authenticator shows another code, scan that too. Check that a sign-in works before you delete the old app." } catch { failure = .init(error) }
    }
}
struct CodesEntry: View {
    @Environment(VaultStore.self) private var store
    var body: some View {
        let n = store.records.filter { $0.archived != true && !$0.codes.isEmpty }.count
        NavigationLink(value: RecordsView.Page.codes) { SheetCard { HStack(spacing: 16) {
            Image(systemName: "timer").font(.title2).foregroundStyle(Color.coral).frame(width: 54, height: 46).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) { Text("Two-factor codes").font(.headline); Text(n == 0 ? "Replaces an authenticator app" : .inflect("^[\(n) account](inflect: true)")).font(.subheadline).foregroundStyle(Color.inkSoft) }; Spacer(); Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.inkSoft).accessibilityHidden(true)
        } } }.buttonStyle(.plain)
    }
}

/// Puts a new two-factor secret with the right login. Nothing is added, or replaced, without a tap, since any web page can open a setup link.
struct AddCodeView: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let setup: CodeSetup
    @State private var query = ""
    @State private var replacing: PrivateRecord?
    @State private var done = false
    @State private var failure: Failure?
    private var issuer: String { setup.issuer.plain(80) }
    private var account: String { setup.account.plain(120) }
    private var logins: [PrivateRecord] { store.records.filter { $0.kind == .login && $0.archived != true } }
    private var likely: [PrivateRecord] { let i = issuer.lowercased(); return i.count < 2 ? [] : logins.filter { r in r.title.lowercased().contains(i) || (r.website.flatMap(PrivateRecord.host) ?? "").contains(i.filter { !$0.isWhitespace }) } }
    private var others: [PrivateRecord] { let q = query.lowercased(), known = Set(likely.map(\.id)); return logins.filter { !known.contains($0.id) && (q.isEmpty || $0.title.lowercased().contains(q) || $0.subtitle.lowercased().contains(q)) } }
    var body: some View {
        NavigationStack {
            List {
                Section { if !issuer.isEmpty { LabeledContent("From", value: issuer) }; if !account.isEmpty { LabeledContent("Account", value: account) }; if done { CodeRow(label: "Type this on the site to finish", code: setup.code) } } footer: { Text(done ? "Saved. Also save the site’s backup codes as a hidden detail, in case you lose this phone." : "Add this only if you’re setting up two-factor sign-in right now.") }
                if !done {
                    if !likely.isEmpty { Section("Add to") { ForEach(likely, content: row) } }
                    Section { Button("Make a new login", systemImage: "plus") { var r = PrivateRecord.blank(.login); r.title = issuer.isEmpty ? account.isEmpty ? "Two-factor code" : account : issuer; r.set("Username", account); put(r) } }
                    if !others.isEmpty || !query.isEmpty { Section("Other logins") { ForEach(others, content: row) } }
                }
            }.scrollContentBackground(.hidden).paperBackground().navigationTitle("Two-factor code").navigationBarTitleDisplayMode(.inline)
            .searchingLogins(!done, $query)
            .toolbar { if done { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } } else { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } } } }
            .alert("Replace the code it has?", isPresented: .init(get: { replacing != nil }, set: { if !$0 { replacing = nil } }), presenting: replacing) { r in Button("Replace", role: .destructive) { put(r) }; Button("Cancel", role: .cancel) {} } message: { r in Text("“\(r.title)” already makes codes. The old key stays in its history.") }
            .failureAlert($failure)
        }.interactiveDismissDisabled(!done)
    }
    private func row(_ r: PrivateRecord) -> some View { Button { if r.codes.isEmpty { put(r) } else { replacing = r } } label: { VStack(alignment: .leading) { Text(r.title); if !r.subtitle.isEmpty { Text(r.subtitle).font(.subheadline).foregroundStyle(Color.inkSoft) } }.foregroundStyle(Color.ink) } }
    private func put(_ record: PrivateRecord) {
        var r = record
        if let i = r.fields.firstIndex(where: { $0.style == .code }) { r.fields[i].value = setup.link } else { r.fields.append(.init(label: "One-time code", value: setup.link, secret: true, style: .code)) }
        do { try store.save(r); Haptic.unfold(); withAnimation { done = true } } catch { failure = .init(error) }
    }
}

/// Settings for filling in, saving and suggesting passwords.
struct AutoFillView: View {
    @Environment(VaultStore.self) private var store
    @State private var step = false
    @State private var failure: Failure?
    private var on: Bool { store.session.isPrimary ? store.index.autofill != nil : store.index.shown?["autofill"] ?? false }
    private var suggests: Bool { store.session.isPrimary ? store.index.suggest == true : store.index.shown?["suggest"] ?? false }
    private var cards: Bool { store.session.isPrimary ? store.index.fillCards == true : store.index.shown?["cards"] ?? false }
    var body: some View {
        PaperForm {
            Section {
                Toggle("Use Foldlatch for passwords", isOn: .init(get: { on }, set: { v in do { try store.setAutoFill(v); if v { step = true } } catch { failure = .init(error) } })).disabled(!Biometrics.isAvailable && !on)
                if on { Button("Choose Foldlatch in iOS Settings") { open() } }
            } footer: { Text(Biometrics.isAvailable ? "Fills in, saves and suggests passwords and codes in Safari and other apps. It uses a separate sealed copy of your logins, asks for \(Biometrics.name) every time, and can’t see your photos, files or notes, or any card unless you turn on Fill in cards. It works even while the vault is locked." : "Set up Face ID or Touch ID on this device first.") }
            if on {
                Section { Toggle("Suggest logins above the keyboard", isOn: .init(get: { suggests }, set: { v in do { try store.setSuggest(v) } catch { failure = .init(error) } })) } footer: { Text("Quicker, but iOS then keeps a list of your sites and usernames. Passwords are never in it. Off, you tap the key above the keyboard and choose Foldlatch.") }
                Section { Toggle("Fill in cards", isOn: .init(get: { cards }, set: { v in do { try store.setFillCards(v) } catch { failure = .init(error) } })).accessibilityIdentifier("fill-cards") } footer: { Text("When you pay online, tap the card number box, then AutoFill, then Foldlatch. After \(Biometrics.name), pick a card and the detail the box asks for: number, name, expiry or security code. Cards are never shown above the keyboard, and you can keep any card out from its menu.") }
                Section("Saving and suggesting") { Text("When you sign in somewhere new, iOS asks whether to save the login. When you sign up, it can suggest a strong password. Pick Foldlatch in iOS Settings for both to come here. Needs iOS 26.2 or later.") }
                Section("Two-factor codes") { Text("In iOS Settings, under AutoFill & Passwords, set Foldlatch as the app for setting up codes. Setup links and QR codes from the Camera then open here.") }
                Section("If someone could force you") { Text("Your face opens these logins outside the vault, so a decoy PIN doesn’t hide them. Turn this off if that’s a risk for you.") }
            }
        }.paperBackground().navigationTitle("Passwords and codes")
        .alert("One more step", isPresented: $step) { Button("Open iOS Settings") { open() }; Button("Later", role: .cancel) {} } message: { Text("Turn Foldlatch on under AutoFill & Passwords.") }.failureAlert($failure)
    }
    private func open() { ASSettingsHelper.openCredentialProviderAppSettings { _ in } }
}

private extension View {
    /// The login search, only while a login is still being picked: once the code is saved there's nothing to search.
    @ViewBuilder func searchingLogins(_ on: Bool, _ q: Binding<String>) -> some View { if on { searchable(text: q, prompt: "Search logins") } else { self } }
}
