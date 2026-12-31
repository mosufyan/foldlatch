import AuthenticationServices
import SwiftUI

/// Uses only Apple's AutoFill interface, which tells us the real site or app asking. Nothing is registered with the system beforehand,
/// so iOS never holds a list of your sites, and nothing is filled without a face and a tap.
final class CredentialProvider: ASCredentialProviderViewController {
    override func prepareCredentialList(for ids: [ASCredentialServiceIdentifier]) { show(ids, codes: false) }
    override func prepareOneTimeCodeCredentialList(for ids: [ASCredentialServiceIdentifier]) { show(ids, codes: true) }
    override func provideCredentialWithoutUserInteraction(for request: any ASCredentialRequest) { extensionContext.cancelRequest(withError: ASExtensionError(.userInteractionRequired)) }
    override func prepareCredentialList(for ids: [ASCredentialServiceIdentifier], requestParameters r: ASPasskeyCredentialRequestParameters) {
        show(ids, codes: false, passkey: .init(site: r.relyingPartyIdentifier, hash: r.clientDataHash, allowed: r.allowedCredentials))
    }
    override func prepareInterface(forPasskeyRegistration request: any ASCredentialRequest) {
        guard let r = request as? ASPasskeyCredentialRequest, let who = r.credentialIdentity as? ASPasskeyCredentialIdentity, r.supportedAlgorithms.contains(where: { $0.rawValue == Passkey.es256 }) else { extensionContext.cancelRequest(withError: ASExtensionError(.failed)); return }
        put(MakePasskey(site: who.relyingPartyIdentifier, user: who.userName, handle: who.userHandle, excluded: Set((r.excludedCredentials ?? []).map(\.credentialID)), done: { [weak self] k in
            guard let self, let a = try? k.attestation() else { return }
            self.extensionContext.completeRegistrationRequest(using: ASPasskeyRegistrationCredential(relyingParty: k.site, clientDataHash: r.clientDataHash, credentialID: k.id, attestationObject: a))
        }, already: { [weak self] in self?.extensionContext.cancelRequest(withError: ASExtensionError(.matchedExcludedCredential)) }, cancel: { [weak self] in self?.stop() }))
    }
    override func prepareInterfaceToProvideCredential(for request: any ASCredentialRequest) {
        if let r = request as? ASPasskeyCredentialRequest, let who = r.credentialIdentity as? ASPasskeyCredentialIdentity { show([], codes: false, passkey: .init(site: who.relyingPartyIdentifier, hash: r.clientDataHash, allowed: [who.credentialID], at: true)); return }
        show([request.credentialIdentity.serviceIdentifier], codes: request.type == .oneTimeCode, wanted: request.credentialIdentity.recordIdentifier.flatMap(UUID.init)) }

    // MARK: Cards, one detail at a time

    /// The owner tapped a box and chose Foldlatch from AutoFill. iOS doesn't say which site, so a card is never chosen for them.
    override func prepareInterfaceForUserChoosingTextToInsert() {
        put(PickCardDetail(insert: { [weak self] t in self?.extensionContext.completeRequest(withTextToInsert: t) }, cancel: { [weak self] in self?.stop() }))
    }

    // MARK: Saving and suggesting (iOS 26.2)

    /// A suggested password that was just filled in can't show a screen, so it is sealed for the vault straight away and never lost.
    @available(iOS 26.2, *) override func performWithoutUserInteractionIfPossible(savePasswordRequest r: ASSavePasswordRequest) {
        guard AutoFillBox.isOn, let host = Self.host(r.serviceIdentifier) else { extensionContext.cancelRequest(withError: ASExtensionError(.failed)); return }
        guard r.event == .generatedPasswordFilled else { extensionContext.cancelRequest(withError: ASExtensionError(.userInteractionRequired)); return }
        do { try AutoFillBox.keep(.init(host: host, username: r.credential.user, password: r.credential.password, title: r.title, session: r.sessionID, pending: true, updates: nil)); extensionContext.completeSavePasswordRequest() }
        catch { extensionContext.cancelRequest(withError: ASExtensionError(.failed)) }
    }
    @available(iOS 26.2, *) override func prepareInterface(for r: ASSavePasswordRequest) {
        put(SaveLogin(host: Self.host(r.serviceIdentifier), title: r.title, session: r.sessionID, password: r.credential.password, username: r.credential.user, done: { [weak self] in self?.extensionContext.completeSavePasswordRequest() }, cancel: { [weak self] in self?.stop() }))
    }
    @available(iOS 26.2, *) override func performWithoutUserInteraction(generatePasswordsRequest r: ASGeneratePasswordsRequest) {
        // Never suggest a password that couldn't then be kept.
        guard AutoFillBox.isOn, Self.host(r.serviceIdentifier) != nil else { extensionContext.cancelRequest(withError: ASExtensionError(.failed)); return }
        let rules = r.passwordRulesFromQuirks ?? r.passwordFieldPasswordRules ?? r.confirmPasswordFieldPasswordRules
        var made = [ASGeneratedPassword(kind: .strong, value: PasswordRules.make(rules))]
        if rules == nil { made.append(.init(kind: .alphanumeric, value: PasswordRules.make("required: lower; required: upper; required: digit"))) }
        extensionContext.completeGeneratePasswordRequest(results: made)
    }
    /// An app's own identifier can be spelled like a website, so it never counts as one. Apps linked to a site arrive as that site.
    private static func host(_ i: ASCredentialServiceIdentifier) -> String? { site(i).flatMap(AutoFillBox.secureHost) }
    private static func site(_ i: ASCredentialServiceIdentifier) -> String? { if #available(iOS 26.2, *), i.type == .app { nil } else { i.identifier } }
    private func stop() { extensionContext.cancelRequest(withError: ASExtensionError(.userCanceled)) }

    private func show(_ ids: [ASCredentialServiceIdentifier], codes: Bool, wanted: UUID? = nil, passkey: PasskeyAsk? = nil) {
        put(PickLogin(asking: ids.compactMap(Self.site), codes: codes, wanted: wanted, passkey: passkey, sign: { [weak self] k in
            guard let self, let passkey, k.site == passkey.site, let s = try? k.sign(passkey.hash) else { return }
            self.extensionContext.completeAssertionRequest(using: ASPasskeyAssertionCredential(userHandle: k.handle, relyingParty: k.site, signature: s.signature, clientDataHash: passkey.hash, authenticatorData: s.auth, credentialID: k.id))
        }, use: { [weak self] l in
            guard let c = self?.extensionContext else { return }
            if codes { guard let code = l.code.flatMap({ OneTimeCode($0) })?.code() else { return }; c.completeOneTimeCodeRequest(using: ASOneTimeCodeCredential(code: code)) }
            else { c.completeRequest(withSelectedCredential: ASPasswordCredential(user: l.username, password: l.password)) }
        }, cancel: { [weak self] in self?.stop() }))
    }
    private func put(_ screen: some View) {
        let v = UIHostingController(rootView: screen)
        children.forEach { $0.view.removeFromSuperview(); $0.removeFromParent() }
        addChild(v); v.view.frame = view.bounds; v.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]; view.addSubview(v.view); v.didMove(toParent: self)
    }
}

/// A site asking to sign in with a passkey. iOS has already checked that the page or app belongs to `site`.
struct PasskeyAsk { let site: String, hash: Data, allowed: [Data]; var at = false }

struct PickLogin: View {
    let asking: [String], codes: Bool, wanted: UUID?; var passkey: PasskeyAsk?; var sign: (Passkey) -> Void = { _ in }; let use: (AutoFillBox.Login) -> Void, cancel: () -> Void
    @State private var all: [AutoFillBox.Login] = []
    @State private var open = false
    @State private var problem: String?
    @State private var query = ""
    @State private var odd: AutoFillBox.Login?
    private var site: String? { passkey?.site ?? asking.lazy.compactMap(AutoFillBox.host).first }
    private var keys: [Passkey] { guard let passkey else { return [] }; return all.flatMap { $0.passkeys ?? [] }.filter { $0.site == passkey.site && (passkey.allowed.isEmpty || passkey.allowed.contains($0.id)) }.sorted { $0.made > $1.made } }
    private var usable: [AutoFillBox.Login] { codes ? all.filter { $0.code != nil } : all.filter { !$0.password.isEmpty } }
    private var matching: [AutoFillBox.Login] { AutoFillBox.matches(usable, asking: asking) }
    private var found: [AutoFillBox.Login] { let q = query.trimmingCharacters(in: .whitespaces); return q.count < 2 ? [] : usable.filter { l in !matching.contains(l) && ([l.title, l.username] + l.hosts).contains { $0.localizedCaseInsensitiveContains(q) } } }
    var body: some View {
        NavigationStack {
            List {
                Section { Label(site.map(AutoFillBox.shown) ?? "This page or app didn’t say which site it is", systemImage: site == nil ? "exclamationmark.triangle" : "globe").font(.headline) } header: { Text("Asking") }
                if let problem { Section { Text(problem); Button("Try again") { unlock() } } }
                else if open {
                    if !keys.isEmpty { Section("Passkeys") { ForEach(keys) { k in Button { sign(k) } label: { Label { VStack(alignment: .leading) { Text(k.user.isEmpty ? k.site : k.user); Text("Made \(k.made.formatted(date: .abbreviated, time: .omitted))").font(.subheadline).foregroundStyle(.secondary) } } icon: { Image(systemName: "person.badge.key") }.foregroundStyle(.primary) } } } }
                    if !matching.isEmpty { Section("For this site") { ForEach(matching) { l in Button { use(l) } label: { row(l) } } } }
                    else if keys.isEmpty { Section { Text("Nothing is saved for exactly this address.").foregroundStyle(.secondary) } }
                    if !found.isEmpty { Section { ForEach(found) { l in Button { odd = l } label: { row(l) } } } header: { Text("Saved for other sites") } }
                }
            }
            .searchable(text: $query, prompt: "Search other logins").navigationTitle("Foldlatch").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel, action: cancel) } }
            .alert("This was saved for a different site", isPresented: .init(get: { odd != nil }, set: { if !$0 { odd = nil } }), presenting: odd) { l in Button("Fill in anyway", role: .destructive) { use(l) }; Button("Cancel", role: .cancel) {} } message: { l in Text("Saved for: \(l.hosts.map(AutoFillBox.shown).joined(separator: ", "))\nAsking now: \(site.map(AutoFillBox.shown) ?? "unknown")\n\nFake sites look just like real ones. Continue only if you’re sure.") }
        }.tint(Color(red: 0.72, green: 0.25, blue: 0.22)).task { unlock() }
    }
    private func row(_ l: AutoFillBox.Login) -> some View { VStack(alignment: .leading) { Text(l.title); Text(l.username).font(.subheadline).foregroundStyle(.secondary) }.foregroundStyle(.primary) }
    private func unlock() { problem = nil; Task { do { all = try await AutoFillBox.unlock().logins; open = true; if passkey?.at == true, let k = keys.first { sign(k) } else if let l = matching.first(where: { $0.id == wanted }) { use(l) } } catch let e as VaultError { problem = "AutoFill needs setting up again. Open Foldlatch, then Settings, and turn AutoFill off and on. (\(e.localizedDescription))" } catch { problem = "Foldlatch didn’t open. Try again." } } }
}

/// "Make a passkey?" Nothing is given to the site until the private half is safely sealed.
struct MakePasskey: View {
    let site: String, user: String, handle: Data, excluded: Set<Data>, done: (Passkey) -> Void, already: () -> Void, cancel: () -> Void
    @State private var busy = false
    @State private var problem: String?
    var body: some View {
        NavigationStack {
            Form {
                Section { LabeledContent("Site", value: AutoFillBox.shown(site)); if !user.isEmpty { LabeledContent("Account", value: user) } } footer: { Text("A passkey signs you in with your face. There’s nothing to type, so there’s nothing a fake site can steal.") }
                if let problem { Section { Text(problem) } }
                Section { Button(action: make) { Text("Make a passkey").font(.headline).frame(maxWidth: .infinity, minHeight: 34) }.buttonStyle(.borderedProminent).listRowInsets(.init()).listRowBackground(Color.clear).disabled(busy) } footer: { Text("Open Foldlatch soon and back up. If this phone is lost, a passkey that isn’t in a backup is lost with it.") }
            }.navigationTitle("New passkey").navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel, action: cancel) } }
        }.tint(Color(red: 0.72, green: 0.25, blue: 0.22))
    }
    private func make() {
        busy = true; problem = nil
        Task {
            defer { busy = false }
            do {
                let o = try await AutoFillBox.unlock(); if o.logins.contains(where: { ($0.passkeys ?? []).contains { excluded.contains($0.id) } }) { already(); return }
                let k = Passkey(site: site, user: user, handle: handle), old = o.logins.first { $0.hosts.contains(site) && !user.isEmpty && $0.username.caseInsensitiveCompare(user) == .orderedSame }; _ = try k.attestation()
                let s = AutoFillBox.Saved(host: site, username: user, password: "", title: nil, session: UUID().uuidString, pending: false, updates: old?.id, passkey: k); try AutoFillBox.keep(s)
                var l = old ?? .init(id: s.id, title: site, hosts: [site], username: user, password: "", code: nil); l.passkeys = (l.passkeys ?? []).filter { !($0.site == site && $0.handle == handle) } + [k]
                try? AutoFillBox.write(o.logins.filter { $0.id != l.id } + [l], o.key); done(k)
            } catch let e as VaultError { problem = "AutoFill needs setting up again. Open Foldlatch, then Settings, Passwords and codes. (\(e.localizedDescription))" } catch { problem = "No passkey was made. Try again." }
        }
    }
}

/// "Save this password?" Shows exactly what will be kept and where, and asks for a face before anything changes.
struct SaveLogin: View {
    let host: String?, title: String?, session: String, password: String
    @State var username: String
    let done: () -> Void, cancel: () -> Void
    @State private var shown = false
    @State private var busy = false
    @State private var problem: String?
    @State private var same: (AutoFillBox.Opened, AutoFillBox.Login)?
    var body: some View {
        NavigationStack {
            Form {
                if let host {
                    Section { LabeledContent("Site", value: AutoFillBox.shown(host)); TextField("Username or email", text: $username).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.emailAddress)
                        HStack { Text(shown ? password : "••••••••").font(.system(.body, design: .monospaced)).privacySensitive(); Spacer(); Button(shown ? "Hide" : "Show", systemImage: shown ? "eye.slash" : "eye") { shown.toggle() }.labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44) }
                    } footer: { Text("It’s sealed on this phone, and only your vault can open it.") }
                    if let problem { Section { Text(problem) } }
                    Section { Button { save(host) } label: { Text("Save in Foldlatch").font(.headline).frame(maxWidth: .infinity, minHeight: 34) }.buttonStyle(.borderedProminent).listRowInsets(.init()).listRowBackground(Color.clear).disabled(busy) }
                } else { Text("Foldlatch saves passwords only from secure pages, and from apps linked to a website.") }
            }.navigationTitle("New login").navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel, action: cancel) } }
            .alert("You already have this login", isPresented: .init(get: { same != nil }, set: { if !$0 { same = nil } })) { [same] in
                Button("Update the password") { if let same, let host { keep(host, same.0, updating: same.1) } }; Button("Save as another login") { if let same, let host { keep(host, same.0, updating: nil) } }; Button("Cancel", role: .cancel) {}
            } message: { Text("The old password stays in the login’s history.") }
        }.tint(Color(red: 0.72, green: 0.25, blue: 0.22))
    }
    private func save(_ host: String) {
        busy = true; problem = nil
        Task {
            defer { busy = false }
            do {
                let o = try await AutoFillBox.unlock(), mine = o.logins.filter { $0.hosts.contains(host) && $0.username.caseInsensitiveCompare(username) == .orderedSame }
                if mine.contains(where: { $0.password == password }) { done() } else if let m = mine.first { same = (o, m) } else { keep(host, o, updating: nil) }
            } catch let e as VaultError { problem = "AutoFill needs setting up again. Open Foldlatch, then Settings, Passwords and codes. (\(e.localizedDescription))" } catch { problem = "Nothing was saved. Try again." }
        }
    }
    private func keep(_ host: String, _ opened: AutoFillBox.Opened, updating old: AutoFillBox.Login?) {
        do {
            let s = AutoFillBox.Saved(host: host, username: username, password: password, title: title, session: session, pending: false, updates: old?.id); try AutoFillBox.keep(s)
            // Also usable at once, before Foldlatch is next opened. The sealed copy above is the one that counts.
            let l = AutoFillBox.Login(id: old?.id ?? s.id, title: old?.title ?? title ?? host, hosts: old?.hosts ?? [host], username: old?.username ?? username, password: password, code: old?.code, passkeys: old?.passkeys)
            try? AutoFillBox.write(opened.logins.filter { $0.id != l.id } + [l], opened.key); done()
        } catch { problem = "Nothing was saved. \(error.localizedDescription)" }
    }
}

/// Cards, then the detail the box wants. Numbers are shown only as their last four until one is picked.
struct PickCardDetail: View {
    let insert: (String) -> Void, cancel: () -> Void
    @State private var cards: [AutoFillBox.Card] = []
    @State private var open = false
    @State private var problem: String?
    var body: some View {
        NavigationStack {
            List {
                if let problem { Section { Text(problem); Button("Try again") { unlock() } } }
                else if open && cards.isEmpty { Section { Text("No cards are set to fill in. In Foldlatch, open Settings, Passwords and codes, and turn on Fill in cards.").foregroundStyle(.secondary) } }
                else { ForEach(cards) { c in Section { ForEach(AutoFillBox.details(c), id: \.label) { d in Button { insert(d.value) } label: { LabeledContent(d.label) { Text(d.secret ? (d.label == "Card number" ? "•••• \(AutoFillBox.lastFour(c))" : "•••") : d.value).monospacedDigit() } }.foregroundStyle(.primary) } } header: { Text("\(c.title)  •••• \(AutoFillBox.lastFour(c))") } } }
            }
            .navigationTitle("Fill in a card").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel, action: cancel) } }
        }.tint(Color(red: 0.72, green: 0.25, blue: 0.22)).task { unlock() }
    }
    private func unlock() { problem = nil; Task { do { cards = try await AutoFillBox.unlock().cards; open = true } catch let e as VaultError { problem = "AutoFill needs setting up again. Open Foldlatch, then Settings, Passwords and codes. (\(e.localizedDescription))" } catch { problem = "Foldlatch couldn’t open. Try again." } } }
}
