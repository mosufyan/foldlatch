import AuthenticationServices
import SwiftUI

/// Moves passwords and passkeys between password apps through iOS itself. Nothing readable is ever written to a file.
enum CredentialTransfer {
    struct Arrived: Sendable { var from = ""; var records: [PrivateRecord] = []; var passkeys = 0; var left = 0 }

    static func read(_ d: ASExportedCredentialData) -> Arrived {
        var out = Arrived(); out.from = d.exporterDisplayName.plain(80)
        for i in d.accounts.flatMap(\.items).prefix(20_000) { out.records += records(i, &out) }
        return out
    }

    private static func text(_ f: ASImportableEditableField?) -> String { String((f?.value ?? "").prefix(100_000)) }
    private static func addSite(_ r: inout PrivateRecord, _ s: String) {
        let u = s.contains("://") ? s : "https://" + s
        if r.value("Website").isEmpty { r.set("Website", u) } else if !r.fields.contains(where: { $0.style == .url && $0.value == u }) { r.fields.append(.init(label: "Website", value: u, style: .url)) }
    }
    private static func record(_ k: PrivateRecord.Kind, _ v: [(String, String)]) -> PrivateRecord? {
        var r = PrivateRecord.blank(k); v.forEach { r.set($0.0, $0.1) }; return r.fields.contains { !$0.value.isEmpty } ? r : nil
    }

    private static func records(_ i: ASImportableItem, _ out: inout Arrived) -> [PrivateRecord] {
        var made: [PrivateRecord] = [], login: PrivateRecord?, notes: [String] = [], extra: [PrivateRecord.Field] = []
        func signIn(_ change: (inout PrivateRecord) -> Void) { var r = login ?? .blank(.login); change(&r); login = r }
        /// One login holds one of each. A second one is kept beside it, never written over the first.
        func once(_ label: String, _ v: String, secret: Bool = true) {
            guard !v.isEmpty else { return }; let had = login?.value(label) ?? ""
            if had.isEmpty { signIn { $0.set(label, v) } } else if had != v { extra.append(.init(label: "Another \(label.lowercased())", value: v, secret: secret)) }
        }
        /// Papers hold more than our fields do. The rest is added under its own name.
        func rest(_ all: [(String, ASImportableEditableField?)]) { for (l, f) in all where !text(f).isEmpty { extra.append(.init(label: l, value: text(f))) } }
        func other(_ k: PrivateRecord.Kind, _ v: [(String, String)]) { if let r = record(k, v) { made.append(r) } }
        func paper(_ name: ASImportableEditableField?, _ number: ASImportableEditableField?, _ by: ASImportableEditableField?, _ ends: ASImportableEditableField?) {
            other(.identity, [("Full name", text(name)), ("Number", text(number)), ("Issued by", text(by)), ("Expires", text(ends))])
        }
        for c in i.credentials {
            switch c {
            case .basicAuthentication(let b): signIn { _ in }; once("Username", text(b.userName), secret: false); once("Password", text(b.password))
            case .generatedPassword(let g): once("Password", g.password)
            case .totp(let t):
                guard (6...8).contains(t.digits), (10...300).contains(t.period), !t.secret.isEmpty else { out.left += 1; continue }
                let h: OneTimeCode.Hash = t.algorithm == .sha256 ? .sha256 : t.algorithm == .sha512 ? .sha512 : .sha1
                let l = OneTimeCode(secret: t.secret, hash: h, digits: Int(t.digits), period: Int(t.period)).link(issuer: t.issuer ?? "", account: t.userName ?? "")
                once("One-time code", l); signIn { if $0.value("Username").isEmpty { $0.set("Username", t.userName ?? "") } }
            case .passkey(let p):
                guard let k = Passkey(id: p.credentialID, site: p.relyingPartyIdentifier.lowercased(), user: p.userName, handle: p.userHandle, pkcs8: p.key) else { out.left += 1; continue }
                out.passkeys += 1
                signIn { $0.passkeys = ($0.passkeys ?? []) + [k]; addSite(&$0, k.site); if $0.value("Username").isEmpty { $0.set("Username", k.user) } }
            case .note(let n): notes.append(text(n.content))
            case .creditCard(let c): other(.card, [("Type", text(c.cardType)), ("Name on card", text(c.fullName)), ("Number", text(c.number)), ("Expires", text(c.expiryDate)), ("Security code", text(c.verificationNumber)), ("PIN", text(c.pin))])
            case .wifi(let w): other(.wifi, [("Network", text(w.ssid)), ("Password", text(w.passphrase))])
            case .apiKey(let k): other(.apiKey, [("Service", text(k.url)), ("Key ID", text(k.userName)), ("API key", text(k.key))])
            case .identityDocument(let p): paper(p.fullName, p.documentNumber, p.issuingAuthority, p.expiryDate); rest([("Identification number", p.identificationNumber), ("Country", p.issuingCountry), ("Nationality", p.nationality), ("Date of birth", p.birthDate), ("Place of birth", p.birthPlace), ("Sex", p.sex), ("Issued", p.issueDate)])
            case .passport(let p): paper(p.fullName, p.passportNumber, p.issuingAuthority, p.expiryDate); rest([("Type", p.passportType), ("National number", p.nationalIdentificationNumber), ("Country", p.issuingCountry), ("Nationality", p.nationality), ("Date of birth", p.birthDate), ("Place of birth", p.birthPlace), ("Sex", p.sex), ("Issued", p.issueDate)])
            case .driversLicense(let p): paper(p.fullName, p.licenseNumber, p.issuingAuthority, p.expiryDate); rest([("Class", p.licenseClass), ("Country", p.country), ("Territory", p.territory), ("Date of birth", p.birthDate), ("Issued", p.issueDate)])
            case .sshKey(let k): other(.sshKey, [("Private key", "-----BEGIN PRIVATE KEY-----\n" + k.privateKey.base64EncodedString(options: .lineLength64Characters) + "\n-----END PRIVATE KEY-----"), ("Host", k.keyComment ?? "")]) // gitleaks:allow (adds the PEM header to a key the person imports; no key here)
            case .customFields(let f):
                for x in f.fields.prefix(60) where !x.value.isEmpty { extra.append(.init(label: (x.label ?? "Detail").plain(120), value: text(x), secret: x.fieldType == .concealedString)) }
            case .address, .personName, .itemReference: out.left += 1
            @unknown default: out.left += 1
            }
        }
        if var r = login { for u in i.scope?.urls.prefix(20) ?? [] { addSite(&r, u.absoluteString) }; made.insert(r, at: 0) }
        if made.isEmpty {
            var r = PrivateRecord.blank(.note); r.set("Note", notes.joined(separator: "\n")); notes = []
            if !r.value("Note").isEmpty || !extra.isEmpty { made.append(r) }
        }
        guard !made.isEmpty else { return [] }
        let note = notes.joined(separator: "\n")
        if !note.isEmpty { made[0].fields.removeAll { $0.label == "Notes" }; made[0].fields.append(.init(label: "Notes", value: note, style: .long)) }
        made[0].fields += extra
        let tags = i.tags.prefix(20).map { $0.plain(60) }.filter { !$0.isEmpty }
        return made.map { r in
            var r = r; r.title = i.title.plain(200); if r.title.isEmpty { r.title = r.website.flatMap(PrivateRecord.host) ?? "" }
            r.favorite = i.favorite ? true : nil; r.tags = tags.isEmpty ? nil : tags; if let m = i.lastModified { r.updatedAt = min(m, .now) }
            // The other app says when the login was made, not when its password last changed, so any breach since then is shown.
            if r.mainPassword != nil { r.passwordChanged = min(i.created ?? .distantPast, .now) }; r.dateCard()
            return r
        }
    }

    // MARK: Leaving

    private static func field(_ v: String, _ secret: Bool = false, _ label: String? = nil) -> ASImportableEditableField? {
        v.isEmpty ? nil : .init(id: nil, fieldType: secret ? .concealedString : .string, value: v, label: label)
    }
    private static func item(_ r: PrivateRecord) -> ASImportableItem {
        var c: [ASImportableCredential] = [], used: Set<String> = []
        func take(_ l: String) -> String { let v = r.value(l); if !v.isEmpty { used.insert(l) }; return v }
        let signsIn = r.kind == .login || r.kind == .server
        switch r.kind {
        case .login, .server:
            let u = take("Username"), p = take("Password")
            if !(u + p).isEmpty { c.append(.basicAuthentication(.init(userName: field(u), password: field(p, true)))) }
            for f in r.fields where f.style == .code && !used.contains(f.label) {
                guard let t = OneTimeCode(f.value) else { continue }; used.insert(f.label)
                let a: ASImportableCredential.TOTP.Algorithm = t.hash == .sha256 ? .sha256 : t.hash == .sha512 ? .sha512 : .sha1
                c.append(.totp(.init(secret: t.secret, period: UInt16(t.period), digits: UInt16(t.digits), userName: u.isEmpty ? nil : u, algorithm: a, issuer: r.title)))
            }
            for k in r.passkeys ?? [] { if let d = try? k.pkcs8 { c.append(.passkey(.init(credentialID: k.id, relyingPartyIdentifier: k.site, userName: k.user, userDisplayName: k.user, userHandle: k.handle, key: d))) } }
        case .card:
            c.append(.creditCard(.init(number: field(take("Number"), true), fullName: field(take("Name on card")), cardType: field(take("Type")), verificationNumber: field(take("Security code"), true), pin: field(take("PIN"), true), expiryDate: field(take("Expires")), validFrom: nil)))
        case .wifi: c.append(.wifi(.init(ssid: field(take("Network")), networkSecurityType: nil, passphrase: field(take("Password"), true))))
        case .note: if let n = field(take("Note")) { c.append(.note(.init(content: n))) }
        default: break
        }
        if let n = field(take("Notes")) { c.append(.note(.init(content: n))) }
        // Two details can share a name, so only the one already sent is left out here.
        var sent = used
        let rest = r.fields.compactMap { f -> ASImportableEditableField? in
            if f.value.isEmpty || (f.style == .url && signsIn) || sent.remove(f.label) != nil { return nil }
            return field(f.value, f.secret, f.label)
        }
        if !rest.isEmpty { c.append(.customFields(.init(fields: rest))) }
        let urls = signsIn ? r.fields.filter { $0.style == .url && !$0.value.isEmpty }.compactMap { URL(string: $0.value.contains("://") ? $0.value : "https://" + $0.value) } : []
        return .init(id: withUnsafeBytes(of: r.id.uuid) { Data($0) }, created: r.updatedAt, lastModified: r.updatedAt, title: r.title.isEmpty ? r.kind.title : r.title, favorite: r.favorite == true, scope: urls.isEmpty ? nil : .init(urls: urls), credentials: c, tags: r.tags ?? [])
    }
    static func write(_ records: [PrivateRecord], name: String, _ version: ASExportedCredentialData.FormatVersion, now: Date = .now) -> ASExportedCredentialData {
        let a = ASImportableAccount(id: Data.random(16), userName: name, email: "", collections: [], items: records.map(item))
        return .init(accounts: [a], formatVersion: version, exporterRelyingPartyIdentifier: "foldlatch.app", exporterDisplayName: "Foldlatch", timestamp: now)
    }
}

/// Another password app sent everything over. Nothing is added until the owner says so.
struct ArrivingView: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let token: UUID
    @State private var got: CredentialTransfer.Arrived?
    @State private var added: Int?
    @State private var failure: Failure?
    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Spacer(); FoldMark()
                if let added {
                    Text("^[\(added) record](inflect: true) added").font(.display(.title)); Text("Check that a few of them work, then delete them from the other app.").foregroundStyle(Color.inkSoft)
                    Spacer(); Button("Done") { dismiss() }.buttonStyle(PrimaryButton())
                } else if let g = got { offer(g) } else { ProgressView("Receiving"); Spacer() }
            }
            .multilineTextAlignment(.center).padding(24).frame(maxWidth: 480).frame(maxWidth: .infinity).background(Color.paper).foregroundStyle(Color.ink)
            .toolbar { ToolbarItem(placement: .cancellationAction) { if added == nil { Button("Cancel", role: .cancel) { dismiss() } } } }.failureAlert($failure)
        }
        .interactiveDismissDisabled()
        .task { do { let d = try await ASCredentialImportManager().importCredentials(token: token); got = await MediaTools.work { CredentialTransfer.read(d) } } catch { failure = .init(error) } }
    }
    @ViewBuilder private func offer(_ g: CredentialTransfer.Arrived) -> some View {
        Text("Bring in ^[\(g.records.count) record](inflect: true)?").font(.display(.title))
        Text("From \(g.from.isEmpty ? "another app" : g.from). iOS handed them over directly, so there’s no file to delete.").foregroundStyle(Color.inkSoft)
        if g.passkeys > 0 { Label(String.inflect("^[\(g.passkeys) passkey](inflect: true) included"), systemImage: "person.badge.key").font(.subheadline) }
        if g.left > 0 { Label(String.inflect("^[\(g.left) detail](inflect: true) can’t be kept here, and stay in the other app."), systemImage: "exclamationmark.triangle").font(.subheadline) }
        Spacer()
        Button("Bring them in") { do { added = try store.add(g.records); got = nil; Haptic.unfold() } catch { failure = .init(error) } }.buttonStyle(PrimaryButton()).disabled(g.records.isEmpty)
    }
}

struct LeavingView: View {
    @Environment(VaultStore.self) private var store
    @State private var busy = false
    @State private var sent = false
    @State private var failure: Failure?
    private var mine: [PrivateRecord] { store.records.filter { $0.vault == nil } }
    var body: some View {
        PaperForm {
            Section {
                LabeledContent("Records", value: "\(mine.count)"); LabeledContent("Passkeys", value: "\(mine.reduce(0) { $0 + ($1.passkeys?.count ?? 0) })")
            } footer: { Text("iOS hands them straight to the app you choose, and no readable file is made. Records in shared vaults stay out. The other app will be able to read everything it gets.") }
            Button(sent ? "Sent" : "Choose the other app") { go() }.buttonStyle(PrimaryButton()).disabled(busy || sent || mine.isEmpty).listRowInsets(.init()).listRowBackground(Color.clear)
        }.paperBackground().navigationTitle("Move to another app").navigationBarTitleDisplayMode(.inline).failureAlert($failure)
    }
    private func go() {
        busy = true
        Task {
            defer { busy = false }
            guard await Reauth.ask("Send your records to another app"), let w = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return }
            store.beginWork(); defer { store.endWork() }
            do {
                let m = ASCredentialExportManager(presentationAnchor: w), o = try await m.requestExport()
                try await m.exportCredentials(CredentialTransfer.write(mine, name: store.index.displayName, o.formatVersion)); sent = true; Haptic.unfold()
            } catch let e as ASAuthorizationError where e.code == .canceled {} catch { failure = .init(error) }
        }
    }
}
