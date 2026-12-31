import PhotosUI
import SwiftUI

/// Everything about one person: who they are, and every way to take things back.
struct PersonPage: View {
    @Environment(VaultStore.self) private var store
    @Environment(ChatCenter.self) private var center
    @Environment(\.dismiss) private var dismiss
    let id: UUID, left: () -> Void
    /// Opened from the chat list to end or block: the question comes straight up.
    var first: Ask? = nil
    @State private var asking: Ask?
    @State private var busy = false
    @State private var reporting = false
    @State private var failure: Failure?
    enum Ask: Identifiable { case back, leave, block; var id: Self { self } }
    @State private var trustSheet: TrustSheet?
    var body: some View {
        NavigationStack { if let t = center.talk(id) {
            PaperForm {
                Section { VStack(spacing: 10) { Portrait(name: t.name, picture: t.profile.picture, tint: t.tint, size: 104); Text(t.name).font(.display(.title)); if let n = t.them?.name, !n.isEmpty, n != t.name { Text("Joined as \(n)").font(.subheadline).foregroundStyle(Color.inkSoft) } }.frame(maxWidth: .infinity).padding(.vertical, 6) }.listRowBackground(Color.clear)
                Section { VStack(spacing: 12) { LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) { ForEach(Array(t.words.enumerated()), id: \.offset) { Text($1).font(.display(.title3)) } } }.padding(.vertical, 8).frame(maxWidth: .infinity).accessibilityElement(children: .combine).accessibilityIdentifier("words"); Toggle("The words match", isOn: .init(get: { t.verified }, set: { do { try center.verify(id, $0) } catch { failure = .init(error) } })) } header: { Text("Four words") } footer: { Text("Read them to each other in person or on a call where you know the voice. If they match, nobody is in between.") }
                Section { TextField("Your name for them", text: .init(get: { t.nickname ?? "" }, set: { try? center.rename(id, $0) }), prompt: Text(t.shown)).accessibilityIdentifier("nickname") } header: { Text("What you call them") } footer: { Text("Only you see this. Anyone can write any name, so it helps to keep your own.") }
                Section { NavigationLink { ChatProfileView(id: id) } label: { HStack(spacing: 12) { Portrait(name: (t.mine ?? center.me.profile).name, picture: (t.mine ?? center.me.profile).picture, size: 40); VStack(alignment: .leading, spacing: 2) { Text((t.mine ?? center.me.profile).name.isEmpty ? "No name yet" : (t.mine ?? center.me.profile).name); Text(t.mine == nil ? "Your main profile" : "Only for this chat").font(.caption).foregroundStyle(Color.inkSoft) } } }.accessibilityIdentifier("my-profile-here") } header: { Text("How \(t.name) sees you") }
                TrustSection(id: id, sheet: $trustSheet)
                Section { Button("Take back everything I sent", systemImage: "arrow.uturn.backward") { asking = .back } } footer: { Text("Photos, videos, voice messages, records and words disappear from their chat. What you let them save stays, and so do passwords they copied or kept.") }
                Section { Button("End this chat", systemImage: "door.left.hand.closed", role: .destructive) { asking = .leave }; Button("Block \(t.name)", systemImage: "hand.raised", role: .destructive) { asking = .block }; Button("Report", systemImage: "exclamationmark.bubble") { reporting = true } }
                Section { NavigationLink { HelpView(topic: .threat) } label: { Label("Someone is threatening me", systemImage: "lifepreserver") } }
            }.paperBackground().navigationTitle("").navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }.disabled(busy).overlay { if busy { ProgressView().controlSize(.large) } }.task { if let first, asking == nil { try? await Task.sleep(for: .milliseconds(350)); asking = first } }
            .confirmationDialog(title(t), isPresented: .init(get: { asking != nil }, set: { if !$0 { asking = nil } }), titleVisibility: .visible, presenting: asking) { a in
                switch a {
                case .back: Button("Take back everything", role: .destructive) { go(false) { try await center.takeBackAll(in: id) } }
                case .leave: Button("Take back everything, then end", role: .destructive) { go(true) { try await center.leave(id, everything: true) } }; Button("Only end the chat", role: .destructive) { go(true) { try await center.leave(id, everything: false) } }
                case .block: Button("Take back everything, then block", role: .destructive) { go(true) { try await center.block(id, everything: true) } }; Button("Only block", role: .destructive) { go(true) { try await center.block(id, everything: false) } }
                }
            } message: { a in Text(a == .back ? "This can’t be undone." : "The chat is deleted from this phone. \(t.name) is told that it ended." + (store.index.trusted?.talk == id ? " They also stop being your trusted contact, and can’t ask for your recovery key." : "")) }
            .sheet(isPresented: $reporting) { ReportView(id: id) }.failureAlert($failure)
            .sheet(item: $trustSheet) { s in switch s { case .setUp: TrustSetUpView(id: id); case .gift(let g): TrustGiftView(gift: g) } }
        } }.foregroundStyle(Color.ink)
    }
    private func title(_ t: Talk) -> String { switch asking { case .back: "Take back everything you sent to \(t.name)?"; case .leave: "End this chat with \(t.name)?"; default: "Block \(t.name)?" } }
    private func go(_ ends: Bool, _ f: @escaping () async throws -> Void) { busy = true; Task { defer { busy = false }; do { try await f(); Haptic.crease(); if ends { left() } else { dismiss() } } catch { failure = .init((error as? VaultError) == .offline ? "There’s no connection. Nothing was changed, so try again when you’re online." : error.localizedDescription) } } }
}

/// Sends only what the reporter picks. Foldlatch can't read chats, so without this there is nothing to look at.
struct ReportView: View {
    @Environment(ChatCenter.self) private var center
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    @State private var why = "Threats or blackmail"
    @State private var words = ""
    @State private var picked: Set<UUID> = []
    @State private var sending = false
    static let reasons = ["Threats or blackmail", "Intimate pictures without consent", "Someone under 18 is at risk", "Harassment", "Spam or a scam", "Something else"]
    private var theirs: [(UUID, String)] { center.talk(id)?.notes.suffix(200).compactMap { n in if !n.mine, case .text(let s) = n.content { (n.id, s) } else { nil } } ?? [] }
    private var text: String { "Report from Foldlatch\nReason: \(why)\nPerson’s code: \(center.talk(id)?.them?.id.base64URL ?? "")\n\n\(words)\n" + theirs.filter { picked.contains($0.0) }.map { "\n“\($0.1)”" }.joined() }
    var body: some View {
        NavigationStack { PaperForm {
            Section { Picker("Reason", selection: $why) { ForEach(Self.reasons, id: \.self) { Text($0) } }; TextField("What happened", text: $words, axis: .vertical).lineLimit(3...8) } footer: { Text("If someone is in danger, call the emergency number first.") }
            if !theirs.isEmpty { Section { ForEach(theirs, id: \.0) { n, s in Button { if picked.remove(n) == nil { picked.insert(n) } } label: { HStack { Image(systemName: picked.contains(n) ? "checkmark.circle.fill" : "circle").foregroundStyle(Color.coral); Text(s).lineLimit(3).foregroundStyle(Color.ink) } } } } header: { Text("Messages to include") } footer: { Text("Only what you tick leaves this phone.") } }
            Section { Button("Send the report", systemImage: "paperplane") { sending = true } } footer: { Text(Self.address == nil ? "Choose Mail or another app to send it." : "It’s sent from your own mail app to \(Self.address!), so you can read it first.") }
        }.paperBackground().navigationTitle("Report").navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } } } }
        .sheet(isPresented: $sending) { ActivityText(text: text) }.onChange(of: sending) { if sending, let a = Self.address, let u = URL(string: "mailto:\(a)?subject=Report&body=\(text.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")"), UIApplication.shared.canOpenURL(u) { sending = false; UIApplication.shared.open(u) } }
    }
    /// Set in Info.plist once the owner has an address people can write to.
    static var address: String? { (Bundle.main.object(forInfoDictionaryKey: "FoldlatchReportEmail") as? String).flatMap { $0.contains("@") ? $0 : nil } }
}

struct RecordChooser: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let pick: (PrivateRecord) -> Void
    var body: some View {
        let all = store.records.filter { $0.archived != true }
        NavigationStack { ScrollView { if all.isEmpty { EmptyFold(title: "No records yet", message: "Add a password, card or note under Records first.").padding(.top, 60) } else { VStack(spacing: 12) { Text("They get their own copy. Passkeys and old passwords stay with you.").font(.subheadline).foregroundStyle(Color.inkSoft).multilineTextAlignment(.center); ForEach(all) { r in Button { pick(r) } label: { RecordRow(record: r) }.buttonStyle(.plain).accessibilityIdentifier("record-\(r.id)") } }.padding(18) } }
            .foregroundStyle(Color.ink).paperBackground().navigationTitle("Share a record").navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } } } }
    }
}
struct RecordCard: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let record: PrivateRecord
    @State private var open: Set<UUID> = []
    @State private var kept = false
    @State private var failure: Failure?
    var body: some View {
        NavigationStack {
            Shield { ScrollView { VStack(alignment: .leading, spacing: 16) { ForEach(record.fields.filter { !$0.value.isEmpty }) { f in
                SheetCard(fold: 16) { HStack { VStack(alignment: .leading, spacing: 4) { Text(f.label).font(.caption).foregroundStyle(Color.inkSoft); Text(f.secret && !open.contains(f.id) ? "••••••••" : f.value).font(f.secret ? .body.monospaced() : .body) }; Spacer(); if f.secret { Button(open.contains(f.id) ? "Hide" : "Show", systemImage: open.contains(f.id) ? "eye.slash" : "eye") { if open.remove(f.id) == nil { open.insert(f.id) } }.labelStyle(.iconOnly) }; Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.setSecret(f.value); Haptic.tap() }.labelStyle(.iconOnly) } }
            } }.padding(18) }.foregroundStyle(Color.ink) }
            .background(Color.paper.ignoresSafeArea()).navigationTitle(record.title.isEmpty ? record.kind.title : record.title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }; ToolbarItem(placement: .confirmationAction) { Button(kept ? "Kept" : "Keep in Records") { do { var r = record; r.id = UUID(); try store.save(r); kept = true; Haptic.crease() } catch { failure = .init(error) } }.disabled(kept) } }
        }.failureAlert($failure)
    }
}

struct StickerPicker: View {
    @Environment(ChatCenter.self) private var center
    @Environment(VaultStore.self) private var store
    let pick: (String?, Data?) -> Void
    @State private var making = false
    @State private var busy = false
    @AppStorage("sticker-pack") private var pack = StickerPack.sweet
    @State private var failure: Failure?
    private let grid = [GridItem(.adaptive(minimum: 88), spacing: 12)]
    var body: some View {
        NavigationStack { ScrollView { VStack(alignment: .leading, spacing: 16) {
            Picker("Pack", selection: $pack) { ForEach(StickerPack.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented).accessibilityIdentifier("sticker-packs")
            if let n = pack.note { Text(n).font(.footnote).foregroundStyle(Color.inkSoft) }
            LazyVGrid(columns: grid, spacing: 14) {
                if pack == .folded { ForEach(ChatSticker.names, id: \.self) { n in Button { pick(n, nil) } label: { PaperSticker(name: n, size: 84) }.buttonStyle(.plain).accessibilityIdentifier("sticker-\(n)") } }
                else { ForEach(pack.items, id: \.id) { i in Button { pick(i.id, nil) } label: { PackSticker(item: i, size: 84) }.buttonStyle(.plain).accessibilityIdentifier("sticker-\(i.id)") } }
            }
            Text("Your own").font(.display(.title3)); Text("Made from photos in your vault, on this phone. Only the people you send them to ever see them.").font(.subheadline).foregroundStyle(Color.inkSoft)
            LazyVGrid(columns: grid, spacing: 14) {
                Button { making = true } label: { ZStack { FoldedSheet(fold: 20, radius: 16).fill(Color.sheet); if busy { ProgressView() } else { Image(systemName: "plus").font(.title).foregroundStyle(Color.coral) } }.frame(width: 84, height: 84) }.buttonStyle(.plain).accessibilityLabel("Make a sticker")
                ForEach(Array(center.me.stickers.enumerated()), id: \.element) { i, d in Button { pick(nil, d) } label: { StickerView(name: nil, image: d, size: 84) }.buttonStyle(.plain).contextMenu { Button("Delete", systemImage: "trash", role: .destructive) { try? center.changeMe { $0.stickers.remove(at: i) } } } }
            }
        }.padding(20) }.foregroundStyle(Color.ink).paperBackground().navigationTitle("Stickers").navigationBarTitleDisplayMode(.inline) }
        .presentationDetents([.medium, .large]).failureAlert($failure)
        .sheet(isPresented: $making) { PhotoPick(title: "Make a sticker", hint: "Choose a photo with one clear person, pet or thing.") { i in making = false; busy = true; Task { defer { busy = false }; do { let s = try await StickerMaker.make(from: store.data(i)); try center.changeMe { $0.stickers = [s] + $0.stickers.prefix(59) }; Haptic.crease() } catch { failure = .init(error) } } } }
    }
}
/// One photo from the vault.
struct PhotoPick: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let title: String, hint: String, pick: (VaultItem) -> Void
    @State private var chosen: Set<UUID> = []
    var body: some View { NavigationStack { ScrollView { Text(hint).font(.subheadline).foregroundStyle(Color.inkSoft).padding(); ItemGrid(items: store.visible.filter { $0.kind == .photo && !$0.isRestricted }, selecting: true, selection: $chosen) }.foregroundStyle(Color.ink).paperBackground().navigationTitle(title).navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } } }.onChange(of: chosen) { if let i = store.visible.first(where: { chosen.contains($0.id) }) { pick(i) } } } }
}

struct ProfileView: View {
    @Environment(ChatCenter.self) private var center
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var picture: Data?
    @State private var choosing = false
    @State private var busy = false
    @State private var failure: Failure?
    var body: some View {
        NavigationStack { PaperForm {
            Section { VStack(spacing: 14) { Portrait(name: name, picture: picture, size: 124); HStack(spacing: 20) { Button("Choose a photo") { choosing = true }; if picture != nil { Button("Remove", role: .destructive) { picture = nil } } }.font(.subheadline.weight(.semibold)).buttonStyle(.borderless) }.frame(maxWidth: .infinity).padding(.vertical, 6) }.listRowBackground(Color.clear)
            Section { TextField("Your name", text: $name).textContentType(.name).accessibilityIdentifier("my-name") } footer: { Text("Only people you chat with see this. It travels sealed, like a message, and there’s no public profile.") }
        }.paperBackground().navigationTitle("My profile").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }; ToolbarItem(placement: .confirmationAction) { Button("Save") { busy = true; Task { defer { busy = false }; do { try await center.setProfile(.init(name: name, picture: picture)); dismiss() } catch { failure = .init(error) } } }.disabled(busy) } } }
        .onAppear { name = center.me.profile.name; picture = center.me.profile.picture }.failureAlert($failure)
        .sheet(isPresented: $choosing) { PhotoPick(title: "Profile picture", hint: "Choose a photo from your vault.") { i in choosing = false; Task { do { picture = try await ChatWork.portrait(store.data(i)) } catch { failure = .init(error) } } } }
    }
}

/// What one chat sees of me: my main profile, or a name and picture only for it.
struct ChatProfileView: View {
    @Environment(ChatCenter.self) private var center
    @Environment(VaultStore.self) private var store
    let id: UUID
    @State private var own = false
    @State private var name = ""
    @State private var picture: Data?
    @State private var choosing = false
    @State private var busy = false
    @State private var failure: Failure?
    var body: some View {
        PaperForm {
            Section { Toggle("A different name for this chat", isOn: $own).accessibilityIdentifier("own-profile") } footer: { Text("Use another name and picture here, so this chat can’t be linked to your others by name.") }
            if own {
                Section { VStack(spacing: 14) { Portrait(name: name, picture: picture, size: 104); HStack(spacing: 20) { Button("Choose a photo") { choosing = true }; if picture != nil { Button("Remove", role: .destructive) { picture = nil } } }.font(.subheadline.weight(.semibold)).buttonStyle(.borderless) }.frame(maxWidth: .infinity).padding(.vertical, 6) }.listRowBackground(Color.clear)
                Section { TextField("Name for this chat", text: $name).textContentType(.name).accessibilityIdentifier("chat-name") }
            }
            Section { Button(busy ? "Saving…" : "Save") { save() }.disabled(busy || (own && name.trimmingCharacters(in: .whitespaces).isEmpty)).frame(maxWidth: .infinity) } footer: { Text("They’re told when the name changes. It travels sealed, like a message.") }
        }.paperBackground().navigationTitle("How they see you").navigationBarTitleDisplayMode(.inline).failureAlert($failure)
        .onAppear { let t = center.talk(id); own = t?.mine != nil; let p = t?.mine ?? center.me.profile; name = p.name; picture = p.picture }
        .sheet(isPresented: $choosing) { PhotoPick(title: "Picture for this chat", hint: "Choose a photo from your vault.") { i in choosing = false; Task { do { picture = try await ChatWork.portrait(store.data(i)) } catch { failure = .init(error) } } } }
    }
    private func save() { busy = true; Task { defer { busy = false }; do { try await center.setProfile(own ? .init(name: name, picture: picture) : nil, in: id); Haptic.crease() } catch { failure = .init(error) } } }
}

/// Asked once, before the first invitation or join: the name the other person sees.
struct NameFirst: View {
    @Environment(ChatCenter.self) private var center
    @Environment(VaultStore.self) private var store
    @State private var name = ""
    @State private var picture: Data?
    @State private var choosing = false
    @State private var busy = false
    @State private var failure: Failure?
    var body: some View {
        ScrollView { VStack(spacing: 18) {
            Text("How should they see you?").font(.display(.largeTitle)).multilineTextAlignment(.center).padding(.top, 30)
            Text("Your name travels sealed inside the invitation, so only the person you chat with sees it. There’s no public profile and nobody can search for you.").multilineTextAlignment(.center).foregroundStyle(Color.inkSoft)
            Portrait(name: name, picture: picture, size: 124).padding(.top, 6)
            HStack(spacing: 20) { Button(picture == nil ? "Add a photo" : "Change photo") { choosing = true }; if picture != nil { Button("Remove", role: .destructive) { picture = nil } } }.font(.subheadline.weight(.semibold))
            TextField("Your name", text: $name).textContentType(.name).submitLabel(.continue).padding(16).background(Color.sheet, in: .rect(cornerRadius: 16)).accessibilityIdentifier("first-name").onSubmit(go)
            Button(busy ? "Saving…" : "Continue") { go() }.buttonStyle(PrimaryButton()).disabled(busy || name.trimmingCharacters(in: .whitespaces).isEmpty)
            Text("A photo is optional. You can change both, or use a different name for one chat, at any time.").font(.footnote).foregroundStyle(Color.inkSoft).multilineTextAlignment(.center)
        }.padding(26).frame(maxWidth: 460).frame(maxWidth: .infinity) }
        .foregroundStyle(Color.ink).paperBackground().failureAlert($failure)
        .sheet(isPresented: $choosing) { PhotoPick(title: "Profile picture", hint: "Choose a photo from your vault.") { i in choosing = false; Task { do { picture = try await ChatWork.portrait(store.data(i)) } catch { failure = .init(error) } } } }
    }
    private func go() { guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }; busy = true; Task { defer { busy = false }; do { try await center.setProfile(.init(name: name, picture: picture)) } catch { failure = .init(error) } } }
}

struct StatusComposer: View {
    @Environment(ChatCenter.self) private var center
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var words = ""
    @State private var picture: Data?
    @State private var shown: CGImage?
    @State private var tint = 3
    @State private var people: Set<UUID> = []
    @State private var choosing = false
    @State private var busy = false
    @State private var failure: Failure?
    private var open: [Talk] { center.talks.filter { $0.stage == .open } }
    var body: some View {
        NavigationStack { ScrollView { VStack(spacing: 20) {
            ZStack { StatusSheet(tint: tint, image: shown); TextField("What’s on your mind?", text: $words, prompt: Text("What’s on your mind?").foregroundStyle((shown == nil ? Color.night : .white).opacity(0.6)), axis: .vertical).font(.display(.title2)).multilineTextAlignment(.center).foregroundStyle(shown == nil ? Color.night : .white).shadow(color: .black.opacity(shown == nil ? 0 : 0.6), radius: 6).padding(24).accessibilityIdentifier("status-words") }.frame(height: 320)
            HStack(spacing: 12) { ForEach(0..<5, id: \.self) { i in Button { tint = i; picture = nil; shown = nil } label: { Circle().fill(Color.tint(i).front).frame(width: 34, height: 34).overlay { if tint == i, shown == nil { Circle().stroke(Color.ink, lineWidth: 2.5).padding(-4) } } }.accessibilityLabel(Color.tint(i).name) }; Spacer(); Button("Photo", systemImage: "photo") { choosing = true }.font(.headline) }.buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 0) { Text("Who may see it").font(.display(.title3)).padding(.bottom, 10)
                if open.isEmpty { Text("You have no open chats yet.").foregroundStyle(Color.inkSoft) }
                ForEach(open) { t in Button { if people.remove(t.id) == nil { people.insert(t.id) } } label: { HStack(spacing: 12) { Portrait(name: t.name, picture: t.profile.picture, tint: t.tint, size: 40); Text(t.name); Spacer(); Image(systemName: people.contains(t.id) ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(Color.coral) }.padding(.vertical, 8).contentShape(.rect) }.buttonStyle(.plain).accessibilityAddTraits(people.contains(t.id) ? .isSelected : []) } }
            Text("It disappears after 24 hours, or when you take it back. Nobody is chosen for you.").font(.footnote).foregroundStyle(Color.inkSoft)
        }.padding(20).frame(maxWidth: 560).frame(maxWidth: .infinity) }.foregroundStyle(Color.ink).paperBackground().navigationTitle("New status").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }; ToolbarItem(placement: .confirmationAction) { Button("Post") { post() }.disabled(busy || people.isEmpty || (words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && picture == nil)) } } }.failureAlert($failure)
        .sheet(isPresented: $choosing) { PhotoPick(title: "Status photo", hint: "Choose a photo from your vault.") { i in choosing = false; Task { do { let d = try await ChatWork.poster(store.data(i)); picture = d; shown = await MediaTools.work { MediaTools.downsample(d, max: 1300) } } catch { failure = .init(error) } } } }
    }
    private func post() { busy = true; Task { defer { busy = false }; do { try await center.post(.init(text: words.lines(300), picture: picture, tint: tint), to: people); Haptic.unfold(); dismiss() } catch { failure = .init(error) } } }
}
struct StatusSheet: View { let tint: Int, image: CGImage?
    var body: some View { ZStack { FoldedSheet(fold: 46, radius: 26).fill(Color.tint(tint).front.gradient); if let image { Color.clear.overlay { Image(decorative: image, scale: 1).resizable().scaledToFill() }.clipShape(FoldedSheet(fold: 46, radius: 26)) }; FoldFlap(fold: 46).fill(Color.tint(tint).back) } }
}
/// Statuses one after another. `who` nil is one's own.
struct StatusShow: View {
    @Environment(ChatCenter.self) private var center
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var still
    let who: UUID?
    @State private var at = 0
    @State private var part = 0.0
    @State private var image: CGImage?
    @State private var held = false
    @State private var adding = false
    private var all: [ChatStatus] { (who.flatMap { center.talk($0)?.statuses } ?? center.me.statuses.map(\.status)).filter { $0.isLive() } }
    private var now: ChatStatus? { all.indices.contains(at) ? all[at] : nil }
    var body: some View {
        ZStack {
            Color.night.ignoresSafeArea()
            if let s = now { Shield { ZStack { StatusSheet(tint: s.tint, image: image); Text(s.text).font(.display(.title)).multilineTextAlignment(.center).foregroundStyle(s.picture == nil ? Color.night : .white).shadow(color: .black.opacity(s.picture == nil ? 0 : 0.7), radius: 8).padding(34) } }.padding(.horizontal, 14).padding(.top, 92).padding(.bottom, 76).accessibilityElement().accessibilityLabel(s.text.isEmpty ? "A photo" : s.text).accessibilityIdentifier("status") }
            HStack(spacing: 0) { Color.clear.contentShape(.rect).onTapGesture { move(-1) }; Color.clear.contentShape(.rect).onTapGesture { move(1) } }.padding(.top, 100).padding(.bottom, 90).accessibilityHidden(true)
        }
        .overlay(alignment: .top) { VStack(spacing: 14) {
            HStack(spacing: 5) { ForEach(all.indices, id: \.self) { i in GeometryReader { g in Capsule().fill(.white.opacity(0.3)); Capsule().fill(.white).frame(width: g.size.width * (i < at ? 1 : i == at ? part : 0)) }.frame(height: 3) } }
            HStack(spacing: 12) { let t = who.flatMap(center.talk); Portrait(name: t?.name ?? center.me.profile.name, picture: t?.profile.picture ?? (who == nil ? center.me.profile.picture : nil), tint: t?.tint ?? 0, size: 40); VStack(alignment: .leading) { Text(t?.name ?? "My status").font(.headline); if let s = now { Text(s.at, format: .relative(presentation: .named)).font(.caption).opacity(0.8) } }; Spacer(); Button { dismiss() } label: { Image(systemName: "xmark").font(.headline).frame(width: 44, height: 44) }.accessibilityLabel("Close") }
        }.foregroundStyle(.white).padding(.horizontal, 18).padding(.top, 6) }
        .overlay(alignment: .bottom) { if who == nil, let s = now { HStack { Button("Take back", systemImage: "arrow.uturn.backward") { let last = all.count == 1; Task { try? await center.dropStatus(s.id) }; if last { dismiss() } else { at = 0; part = 0 } }; Spacer(); Text("For \(center.me.statuses.first { $0.id == s.id }?.to.count ?? 0)").opacity(0.8); Spacer(); Button("New", systemImage: "plus") { held = true; adding = true } }.font(.headline).foregroundStyle(.white).padding(.horizontal, 24).frame(height: 60) } }
        .task(id: at) { image = nil; part = 0; if let p = now?.picture { image = await MediaTools.work { MediaTools.downsample(p, max: 1300) } }; while part < 1, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)); if !held, !center.captured { part += 0.01 } }; if !Task.isCancelled, !still { move(1) } }
        .sheet(isPresented: $adding, onDismiss: { held = false }) { StatusComposer() }.environment(\.colorScheme, .light)
    }
    private func move(_ d: Int) { let n = at + d; if n >= all.count { if d > 0 { dismiss() } } else { at = max(0, n) } }
}
