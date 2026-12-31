import SwiftUI
import UniformTypeIdentifiers

extension PrivateRecord.Kind {
    var title: String { switch self { case .login: "Login"; case .apiKey: "API key"; case .token: "Token"; case .sshKey: "SSH key"; case .note: "Secure note"; case .card: "Card"; case .bank: "Bank account"; case .identity: "ID or passport"; case .wifi: "Wi-Fi"; case .server: "Server"; case .database: "Database"; case .license: "Software licence"; case .membership: "Membership"; case .wallet: "Crypto wallet"; case .contact: "Contact" } }
    var symbol: String { switch self { case .login: "key"; case .apiKey: "curlybraces"; case .token: "ticket"; case .sshKey: "terminal"; case .note: "note.text"; case .card: "creditcard"; case .bank: "building.columns"; case .identity: "person.text.rectangle"; case .wifi: "wifi"; case .server: "server.rack"; case .database: "cylinder.split.1x2"; case .license: "seal"; case .membership: "star.square"; case .wallet: "bitcoinsign.circle"; case .contact: "person.crop.circle" } }
}

/// A secret that starts hidden and hides itself again: after 30 seconds, when the app isn't in front, and while the screen is recorded or mirrored.
/// Assistants that read the screen can only read what is showing.
struct SecretText: View {
    let value: String, name: String
    @Binding var shown: Bool
    var long = false
    @Environment(\.scenePhase) private var phase
    @Environment(\.isSceneCaptured) private var captured
    private var visible: Bool { shown && phase == .active && !captured }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(visible ? value : "••••••••").font(.system(.body, design: .monospaced)).lineLimit(long && !visible ? 1 : nil).accessibilityLabel(visible ? value : "\(name), hidden").privacySensitive()
            if shown, captured { Text("Hidden while the screen is recorded or mirrored").font(.caption).foregroundStyle(Color.inkSoft) }
        }
        .task(id: shown) { if shown { try? await Task.sleep(for: .seconds(30)); if !Task.isCancelled { shown = false } } }
        .onChange(of: phase) { _, p in if p != .active { shown = false } }
    }
}

struct RecordsView: View {
    enum Page: Hashable { case health, links, shared, cards, codes, passkeys, expiring, leave, trash }
    enum Show: Hashable { case all, favorites, archive, kind(PrivateRecord.Kind), tag(String) }
    @Environment(VaultStore.self) private var store
    @State private var editing: PrivateRecord?
    @State private var show = Show.all
    @State private var importing = false
    @State private var notice: String?
    @State private var failure: Failure?
    private var tags: [String] { Set(store.records.flatMap { $0.tags ?? [] }).sorted() }
    private var kinds: [PrivateRecord.Kind] { PrivateRecord.Kind.allCases.filter { k in store.records.contains { $0.kind == k } } }
    private var list: [PrivateRecord] {
        store.records.filter { r in
            switch show { case .all: r.archived != true; case .archive: r.archived == true; case .favorites: r.favorite == true && r.archived != true; case .kind(let k): r.kind == k && r.archived != true; case .tag(let t): r.tags?.contains(t) == true && r.archived != true }
        }.sorted { ($0.favorite == true ? 0 : 1, $0.title.lowercased()) < ($1.favorite == true ? 0 : 1, $1.title.lowercased()) }
    }
    var body: some View {
        ScrollView {
            LazyVStack(spacing: 14) {
                if show == .all { CardsEntry(); CodesEntry(); PasskeysEntry(); ExpiryEntry() }; if !store.records.isEmpty { HealthCard() }
                if show != .all { HStack { Text(name(show)).font(.display(.title3)); Spacer(); Button("Show all") { withAnimation { show = .all } }.font(.subheadline.weight(.medium)).frame(minHeight: 44) } }
                ForEach(list) { r in NavigationLink(value: r) { RecordRow(record: r) }.buttonStyle(.plain) }
            }.padding()
            if store.records.isEmpty { EmptyFold(title: "Passwords, keys and notes", message: "Keep logins, API keys, tokens, cards and secure notes here, sealed the same way as your photos. Moving from another password app? Import its export file from the menu.") }
            else if list.isEmpty { EmptyFold(title: "Nothing here", message: "No records match this view.") }
        }.foregroundStyle(Color.ink).paperBackground().navigationTitle("Records")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { Menu("Show", systemImage: "line.3.horizontal.decrease") { Picker("Show", selection: $show) {
                Label("Everything", systemImage: "tray.full").tag(Show.all); Label("Favourites", systemImage: "heart").tag(Show.favorites); Label("Archive", systemImage: "archivebox").tag(Show.archive)
                ForEach(kinds, id: \.self) { Label($0.title, systemImage: $0.symbol).tag(Show.kind($0)) }
                ForEach(tags, id: \.self) { Label($0, systemImage: "tag").tag(Show.tag($0)) }
            } } }
            BarItems { Menu("More", systemImage: "ellipsis") {
                Button("Import from another app", systemImage: "square.and.arrow.down") { importing = true }
                NavigationLink(value: Page.leave) { Label("Move to another app", systemImage: "square.and.arrow.up") }
                NavigationLink(value: Page.health) { Label("Password check", systemImage: "checkmark.shield") }
                NavigationLink(value: Page.shared) { Label("Shared vaults", systemImage: "person.2") }
                NavigationLink(value: Page.links) { Label("Links you’ve shared", systemImage: "link") }
                NavigationLink(value: Page.trash) { Label("Recently Deleted", systemImage: "trash") }
            }; Menu("Add", systemImage: "plus") { ForEach(PrivateRecord.Kind.allCases, id: \.self) { k in Button(k.title, systemImage: k.symbol) { editing = .blank(k) } } } }
        }
        .navigationDestination(for: PrivateRecord.self) { RecordView(id: $0.id) }
        .navigationDestination(for: Page.self) { switch $0 { case .health: HealthView(); case .links: LinksView(); case .shared: SharedVaultsView(); case .cards: CardsView(); case .codes: CodesView(); case .expiring: ExpiringView(); case .passkeys: PasskeysView(); case .leave: Slowed { LeavingView() }; case .trash: DeletedRecordsView() } }
        .sheet(item: $editing) { RecordEditor(record: $0) }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.commaSeparatedText, .json, UTType(filenameExtension: "1pux") ?? .data, .data]) { bring($0) }
        .alert("Foldlatch", isPresented: .init(get: { notice != nil }, set: { if !$0 { notice = nil } })) { Button("OK") {} } message: { Text(notice ?? "") }.failureAlert($failure)
    }
    private func name(_ s: Show) -> String { switch s { case .all: "Everything"; case .favorites: "Favourites"; case .archive: "Archive"; case .kind(let k): k.title; case .tag(let t): t } }
    private func bring(_ r: Result<URL, Error>) {
        do {
            let u = try r.get(), ok = u.startAccessingSecurityScopedResource(); defer { if ok { u.stopAccessingSecurityScopedResource() } }
            guard try u.fileSize() <= RecordImport.maxBytes else { throw VaultError.unsupported }
            let d = try Data(contentsOf: u); Task { do {
            let found = try await MediaTools.work { try RecordImport.read(d) }, n = try store.add(found), same = found.count - n
            Haptic.unfold(); notice = "\(n) added\(same > 0 ? ", and \(same) already here" : ""). Now delete the export file, and empty it from Recently Deleted: it holds every password in plain text."
            } catch { failure = .init(error) } }
        } catch { failure = .init(error) }
    }
}
struct RecordRow: View {
    let record: PrivateRecord
    var body: some View {
        SheetCard { HStack(spacing: 16) {
            Image(systemName: record.kind.symbol).font(.title2).foregroundStyle(Color.coral).frame(width: 54).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) { Text(record.title.isEmpty ? record.kind.title : record.title).font(.headline); Text(record.subtitle.isEmpty ? record.kind.title : record.subtitle).font(.subheadline).foregroundStyle(Color.inkSoft).lineLimit(1) }
            Spacer(minLength: 0)
            if record.vault != nil { Image(systemName: "person.2").foregroundStyle(Color.inkSoft).accessibilityLabel("Shared") }
            if record.favorite == true { Image(systemName: "heart.fill").foregroundStyle(Color.coral).accessibilityLabel("Favourite") }
        } }
    }
}

struct RecordView: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    @State private var shown: Set<UUID> = []
    @State private var editing = false
    @State private var deleting = false
    @State private var linking = false
    @State private var past = false
    @State private var copied: UUID?
    @State private var dropping: Passkey?
    @State private var visiting: URL?
    @State private var finding = false
    @State private var failure: Failure?
    var body: some View {
        if let r = store.records.first(where: { $0.id == id }) {
            PaperList {
                if r.isMoney { MoneyCard(record: r).listRowInsets(.init()).listRowBackground(Color.clear).padding(.vertical, 6) }
                let wrong = problems(r)
                if !wrong.isEmpty {
                    Section {
                        ForEach(wrong, id: \.self) { p in Label(p == .breached ? store.index.breached?[id].map { "\($0) was breached" } ?? p.title : p.title, systemImage: p.symbol).foregroundStyle(Color.coral) }
                        if PasswordChange.site(r) != nil { change(r) }
                        if wrong.contains(.breached) { Button("I’ve already changed this password", systemImage: "checkmark") { set { $0.passwordChanged = .now } }.accessibilityIdentifier("breach-done") }
                    } footer: { Text("Change your password on the site, then save the new one here.") }
                }
                if let v = r.vault.flatMap(store.shared) { Label(String.inflect("Shared in \(v.name) with ^[\(v.members.count - 1) other](inflect: true)"), systemImage: "person.2").font(.subheadline) }
                ForEach(r.fields.filter { !$0.value.isEmpty }) { f in if f.style == .code, let c = OneTimeCode(f.value) { CodeRow(label: f.label, code: c) } else { row(f) } }
                if let k = r.passkeys, !k.isEmpty { Section { ForEach(k) { k in HStack { Label { VStack(alignment: .leading, spacing: 2) { Text("Passkey"); Text("\(k.site), made \(k.made.formatted(date: .abbreviated, time: .omitted))").font(.subheadline).foregroundStyle(Color.inkSoft) } } icon: { Image(systemName: "person.badge.key") }; Spacer(); Button("Delete passkey", systemImage: "trash", role: .destructive) { checked(r, "Delete a passkey") { dropping = k } }.labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(Color.coral).frame(minWidth: 44, minHeight: 44) } } } footer: { Text("Passkeys fill in with your face. They’re never included when you share a login.") } }
                if let e = r.expires { LabeledContent("Reminder", value: e.formatted(date: .long, time: .omitted)) }
                if let t = r.tags { LabeledContent("Tags", value: t.joined(separator: ", ")) }
                if let h = r.history, !h.isEmpty { Section { DisclosureGroup("Earlier secrets", isExpanded: .init(get: { past }, set: { on in if on { checked(r, "Show earlier secrets") { past = true } } else { past = false } })) { ForEach(Array(h.enumerated()), id: \.offset) { _, c in PastRow(change: c) } } } footer: { Text("Kept in case a site refused your new password.") } }
                Section { Button("Share by link", systemImage: "link") { checked(r, "Share these details") { linking = true } }; Button("Delete record", systemImage: "trash", role: .destructive) { deleting = true }
                    .confirmationDialog("Delete this record?", isPresented: $deleting, titleVisibility: .visible) { Button("Delete", role: .destructive) { do { let v = r.vault; try store.deleteRecord(id); dismiss(); if let v { Task { try? await store.sync(v) } } } catch { failure = .init(error) } } } message: { Text((r.vault == nil ? "" : "This removes it from the shared vault for everyone, and it goes to the other people’s archives. ") + "It waits in Recently Deleted for 30 days." + (r.passkeys?.isEmpty == false ? " Until you put it back, its passkeys can’t sign you in." : "")) }.failureAlert($failure)
                 } footer: { Text("Copied details clear from the clipboard after a minute, and never go to your other devices.") }
            }.paperBackground().navigationTitle(r.title.isEmpty ? r.kind.title : r.title)
            .confirmationDialog("Delete this passkey?", isPresented: .init(get: { dropping != nil }, set: { if !$0 { dropping = nil } }), titleVisibility: .visible, presenting: dropping) { k in Button("Delete passkey", role: .destructive) { set { $0.passkeys?.removeAll { $0.id == k.id }; if $0.passkeys?.isEmpty == true { $0.passkeys = nil } } } } message: { k in Text("You won’t be able to sign in to \(k.site) with it again. Make sure you have another way in.") }
            .toolbar {
                BarItems { Menu("More", systemImage: "ellipsis") {
                    if PasswordChange.site(r) != nil { change(r) }
                    Button(r.favorite == true ? "Remove favourite" : "Favourite", systemImage: "heart") { set { $0.favorite = $0.favorite == true ? nil : true } }
                    if r.kind == .login || (r.kind == .card && store.index.fillCards == true), store.index.autofill != nil { Button(r.autofill == false ? "Allow in AutoFill" : "Keep out of AutoFill", systemImage: "rectangle.and.pencil.and.ellipsis") { set { $0.autofill = $0.autofill == false ? nil : false } } }
                    Button(r.archived == true ? "Take out of archive" : "Archive", systemImage: "archivebox") { set { $0.archived = $0.archived == true ? nil : true } }
                    if let all = store.index.shared?.filter({ $0.role != .viewer }), !all.isEmpty, r.vault == nil { Menu("Move to shared vault", systemImage: "person.2") { ForEach(all) { v in Button(v.name) { set { $0.vault = v.id }; Task { do { try await store.sync(v.id) } catch { failure = .init(error) } } } } } }
                }; Button("Edit") { checked(r, "Edit these details") { editing = true } }.disabled(r.vault.flatMap(store.shared)?.role == .viewer) }
            }
            .navigationDestination(item: $visiting) { BrowserView(start: $0) }
            .sheet(isPresented: $editing) { RecordEditor(record: r) }.sheet(isPresented: $linking) { NavigationStack { InPlus(perk: .links) { LinkView(items: [], records: [r]) } } }
        }
    }
    /// What makes this login's password worth changing, the most urgent first.
    private func problems(_ r: PrivateRecord) -> [SecretCheck.Problem] {
        guard r.kind == .login, r.archived != true else { return [] }
        let c = SecretCheck.run(store.records, leaked: store.leaked, breached: store.breachedNow)
        return [.leaked, .breached, .reused, .weak].filter { c.found[$0]?.contains(id) == true }
    }
    /// Asks the saved site where its change page is, then opens it. Nothing is contacted before the tap.
    private func change(_ r: PrivateRecord) -> some View {
        Button(finding ? "Opening…" : "Change password on the site", systemImage: "safari") {
            guard !finding, let s = PasswordChange.site(r) else { return }; finding = true
            Task { let u = await PasswordChange.page(s); finding = false; if !store.isClosed { visiting = u } }
        }.disabled(finding).accessibilityIdentifier("change-on-site")
    }
    private func set(_ c: (inout PrivateRecord) -> Void) { do { try store.edit(id, c); Haptic.tap() } catch { failure = .init(error) } }
    @ViewBuilder private func row(_ f: PrivateRecord.Field) -> some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 3) {
                Text(f.label).font(.caption).foregroundStyle(Color.inkSoft)
                if f.secret { SecretText(value: f.value, name: f.label, shown: .init(get: { shown.contains(f.id) }, set: { if $0 { shown.insert(f.id) } else { shown.remove(f.id) } }), long: f.style == .long) } else { Text(f.value).textSelection(.enabled) }
                if f.secret, f.value.unicodeScalars.count != f.value.plain(.max).unicodeScalars.count, f.style != .long { Label("Contains characters you can’t see", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Color.coral) }
            }; Spacer()
            if f.secret { Button(shown.contains(f.id) ? "Hide" : "Show", systemImage: shown.contains(f.id) ? "eye.slash" : "eye") { if shown.remove(f.id) == nil { guarded(f) { shown.insert(f.id) } } }.frame(minWidth: 44, minHeight: 44) }
            Button("Copy \(f.label)", systemImage: copied == f.id ? "checkmark" : "doc.on.doc") { guarded(f) { UIPasteboard.general.setSecret(f.label == "Number" ? PaymentTools.digits(f.value).isEmpty ? f.value : f.value.filter { !$0.isWhitespace } : f.value); copied = f.id; Haptic.tap() } }.frame(minWidth: 44, minHeight: 44)
        }.labelStyle(.iconOnly).buttonStyle(.borderless)
    }
    private func checked(_ r: PrivateRecord, _ why: String, _ go: @escaping () -> Void) { guard r.isMoney else { go(); return }; Task { if await Reauth.ask(why) { go() } } }
    private func guarded(_ f: PrivateRecord.Field, _ go: @escaping () -> Void) {
        guard f.secret, store.records.first(where: { $0.id == id })?.isMoney == true else { go(); return }
        Task { if await Reauth.ask("Show your \(f.label.lowercased())") { go() } }
    }
}
private struct PastRow: View {
    let change: PrivateRecord.Change
    @State private var shown = false
    var body: some View { HStack { VStack(alignment: .leading, spacing: 3) { Text("\(change.label), until \(change.date.formatted(date: .abbreviated, time: .omitted))").font(.caption).foregroundStyle(Color.inkSoft); SecretText(value: change.value, name: change.label, shown: $shown) }; Spacer(); Button(shown ? "Hide" : "Show", systemImage: shown ? "eye.slash" : "eye") { shown.toggle() }.labelStyle(.iconOnly).buttonStyle(.borderless).frame(minWidth: 44, minHeight: 44) } }
}
struct CodeRow: View {
    let label: String, code: OneTimeCode
    @State private var copied = false
    var body: some View {
        TimelineView(.periodic(from: .init(timeIntervalSince1970: 0), by: 1)) { t in
            let c = code.code(at: t.date), left = code.secondsLeft(at: t.date), half = c.count / 2
            HStack {
                VStack(alignment: .leading, spacing: 3) { Text(label).font(.caption).foregroundStyle(Color.inkSoft); Text("\(c.prefix(half)) \(c.dropFirst(half))").font(.system(.title2, design: .monospaced, weight: .medium)).contentTransition(.numericText()).animation(.default, value: c).accessibilityLabel(c.map(String.init).joined(separator: " ")) }; Spacer()
                Gauge(value: Double(left), in: 0...Double(code.period)) { Text("\(left)").font(.caption2.monospacedDigit()) }.gaugeStyle(.accessoryCircularCapacity).scaleEffect(0.7).tint(left <= 5 ? Color.coral : Color.ink).accessibilityLabel("Changes in \(left) seconds")
                Button("Copy \(label)", systemImage: copied ? "checkmark" : "doc.on.doc") { UIPasteboard.general.setSecret(c); copied = true; Haptic.tap() }.labelStyle(.iconOnly).buttonStyle(.borderless).frame(minWidth: 44, minHeight: 44)
            }
        }
    }
}

struct RecordEditor: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var record: PrivateRecord
    @State private var tags = ""
    @State private var generating: UUID?
    @State private var scanning: UUID?
    @State private var failure: Failure?
    /// The record as it was before this edit, or nil for a new one.
    private var was: PrivateRecord? { store.records.first { $0.id == record.id } }
    var body: some View {
        NavigationStack {
            PaperForm {
                if record.isMoney { MoneyEditorHeader(record: $record) }
                Section { TextField("Title", text: $record.title) }
                Section { ForEach($record.fields) { $f in if !(record.kind == .card && f.label == "Type") { field($f) } } }
                Section { Button("Add a detail", systemImage: "plus") { record.fields.append(.init(label: "Detail")) }; Button("Add a hidden detail", systemImage: "eye.slash") { record.fields.append(.init(label: "Hidden detail", secret: true)) } }
                Section { TextField("Tags, separated by commas", text: $tags).textInputAutocapitalization(.never); Toggle("Remind me before a date", isOn: .init(get: { record.expires != nil }, set: { record.expires = $0 ? (record.kind == .card ? PaymentTools.expiry(record.value("Expires")) : nil) ?? .now.addingTimeInterval(90 * 86_400) : nil })); if record.expires != nil { DatePicker("Date", selection: .init(get: { record.expires ?? .now }, set: { record.expires = $0 }), displayedComponents: .date) } }
            }.paperBackground().navigationTitle(record.kind.title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }; ToolbarItem(placement: .confirmationAction) { Button("Save", action: save) } }.failureAlert($failure)
            .sheet(isPresented: .init(get: { generating != nil }, set: { if !$0 { generating = nil } })) { GeneratorView { set(generating, $0) } }
            .fullScreenCover(isPresented: .init(get: { scanning != nil }, set: { if !$0 { scanning = nil } })) { ScanSheet(hint: "Point at the QR code the site shows") { t in guard OneTimeCode(t) != nil else { return false }; set(scanning, t); return true } }
            .onAppear { tags = (record.tags ?? []).joined(separator: ", ") }
        }.interactiveDismissDisabled()
    }
    private func set(_ id: UUID?, _ v: String) { if let i = record.fields.firstIndex(where: { $0.id == id }) { record.fields[i].value = v } }
    private func save() {
        let t = tags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }; record.tags = t.isEmpty ? nil : t
        if record.badCode(since: was) { failure = .init("That one-time code setup key isn’t valid. Scan the QR code, or paste the key the site shows."); return }
        if record.kind == .card { record.expires = PaymentTools.end(typed: record.value("Expires"), was: was?.value("Expires") ?? "", date: record.expires, had: was?.expires); if record.value("Type").isEmpty { record.set("Type", "Credit") } }
        do { try store.save(record); Haptic.crease(); dismiss(); if let v = record.vault { Task { try? await store.sync(v) } } } catch { failure = .init(error) }
    }
    @ViewBuilder private func field(_ b: Binding<PrivateRecord.Field>) -> some View {
        let f = b.wrappedValue
        VStack(alignment: .leading, spacing: 4) {
            if ["Detail", "Hidden detail"].contains(f.label) || !PrivateRecord.blank(record.kind).fields.contains(where: { $0.label == f.label }) { TextField("Name", text: b.label).font(.caption) } else { Text(f.label).font(.caption).foregroundStyle(Color.inkSoft) }
            HStack {
                TextField(f.style == .code ? "Setup key or otpauth link" : f.label, text: b.value, axis: f.style == .long ? .vertical : .horizontal)
                    .autocorrectionDisabled(f.secret || f.style != .long).textInputAutocapitalization(f.secret || f.style == .url || f.style == .code || [.login, .apiKey, .token, .server, .database, .sshKey].contains(record.kind) && f.style != .long ? .never : .sentences)
                    .font(f.secret ? .system(.body, design: .monospaced) : .body).keyboardType(f.style == .url ? .URL : record.kind == .card && ["Number", "Security code", "PIN"].contains(f.label) ? .numberPad : record.kind == .card && f.label == "Expires" ? .numbersAndPunctuation : f.secret ? .asciiCapable : .default).writingToolsBehavior(.disabled).accessibilityIdentifier("field-\(f.label)")
                if f.secret, f.style == nil, f.label.localizedCaseInsensitiveContains("password") || f.label == "Passphrase" { Button("Make a strong one", systemImage: "wand.and.sparkles") { generating = f.id }.labelStyle(.iconOnly).buttonStyle(.borderless).frame(minWidth: 44, minHeight: 44) }
                if f.style == .code { Button("Scan QR code", systemImage: "qrcode.viewfinder") { scanning = f.id }.labelStyle(.iconOnly).buttonStyle(.borderless).frame(minWidth: 44, minHeight: 44) }
            }
            if f.secret, f.style == nil, f.label.localizedCaseInsensitiveContains("password"), !f.value.isEmpty { StrengthBar(password: f.value) }
            if record.kind == .card, f.label == "Number", PaymentTools.digits(f.value).count >= 12, !PaymentTools.isCard(f.value) { Label("Check this number. A digit looks wrong.", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Color.coral) }
            if record.kind == .bank, f.label == "IBAN", f.value.filter({ !$0.isWhitespace }).count >= 15, !PaymentTools.isIBAN(f.value) { Label("Check this IBAN. A character looks wrong.", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Color.coral) }
        }
    }
}
struct StrengthBar: View {
    let password: String
    var body: some View {
        let s = PasswordStrength.of(password)
        HStack(spacing: 5) { ForEach(0..<3) { n in Capsule().fill(n <= s.rawValue ? (s == .weak ? Color.coral : s == .fair ? .orange : .green) : Color.ink.opacity(0.12)).frame(height: 5) }; Text(s.name).font(.caption).foregroundStyle(Color.inkSoft).frame(width: 50, alignment: .trailing) }.alignmentGuide(.listRowSeparatorLeading) { _ in 0 }.accessibilityElement(children: .ignore).accessibilityLabel("Strength: \(s.name)")
    }
}
struct GeneratorView: View {
    @Environment(\.dismiss) private var dismiss
    let use: (String) -> Void
    @State private var recipe = PasswordMaker.Recipe()
    @State private var password = PasswordMaker.make(.init())
    @State private var copied = false
    var body: some View {
        NavigationStack {
            PaperForm {
                Section { Text(password).font(.system(.title3, design: .monospaced, weight: .medium)).accessibilityIdentifier("generated"); StrengthBar(password: password); Button("Another", systemImage: "arrow.clockwise") { again() }; Button(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc") { UIPasteboard.general.setSecret(password); copied = true; Haptic.tap() } } footer: { Text("A copy clears from the clipboard after a minute, and never goes to your other devices.") }
                Section {
                    Picker("Kind", selection: $recipe.memorable) { Text("Random").tag(false); Text("Easy to say").tag(true) }.pickerStyle(.segmented)
                    if recipe.memorable { Stepper("\(recipe.words) words", value: $recipe.words, in: 4...10) } else { Stepper("\(recipe.length) characters", value: $recipe.length, in: 12...64); Toggle("Digits", isOn: $recipe.digits); Toggle("Symbols", isOn: $recipe.symbols); Toggle("Leave out lookalikes", isOn: $recipe.avoidLookalikes) }
                } footer: { Text("Made on this phone with the system’s secure random numbers.") }
            }.paperBackground().navigationTitle("New password").navigationBarTitleDisplayMode(.inline).onChange(of: recipe) { again() }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }; ToolbarItem(placement: .confirmationAction) { Button("Use") { use(password); Haptic.crease(); dismiss() } } }
        }.presentationDetents([.medium, .large])
    }
    private func again() { password = PasswordMaker.make(recipe); copied = false; Haptic.tap() }
}

// MARK: Recently deleted

/// Records wait here for 30 days, as photos do. Only their names show: put one back to use it.
struct DeletedRecordsView: View {
    @Environment(VaultStore.self) private var store
    @State private var erasing: Set<UUID> = []
    @State private var failure: Failure?
    var body: some View {
        let all = store.trashedRecords
        PaperList {
            if all.isEmpty { EmptyFold(title: "The trash is empty", message: "Records you delete wait here for 30 days.") } else {
                Section { ForEach(all) { r in row(r) } } footer: { Text("Records are deleted for good after 30 days, with their earlier passwords and passkeys. One that was in a shared vault comes back as yours alone.") }
                Section { Button("Delete all forever", systemImage: "trash.slash", role: .destructive) { erasing = Set(all.map(\.id)) } }
            }
        }.paperBackground().navigationTitle("Recently Deleted").navigationBarTitleDisplayMode(.inline).failureAlert($failure)
        .confirmationDialog(String.inflect("Delete ^[\(erasing.count) record](inflect: true) forever?"), isPresented: .init(get: { !erasing.isEmpty }, set: { if !$0 { erasing = [] } }), titleVisibility: .visible, presenting: erasing) { ids in Button("Delete forever", role: .destructive) { run { try store.deleteRecordsForever(ids) } } } message: { _ in Text("This can’t be undone.") }
    }
    private func row(_ r: PrivateRecord) -> some View {
        let name = r.title.isEmpty ? r.kind.title : r.title
        return HStack {
            Label { VStack(alignment: .leading, spacing: 2) { Text(name); Text(String.inflect("^[\(Self.left(r)) day](inflect: true) left")).font(.subheadline).foregroundStyle(Color.inkSoft) } } icon: { Image(systemName: r.kind.symbol) }.accessibilityElement(children: .combine)
            Spacer()
            Button("Put back \(name)", systemImage: "arrow.uturn.backward") { run { try store.restoreRecords([r.id]) } }.labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
            Button("Delete \(name) forever", systemImage: "trash.slash", role: .destructive) { erasing = [r.id] }.labelStyle(.iconOnly).foregroundStyle(Color.coral).frame(minWidth: 44, minHeight: 44)
        }.buttonStyle(.borderless)
    }
    static func left(_ r: PrivateRecord, now: Date = .now) -> Int { max(0, Int((Double(VaultStore.trashDays) - now.timeIntervalSince(r.trashedAt ?? now) / 86_400).rounded(.up))) }
    private func run(_ a: () throws -> Void) { do { try withAnimation { try a() }; Haptic.crease() } catch { failure = .init(error) } }
}

// MARK: Password check

struct HealthCard: View {
    @Environment(VaultStore.self) private var store
    var body: some View {
        let n = SecretCheck.run(store.records, leaked: store.leaked, breached: store.breachedNow).count
        NavigationLink(value: RecordsView.Page.health) { SheetCard { HStack(spacing: 16) { Image(systemName: n == 0 ? "checkmark.shield.fill" : "exclamationmark.shield.fill").font(.title).foregroundStyle(n == 0 ? .green : Color.coral).frame(width: 54); VStack(alignment: .leading, spacing: 2) { Text(n == 0 ? "No problems found" : .inflect("^[\(n) thing](inflect: true) to look at")).font(.headline); Text("Password check").font(.subheadline).foregroundStyle(Color.inkSoft) } } } }.buttonStyle(.plain)
    }
}
extension SecretCheck.Problem {
    var title: String { switch self { case .breached: "Site was breached"; case .leaked: "Found in a known leak"; case .reused: "Used more than once"; case .weak: "Easy to guess"; case .insecure: "Sent without encryption"; case .expiring: "Coming up"; case .noCode: "Could use a one-time code" } }
    var advice: String { switch self { case .breached: "These sites lost passwords, and yours hasn’t been changed here since. Open one to change it, or to say you already have."; case .leaked: "Change these first. Attackers try leaked passwords everywhere."; case .reused: "If one site leaks it, the others open too."; case .weak: "Swap these for one Foldlatch makes."; case .insecure: "The address starts with http, not https."; case .expiring: "Past or within 60 days of the date you set."; case .noCode: "These sites offer two-step sign-in. Turn it on there and add the code here." } }
    var symbol: String { switch self { case .breached: "exclamationmark.shield"; case .leaked: "drop.triangle"; case .reused: "square.on.square"; case .weak: "lock.trianglebadge.exclamationmark"; case .insecure: "lock.open"; case .expiring: "calendar.badge.exclamationmark"; case .noCode: "number.square" } }
}
/// The share of passwords in good shape, drawn as a ring that fills when the screen opens.
struct ScoreRing: View {
    let score: Int, good: Int, total: Int
    @State private var shown = 0.0
    @Environment(\.accessibilityReduceMotion) private var still
    private var tint: Color { score >= 90 ? .green : score >= 60 ? .orange : .coral }
    var body: some View {
        HStack(spacing: 20) {
            ZStack {
                Circle().stroke(tint.opacity(0.18), lineWidth: 12)
                Circle().trim(from: 0, to: shown).stroke(tint, style: .init(lineWidth: 12, lineCap: .round)).rotationEffect(.degrees(-90))
                Text("\(score)").font(.system(size: 30, weight: .bold, design: .rounded)).monospacedDigit().contentTransition(.numericText())
            }.frame(width: 92, height: 92)
            VStack(alignment: .leading, spacing: 4) {
                Text(score >= 90 ? "In great shape" : score >= 60 ? "Worth a tidy" : "Needs attention").font(.display(.title3))
                Text("^[\(total) password](inflect: true) saved, \(good) with no problems.").font(.subheadline).foregroundStyle(Color.inkSoft)
            }
        }.padding(.vertical, 6).accessibilityElement(children: .ignore).accessibilityLabel("Password score \(score) out of 100. \(good) of \(total) have no problems.").accessibilityIdentifier("score-ring")
        .onAppear { withAnimation(still ? nil : .spring(duration: 1.1, bounce: 0.15).delay(0.15)) { shown = Double(score) / 100 } }
        .onChange(of: score) { _, s in withAnimation(still ? nil : .spring(duration: 0.8)) { shown = Double(s) / 100 } }
    }
}
struct HealthView: View {
    @Environment(VaultStore.self) private var store
    @State private var busy = false
    @State private var asking = false
    @State private var checked = false
    @State private var failure: Failure?
    var body: some View {
        let c = SecretCheck.run(store.records, leaked: store.leaked, breached: store.breachedNow)
        PaperList {
            if let s = c.score { Section { ScoreRing(score: s, good: c.good, total: c.total) } }
            ForEach(SecretCheck.Problem.allCases, id: \.self) { p in if let ids = c.found[p], !ids.isEmpty { Section { ForEach(store.records.filter { ids.contains($0.id) }) { r in NavigationLink { RecordView(id: r.id) } label: { Label(r.title.isEmpty ? r.kind.title : r.title, systemImage: r.kind.symbol) } } } header: { Label(p.title, systemImage: p.symbol) } footer: { Text(p.advice) } } }
            if c.found.isEmpty { EmptyFold(title: "All clear", message: "No weak or repeated passwords, and nothing about to run out.") }
            Section { Button(busy ? "Checking…" : "Check for leaked passwords") { asking = true }.disabled(busy); if checked, store.leaked.isEmpty { Label("None found in known leaks", systemImage: "checkmark") } } footer: { Text("Everything above is worked out on this phone. This last check asks a public service, Have I Been Pwned, and only when you tap it.") }
            Section {
                Toggle("Watch for breached sites", isOn: .init(get: { store.index.breachWatch == true }, set: { on in try? store.update { $0.breachWatch = on ? true : nil; if !on { $0.breached = nil; $0.breachChecked = nil } }; if on { watch() } })).accessibilityIdentifier("breach-watch")
                if store.index.breachWatch == true, let d = store.index.breachChecked { LabeledContent("Last looked", value: d.formatted(.relative(presentation: .named))) }
            } footer: { Text("Once a day, Foldlatch downloads Have I Been Pwned’s public list of breached sites and compares it with your logins on this phone. Nothing about you or your accounts is sent.") }
        }.paperBackground().navigationTitle("Password check").failureAlert($failure)
        .confirmationDialog("Ask Have I Been Pwned?", isPresented: $asking, titleVisibility: .visible) { Button("Check now") { go() } } message: { Text("For each password, Foldlatch sends the first 5 characters of a scrambled fingerprint, which many thousands of passwords share. Your passwords, usernames and sites aren’t sent. The service does see your internet address.") }
    }
    private func watch() { Task { do { try await store.watchBreaches(force: true) } catch { failure = .init(error) } } }
    private func go() { busy = true; let r = store.records; Task { defer { busy = false }; do { store.leaked = try await LeakCheck.run(r); checked = true; Haptic.unfold() } catch { failure = .init(error) } } }
}
