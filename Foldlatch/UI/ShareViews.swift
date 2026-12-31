import CoreImage.CIFilterBuiltins
import SwiftUI
import UniformTypeIdentifiers
import VisionKit

// MARK: Links

/// Seals a copy and makes a link to it. The server emails a code to the address given, and can't read what it holds.
struct LinkView: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let items: [VaultItem], records: [PrivateRecord]
    @State private var emails = ""
    @State private var life = 86_400.0
    @State private var once = true
    /// On by default: the password is never in the link, so a forwarded link plus a hacked inbox still isn't enough.
    @State private var locked = true
    @State private var words = PasswordMaker.make(.init(memorable: true, words: 4))
    @State private var opening = false
    @State private var part: Double?
    @State private var made: LinkRecord?
    @State private var sending = false
    @State private var failure: Failure?
    private var suggestion: String { PasswordMaker.make(.init(memorable: true, words: 4)) }
    private var weakness: LinkShare.Weakness? { locked && words.isEmpty ? .missing : LinkShare.weakness(of: locked ? words : "", records: !records.isEmpty) }
    private var people: [String] { emails.split(whereSeparator: { ", ;\n".contains($0) }).map(String.init) }
    var body: some View {
        PaperForm {
            if LinkShare.server == nil { Section { Text("Sharing by link isn’t available yet. You can still send things privately to anyone who has Foldlatch.") } }
            else if let made { done(made) } else {
                Section { TextField("name@example.com", text: $emails, axis: .vertical).keyboardType(.emailAddress).textContentType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityIdentifier("link-email") } header: { Text("Who may open it") } footer: { Text("They’ll need the link and a code we email to this address. Separate several with commas.") }
                Section { Picker("Ends after", selection: $life) { Text("1 hour").tag(3600.0); Text("1 day").tag(86_400.0); Text("7 days").tag(604_800.0); Text("30 days").tag(2_592_000.0) }; Toggle("Opens only once", isOn: $once) } footer: { if once, people.count > 1 { Text("Once for each person.") } }
                Section {
                    if records.isEmpty { Toggle("Also ask for a password", isOn: .init(get: { locked }, set: { on in if on { if words.isEmpty { words = suggestion }; withAnimation { locked = true } } else { opening = true } })) }
                    if locked {
                        TextField("Password", text: $words).autocorrectionDisabled().textInputAutocapitalization(.never).accessibilityIdentifier("link-password")
                        if !words.isEmpty, weakness != nil { Label("Too easy to guess. Make it longer, or use the button below.", systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Color.coral).accessibilityIdentifier("link-password-weak") }
                        Button("Make one that’s easy to say", systemImage: "wand.and.sparkles") { words = suggestion }
                    }
                } header: { if !records.isEmpty { Text("Password") } } footer: { Text(records.isEmpty ? "Safest choice. Tell them it by phone or in person, not in the same message. Then someone who can read their email still can’t open this." : "Passwords, cards and other records always need one. Tell them it by phone or in person, not in the same message. Then someone who can read their email still can’t open this.") }
                Section { Button(part == nil ? "Seal and make the link" : "Sealing… \(Int((part ?? 0) * 100))%") { go() }.disabled(part != nil || people.isEmpty || weakness != nil) } footer: { Text("Items are sealed on this phone, so our server can’t read them. Keep the password on: send it a different way from the link, and it’s saved in your share history. For anyone who has Foldlatch, Send privately is stronger, because a web page has to be trusted each time it loads. Once someone has opened this, they can keep a copy.") }
            }
        }.paperBackground().navigationTitle("Share by link").navigationBarTitleDisplayMode(.inline).interactiveDismissDisabled(part != nil)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button(made == nil ? "Cancel" : "Done", role: .cancel) { dismiss() }.disabled(part != nil) } }.failureAlert($failure)
        .confirmationDialog("Send without a password?", isPresented: $opening, titleVisibility: .visible) { Button("Turn off the password", role: .destructive) { withAnimation { locked = false } }; Button("Keep it on", role: .cancel) {} } message: { Text("Anyone who has the link and can read their email could then open this.") }
        .sheet(isPresented: $sending) { if let made { ActivityText(text: message(made)) } }
    }
    @ViewBuilder private func done(_ l: LinkRecord) -> some View {
        Section { VStack(spacing: 12) { FoldMark(size: 76); Text("Sealed").font(.display(.title2)); Text("Now send the link yourself. We never see it, so we can’t send it for you.").multilineTextAlignment(.center).foregroundStyle(Color.inkSoft) }.frame(maxWidth: .infinity).padding(.vertical, 8) }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-uitest") { Text(l.link).font(.caption2).accessibilityIdentifier("link-text") } // so a test can open it in a browser
        #endif
        Section { Button("Send the link", systemImage: "square.and.arrow.up") { sending = true }; Button("Copy the link", systemImage: "doc.on.doc") { UIPasteboard.general.setSecret(l.link); Haptic.tap() } } footer: { Text("It ends \(l.expires.formatted(date: .abbreviated, time: .shortened)). Stop it sooner from Records, Links you’ve shared.") }
        if let p = l.password { Section { LinkPassword(password: p, revealed: true) } header: { Text("Password") } footer: { Text("Send it a different way from the link, such as a message if the link went by email. Kept only in your vault, encrypted, and never sent to us.") } }
    }
    private func message(_ l: LinkRecord) -> String { "I’ve shared something private with you using Foldlatch. Open this link and enter your email address (\(l.people.joined(separator: ", "))) to get a code:\n\n\(l.link)" }
    private func go() {
        part = 0; let o = LinkShare.Options(people: people, lifetime: life, once: once, password: locked ? words : "")
        Task { defer { part = nil }; do { made = try await LinkShare.create(items: items, records: records, options: o, in: store) { part = $0 }; Haptic.unfold() } catch { failure = .init(error); Haptic.refuse() } }
    }
}
/// Everything shared by link at a glance. Counts only: the server never learns names, files or who opened what.
struct ShareDashboard: View {
    let links: [LinkRecord]
    let states: [String: LinkShare.Status?]
    private var known: [LinkShare.Status] { links.compactMap { states[$0.id] ?? nil } }
    private var active: Int { links.filter { l in if let s = states[l.id] { return s != nil }; return l.expires > .now }.count }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) { Text("\(links.count)").font(.display(.largeTitle)); Text(links.count == 1 ? "link shared" : "links shared").font(.headline); Spacer(); Text("\(active) active").font(.subheadline.weight(.semibold)).padding(.horizontal, 10).padding(.vertical, 4).background(Color.coral.opacity(0.1), in: .capsule).foregroundStyle(Color.coral) }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                tile("\(Set(links.flatMap(\.people)).count)", "People", "person.2", 2)
                tile("\(known.reduce(0) { $0 + ($1.asked ?? 0) })", "Codes asked for", "envelope.open", 3)
                tile("\(known.reduce(0) { $0 + $1.opened.count })", "Times opened", "eye", 0)
                tile("\(known.reduce(0) { $0 + ($1.loaded ?? 0) })", "Fully loaded", "arrow.down.circle", 4)
            }
            let strangers = known.reduce(0) { $0 + ($1.strangers ?? 0) }
            if strangers > 0 { Label("Someone tried \(strangers == 1 ? "an address" : "\(strangers) addresses") that isn’t on your list. They got nothing, but check who has your links.", systemImage: "exclamationmark.shield").font(.footnote.weight(.medium)).foregroundStyle(Color.coral).padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Color.coral.opacity(0.1), in: .rect(cornerRadius: 14, style: .continuous)) }
        }.padding(18).background { ZStack { FoldedSheet(fold: 24).fill(Color.sheet); FoldFlap(fold: 24).fill(Color.tint(1).front) }.shadow(color: .black.opacity(0.07), radius: 10, y: 4) }
        .padding(.vertical, 6).accessibilityIdentifier("share-dashboard")
    }
    private func tile(_ n: String, _ t: String, _ i: String, _ tint: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) { Image(systemName: i).font(.headline).foregroundStyle(Color.tint(tint).back); Text(n).font(.title2.weight(.bold)).monospacedDigit().contentTransition(.numericText()); Text(t).font(.caption).foregroundStyle(Color.inkSoft) }
            .frame(maxWidth: .infinity, alignment: .leading).padding(12).background(Color.ink.opacity(0.04), in: .rect(cornerRadius: 14, style: .continuous)).accessibilityElement(children: .combine)
    }
}

/// One link's numbers, in a row.
struct LinkNumbers: View {
    let status: LinkShare.Status
    var body: some View {
        HStack(spacing: 0) {
            stat(status.asked ?? 0, "codes"); Divider().frame(height: 28); stat(status.opened.count, "opened"); Divider().frame(height: 28); stat(status.loaded ?? 0, "loaded")
            if (status.strangers ?? 0) > 0 { Divider().frame(height: 28); stat(status.strangers ?? 0, "strangers", warn: true) }
        }.accessibilityElement(children: .combine)
    }
    private func stat(_ n: Int, _ t: String, warn: Bool = false) -> some View {
        VStack(spacing: 2) { Text("\(n)").font(.headline).monospacedDigit(); Text(t).font(.caption2).foregroundStyle(warn ? Color.coral : Color.inkSoft) }.frame(maxWidth: .infinity)
    }
}

/// A link's password: hidden until Face ID or the passcode, copied for a minute only, and sent on its own, never with the link.
struct LinkPassword: View {
    let password: String
    @State var revealed: Bool
    @State private var sending = false
    var body: some View {
        Group {
            HStack {
                Label { Text(revealed ? password : "••••••••••").font(.body.monospaced()).textSelection(.disabled).privacySensitive() } icon: { Image(systemName: "key") }
                Spacer()
                Button(revealed ? "Hide" : "Show") { if revealed { revealed = false } else { Task { if await Reauth.ask("Show this link’s password") { withAnimation { revealed = true } } } } }.buttonStyle(.borderless).accessibilityIdentifier("link-password-show")
            }
            if revealed {
                Button("Send the password", systemImage: "message") { sending = true }.accessibilityIdentifier("link-password-send")
                Button("Copy the password", systemImage: "doc.on.doc") { UIPasteboard.general.setSecret(password); Haptic.tap() }
            }
        }
        .sheet(isPresented: $sending) { ActivityText(text: "The password for the Foldlatch link I sent you: \(password)") }
    }
}

struct ActivityText: UIViewControllerRepresentable { let text: String; func makeUIViewController(context: Context) -> UIActivityViewController { .init(activityItems: [text], applicationActivities: nil) }; func updateUIViewController(_ v: UIActivityViewController, context: Context) {} }

struct LinksView: View {
    @Environment(VaultStore.self) private var store
    @State private var states: [String: LinkShare.Status?] = [:]
    @State private var stopping: LinkRecord?
    @State private var failure: Failure?
    @State private var viewing: ([VaultItem], UUID)?
    var body: some View {
        PaperList {
            if (store.index.links ?? []).isEmpty { EmptyFold(title: "No links", message: "Links you make appear here, so you can see if they were opened and stop them.") }
            else { Section { ShareDashboard(links: store.index.links ?? [], states: states) }.listRowBackground(Color.clear).listRowInsets(.init()) }
            ForEach(store.index.links ?? []) { l in Section {
                VStack(alignment: .leading, spacing: 5) {
                    Text(l.title).font(.headline)
                    if let n = l.names, n.count > 1 { Text(n.prefix(3).joined(separator: ", ") + (n.count > 3 ? " and \(n.count - 3) more" : "")).font(.footnote).foregroundStyle(Color.inkSoft).lineLimit(2) }
                    Label(l.people.joined(separator: ", "), systemImage: "person").font(.subheadline)
                    Label("Sent \(l.created.formatted(date: .abbreviated, time: .shortened))\(l.once ? ", opens once" : "")", systemImage: "paperplane").font(.subheadline)
                    Text(state(l)).font(.subheadline).foregroundStyle(Color.inkSoft)
                }
                let sent = sentItems(l)
                if !sent.isEmpty { ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 8) { ForEach(sent) { i in Button { viewing = (sent, i.id) } label: { Thumb(item: i).frame(width: 76, height: 76).clipShape(.rect(cornerRadius: 12, style: .continuous)).overlay { if i.kind == .video { Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(.white).shadow(radius: 3) } } }.buttonStyle(.plain).accessibilityLabel("\(i.kind == .video ? "Video" : "Photo"), \(i.filename)").accessibilityHint("Opens it full screen") } } }.accessibilityIdentifier("link-previews") }
                else if !(l.items ?? []).isEmpty { Label("Deleted from your vault since", systemImage: "trash").font(.footnote).foregroundStyle(Color.inkSoft) }
                if let s = states[l.id] ?? nil { LinkNumbers(status: s) }
                if !ended(l) { Button("Copy the link", systemImage: "doc.on.doc") { UIPasteboard.general.setSecret(l.link); Haptic.tap() } }
                if let p = l.password, !ended(l) { LinkPassword(password: p, revealed: false) }
                else if l.hasPassword, !ended(l) { Label("Password not saved. Links made before this version don’t keep it: stop this one and send a new link.", systemImage: "key.slash").font(.footnote).foregroundStyle(Color.inkSoft) }
                Button(ended(l) ? "Remove from list" : "Stop this link", role: .destructive) { stopping = l }
            } }
        }.paperBackground().navigationTitle("Links you’ve shared")
        .fullScreenCover(isPresented: .init(get: { viewing != nil }, set: { if !$0 { viewing = nil } })) { if let v = viewing { ViewerView(items: v.0, start: v.1) } }.failureAlert($failure).task { await look() }.refreshable { await look() }
        .confirmationDialog("Stop this link?", isPresented: .init(get: { stopping != nil }, set: { if !$0 { stopping = nil } }), titleVisibility: .visible, presenting: stopping) { l in Button("Stop", role: .destructive) { Task { do { try await LinkShare.stop(l, in: store); Haptic.crease() } catch { failure = .init(error) } } } } message: { _ in Text("The sealed copy is erased from the server. Someone who already opened it may have kept what they saw.") }
    }
    /// What a link sent, if it's still in the vault. Links made before ids were kept are matched by file name.
    private func sentItems(_ l: LinkRecord) -> [VaultItem] {
        if let ids = l.items { return ids.compactMap { store.item($0) }.filter { $0.trashedAt == nil && store.isVisible($0) } }
        let names = Set(l.names ?? [l.title]); return store.live.filter { names.contains($0.filename) && store.isVisible($0) }.prefix(20).map { $0 }
    }
    private func ended(_ l: LinkRecord) -> Bool { if let s = states[l.id] { return s == nil }; return l.expires < .now }
    private func state(_ l: LinkRecord) -> String {
        if ended(l) { return "Ended" }; let end = "Ends \(l.expires.formatted(.relative(presentation: .named)))"
        guard let s = states[l.id] ?? nil else { return end }
        // Said here and nowhere public: the link's page never tells a visitor which addresses are real.
        let lost = (s.undelivered ?? 0) > 0 ? " Couldn’t email \((s.undelivered ?? 0) == 1 ? "a code" : "\(s.undelivered!) codes"). Tell them the email service is down, or send a new link later." : ""
        return (s.opened.isEmpty ? "Not opened yet. \(end)" : "Opened \(s.opened.count == 1 ? "once" : "\(s.opened.count) times"), last \(Date(timeIntervalSince1970: s.opened.last! / 1000).formatted(date: .abbreviated, time: .shortened))") + lost
    }
    private func look() async { for l in store.index.links ?? [] { do { states[l.id] = .some(try await LinkShare.status(l)) } catch { failure = .init(error); return } } }
}

// MARK: Shared vaults

struct SharedVaultsView: View {
    @Environment(VaultStore.self) private var store
    @State private var picking: Bool?
    @State private var naming = false
    @State private var buying = false
    @State private var name = ""
    @State private var busy = false
    @State private var failure: Failure?
    var body: some View {
        PaperList {
            if (store.index.shared ?? []).isEmpty { EmptyFold(title: "Share a vault", message: "Photos, files, passwords and notes that several people can use. They stay sealed in a folder you all share, such as one in iCloud Drive.") }
            ForEach(store.index.shared ?? []) { v in NavigationLink { SharedVaultView(id: v.id) } label: { HStack(spacing: 14) { Image(systemName: "person.2").foregroundStyle(Color.coral); VStack(alignment: .leading) { Text(v.name).font(.headline); Text("^[\(v.members.count) person](inflect: true), \(role(v.role))").font(.subheadline).foregroundStyle(Color.inkSoft) } } } }
            Section { Button("New shared vault", systemImage: "plus") { if Plus.shared.has(.sharedVaults) { naming = true } else { buying = true } }; Button("Join one", systemImage: "person.badge.plus") { picking = false } } footer: { Text("First share a folder with the other people in the Files app. To join, the owner must already be in your people, so you know the vault is really theirs.") }.disabled(busy)
        }.paperBackground().navigationTitle("Shared vaults").failureAlert($failure).overlay { if busy { ProgressView().controlSize(.large) } }
        .sheet(isPresented: $buying) { NavigationStack { PlusView(perk: .sharedVaults) } }.alert("New shared vault", isPresented: $naming) { TextField("Name", text: $name); Button("Choose folder") { picking = true }; Button("Cancel", role: .cancel) {} } message: { Text("Then pick the folder you share with them.") }
        .fileImporter(isPresented: .init(get: { picking != nil }, set: { if !$0 { picking = nil } }), allowedContentTypes: [.folder]) { [picking] r in
            busy = true; let n = name.plain(60)
            Task { defer { busy = false }; do { let u = try r.get(); if picking == true { try await store.createShared(n.isEmpty ? "Shared" : n, in: u); name = "" } else { try await store.sync(store.joinShared(in: u)) }; Haptic.unfold() } catch { failure = .init(error) } }
        }
    }
}
private func role(_ r: SharedVault.Role) -> String { switch r { case .owner: "you own it"; case .editor: "you can edit"; case .viewer: "you can look" } }

struct SharedVaultView: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    @State private var busy = false
    @State private var reconnect = false
    @State private var leaving = false
    @State private var removing: SharedVault.Member?
    @State private var adding: ContactCard?
    @State private var failure: Failure?
    var body: some View {
        if let v = store.shared(id) {
            PaperList {
                Section { Button(busy ? "Updating…" : "Update now", systemImage: "arrow.triangle.2.circlepath") { run { try await store.sync(id) } }.disabled(busy); if let d = v.lastSync { LabeledContent("Last updated", value: d.formatted(.relative(presentation: .named))) }; if v.bookmark == nil { Button("Choose the folder again") { reconnect = true } }; NavigationLink("Photos and files") { AlbumView(id: v.album) } } footer: { Text(v.role == .viewer ? "You can look, but only the owner and editors can add or change things." : "Anything you put in the album “\(v.name)”, and records you move here, are shared at the next update.") }
                Section { ForEach(store.records.filter { $0.vault == id }) { r in NavigationLink { RecordView(id: r.id) } label: { Label(r.title.isEmpty ? r.kind.title : r.title, systemImage: r.kind.symbol) } } } header: { Text("Records") }
                Section { ForEach(v.members) { m in
                    HStack { VStack(alignment: .leading) { Text(m.id == v.owner.id ? "\(m.card.name.isEmpty ? "Owner" : m.card.name) (owner)" : m.card.name); Text(m.role == .viewer ? "Can look" : "Can edit").font(.caption).foregroundStyle(Color.inkSoft); if v.role == .owner, m.role != .owner, !store.isVerified(m.card) { Label("Not checked in person", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Color.coral) } }; Spacer()
                        if v.role == .owner, m.role != .owner { Menu("Change", systemImage: "ellipsis") { Button(m.role == .viewer ? "Let them edit" : "Only let them look") { people(v.members.map { $0.id == m.id ? .init(card: $0.card, role: m.role == .viewer ? .editor : .viewer) : $0 }) }; Button("Remove", role: .destructive) { removing = m } }.labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44) } }
                } ; if v.role == .owner { Menu("Add someone", systemImage: "person.badge.plus") { ForEach(store.index.contacts.filter { c in !v.members.contains { $0.id == c.id } }) { c in Button(c.name.isEmpty ? "No name" : c.name) { adding = c } } }.disabled(busy || store.index.contacts.allSatisfy { c in v.members.contains { $0.id == c.id } }) } } header: { Text("People") } footer: { Text(v.role == .owner ? "People come from Settings, Private sharing. Removing someone changes the key, so they can’t read anything added later. They may have kept what they already saw, so change any passwords they knew." : "Only the owner can add or remove people.") }
                Section { Button(v.role == .owner ? "Stop sharing on this phone" : "Leave", role: .destructive) { leaving = true } }
            }.paperBackground().navigationTitle(v.name).failureAlert($failure).task { if v.bookmark != nil { run { try await store.sync(id) } } }
            .fileImporter(isPresented: $reconnect, allowedContentTypes: [.folder]) { r in run { _ = try await store.joinShared(in: r.get()); try await store.sync(id) } }
            .confirmationDialog("What may they do?", isPresented: .init(get: { adding != nil }, set: { if !$0 { adding = nil } }), titleVisibility: .visible, presenting: adding) { c in Button("Look and edit") { people(v.members + [.init(card: c, role: .editor)]) }; Button("Only look") { people(v.members + [.init(card: c, role: .viewer)]) } } message: { c in Text(store.isVerified(c) ? "\(c.name) will see everything in this vault, including what’s there now." : "You haven’t checked \(c.name)’s code in person. If someone swapped their card, that person would get everything here. Check it first in Settings, Private sharing.") }
            .confirmationDialog("Remove \(removing?.card.name ?? "")?", isPresented: .init(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible, presenting: removing) { m in Button("Remove", role: .destructive) { people(v.members.filter { $0.id != m.id }) } } message: { _ in Text("The vault gets a new key. Also stop sharing the folder with them in the Files app.") }
            .confirmationDialog("Leave this vault?", isPresented: $leaving, titleVisibility: .visible) { Button("Leave", role: .destructive) { do { try store.leaveShared(id); dismiss() } catch { failure = .init(error) } } } message: { Text("What’s on this phone stays, as your own. Nothing changes for the others.") }
        }
    }
    private func people(_ m: [SharedVault.Member]) { run { try await store.setMembers(id, m) } }
    private func run(_ w: @escaping () async throws -> Void) { busy = true; Task { defer { busy = false }; do { try await w(); Haptic.crease() } catch { failure = .init(error) } } }
}

// MARK: Checking a person

enum CardCode {
    private static let start = "foldlatch-card:"
    static func text(_ c: ContactCard) -> String { start + c.id.base64URL }
    static func image(_ c: ContactCard) -> UIImage? { image(text: text(c)) }
    static func image(text: String) -> UIImage? {
        let f = CIFilter.qrCodeGenerator(); f.message = Data(text.utf8); f.correctionLevel = "M"
        return f.outputImage?.transformed(by: .init(scaleX: 10, y: 10)).applyingFilter("CIColorInvert").applyingFilter("CIColorInvert").cg.map { UIImage(cgImage: $0) }
    }
}
private extension CIImage { var cg: CGImage? { CIContext().createCGImage(self, from: extent) } }
struct MyCodeView: View {
    let card: ContactCard
    var body: some View { VStack(spacing: 18) { if let i = CardCode.image(card) { Image(uiImage: i).interpolation(.none).resizable().scaledToFit().frame(maxWidth: 260).padding(16).background(.white, in: .rect(cornerRadius: 18)).accessibilityLabel("Your code") }; Text("Let them scan this from your phone, in person. It proves the card they have is yours.").multilineTextAlignment(.center).foregroundStyle(Color.inkSoft) }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.paper).navigationTitle("Your code") }
}
struct ScanSheet: View {
    @Environment(\.dismiss) private var dismiss
    let hint: String
    var text = false
    /// Returns false to keep looking.
    let found: (String) -> Bool
    var body: some View {
        NavigationStack {
            Group { if DataScannerViewController.isSupported, DataScannerViewController.isAvailable { Scanner(text: text) { if found($0) { Haptic.unfold(); dismiss() } }.ignoresSafeArea(edges: .bottom).overlay(alignment: .bottom) { Text(hint).padding().glassEffect().padding(.bottom, 40) } } else { ContentUnavailableView("The camera isn’t available", systemImage: "camera", description: Text("Allow the camera for Foldlatch in iOS Settings, or type the details instead.")) } }
            .navigationTitle("Scan").navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } } }
        }
    }
    private struct Scanner: UIViewControllerRepresentable {
        let text: Bool, found: (String) -> Void
        func makeCoordinator() -> C { C(found) }
        func makeUIViewController(context: Context) -> DataScannerViewController { let v = DataScannerViewController(recognizedDataTypes: [text ? .text() : .barcode(symbologies: [.qr])], isHighlightingEnabled: true); v.delegate = context.coordinator; try? v.startScanning(); return v }
        func updateUIViewController(_ v: DataScannerViewController, context: Context) {}
        static func dismantleUIViewController(_ v: DataScannerViewController, coordinator: C) { v.stopScanning() }
        final class C: NSObject, DataScannerViewControllerDelegate { let found: (String) -> Void; init(_ f: @escaping (String) -> Void) { found = f }
            func dataScanner(_ s: DataScannerViewController, didAdd a: [RecognizedItem], allItems: [RecognizedItem]) { look(a) }
            func dataScanner(_ s: DataScannerViewController, didUpdate a: [RecognizedItem], allItems: [RecognizedItem]) { look(a) }
            private func look(_ a: [RecognizedItem]) { for i in a { switch i { case .barcode(let b): b.payloadStringValue.map(found); case .text(let t): found(t.transcript); default: break } } } }
    }
}

/// Covers the vault while the screen is recorded, mirrored or shared.
struct CaptureCover: ViewModifier {
    @Environment(\.isSceneCaptured) private var captured
    @State private var allowed = false
    func body(content: Content) -> some View {
        content.overlay { if captured, !allowed { VStack(spacing: 18) { FoldMark(size: 90); Text("Your screen is being shared").font(.display(.title2)); Text("Foldlatch is covered while the screen is recorded, mirrored or shared.").multilineTextAlignment(.center).foregroundStyle(Color.inkSoft); Button("Show anyway") { allowed = true }.frame(minHeight: 44) }.padding(32).frame(maxWidth: .infinity, maxHeight: .infinity).foregroundStyle(Color.ink).background(Color.paper.ignoresSafeArea()) } }
            .onChange(of: captured) { if !captured { allowed = false } }
    }
}
