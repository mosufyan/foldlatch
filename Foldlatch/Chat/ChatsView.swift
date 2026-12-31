import SwiftUI

/// A person, as a small sheet with their picture or their first letter.
struct Portrait: View {
    let name: String, picture: Data?
    var tint = 0
    var size: CGFloat = 54
    var ring = false
    @State private var shown: CGImage?
    var body: some View {
        ZStack {
            if let shown { Image(decorative: shown, scale: 1).resizable().scaledToFill() } else { Color.tint(tint).front; Text(name.first.map { String($0).uppercased() } ?? "?").font(.system(size: size * 0.42, weight: .semibold, design: .serif)).foregroundStyle(Color.night) }
        }.frame(width: size, height: size).clipShape(FoldedSheet(fold: size * 0.24, radius: size * 0.2)).contentShape(.rect).overlay { FoldFlap(fold: size * 0.24).fill(Color.tint(tint).back) }
        .padding(ring ? 5 : 0).overlay { if ring { FoldedSheet(fold: size * 0.27, radius: size * 0.25).stroke(Color.coral, lineWidth: 2.5) } }
        .task(id: picture) { shown = nil; if let picture { shown = await MediaTools.work { MediaTools.downsample(picture, max: 480) } } }.accessibilityHidden(true)
    }
}
extension Talk { var tint: Int { Int(them?.id.first ?? 0) } }

struct ChatsView: View {
    @Environment(ChatCenter.self) private var center
    @Environment(AppModel.self) private var model
    @State private var path: [UUID] = []
    @State private var page: Page?
    @State private var ticket: ChatStart.Ticket?
    @State private var managing: Managed?
    struct Managed: Identifiable { let id: UUID; var ask: PersonPage.Ask? = nil }
    @State private var watching: Watching?
    @State private var failure: Failure?
    enum Page: String, Identifiable { case rules, invite, scan, paste, me, status; var id: Self { self } }
    struct Watching: Identifiable { let id: UUID?; var key: String { id?.uuidString ?? "me" } }
    var body: some View {
        NavigationStack(path: $path) {
            Group { if center.talks.isEmpty { empty } else { list } }
                .foregroundStyle(Color.ink).paperBackground().navigationTitle("Chats")
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Menu("Start a chat", systemImage: "plus") { Button("Invite someone", systemImage: "qrcode") { begin(.invite) }; Button("Scan an invitation", systemImage: "qrcode.viewfinder") { begin(.scan) }; Button("Paste an invitation", systemImage: "doc.on.clipboard") { begin(.paste) }; Button("My profile", systemImage: "person.crop.square") { page = .me } } } }
                .navigationDestination(for: UUID.self) { ChatView(id: $0) }
        }
        .sheet(item: $page) { p in switch p { case .rules: ChatRules { page = nil }; case .invite: InviteView(); case .scan: ScanSheet(hint: "Point at the code on their phone") { s in guard let t = parse(s) else { return false }; page = nil; ticket = t; return true }; case .paste: PasteInvite { s in guard let t = parse(s) else { return false }; page = nil; ticket = t; return true }; case .me: ProfileView(); case .status: StatusComposer() } }
        .sheet(item: $ticket) { t in JoinView(ticket: t) { path = [$0] } }
        .sheet(item: $managing) { m in PersonPage(id: m.id, left: { managing = nil }, first: m.ask) }
        .fullScreenCover(item: $watching) { w in StatusShow(who: w.id) }
        .onChange(of: model.pendingInvite, initial: true) { _, s in if let s { model.pendingInvite = nil; if !center.me.agreed { page = .rules }; ticket = parse(s); if ticket == nil { failure = .init("That isn’t a Foldlatch invitation.") } } }
        .failureAlert($failure).task { center.tidy() }
    }
    private func parse(_ s: String) -> ChatStart.Ticket? { let s = s.trimmingCharacters(in: .whitespacesAndNewlines); return center.server.flatMap { .init(s, server: $0) } }
    private var note: String {
        if center.leaving.contains(where: { !$0.outbox.isEmpty || !$0.deletes.isEmpty }) { return "A chat you ended is still closing. It finishes as soon as you’re online." }
        return center.leaving.contains { !$0.farewell.isEmpty } ? "What you took back disappears from the other phone when it’s next online. That phone hasn’t confirmed it yet." : "New messages arrive while Foldlatch is open."
    }
    private func begin(_ p: Page) { page = p }
    private var empty: some View {
        ScrollView {
            VStack(spacing: 18) {
                ZStack { PaperSticker(name: "plane", size: 112).offset(x: 22, y: -4); PaperSticker(name: "heart", size: 58).offset(x: -56, y: 30) }.frame(height: 124).accessibilityHidden(true)
                Text("Talk to one person, privately").font(.display(.title)).multilineTextAlignment(.center)
                VStack(alignment: .leading, spacing: 14) {
                    point("envelope.badge.shield.half.filled", "Nobody can find you here. A chat begins with an invitation you give yourself.")
                    point("hand.raised", "You decide how long each photo lasts, and you can take back anything you’ve sent.")
                    point("eye.slash", "Screenshots come out empty, and you’re told if someone tries.")
                }.padding(.vertical, 4)
                Text("Highly restricted, highly confidential, highly secure, end-to-end encrypted, and completely private.").font(.system(.subheadline, design: .serif)).italic().multilineTextAlignment(.center).foregroundStyle(Color.inkSoft)
                Button("Invite someone") { begin(.invite) }.buttonStyle(PrimaryButton())
                Menu { Button("Scan an invitation", systemImage: "qrcode.viewfinder") { begin(.scan) }; Button("Paste an invitation", systemImage: "doc.on.clipboard") { begin(.paste) } } label: { Text("I have an invitation").font(.headline).frame(maxWidth: .infinity, minHeight: 44) }.accessibilityIdentifier("have-invitation")
            }.padding(24).frame(maxWidth: 480).frame(maxWidth: .infinity)
        }.contentMargins(.bottom, 96, for: .scrollContent) // the last line scrolls clear of the tab bar
    }
    private func point(_ i: String, _ t: String) -> some View { HStack(alignment: .firstTextBaseline, spacing: 14) { Image(systemName: i).foregroundStyle(Color.coral).frame(width: 26); Text(t).fixedSize(horizontal: false, vertical: true) }.accessibilityElement(children: .combine) }

    private var list: some View {
        ScrollView {
            strip.padding(.top, 6)
            VStack(spacing: 0) { ForEach(center.talks) { t in
                Button { if t.stage == .invited { page = .invite } else { path = [t.id] } } label: { row(t) }.buttonStyle(.plain).accessibilityIdentifier("talk-\(t.name)")
                    .contextMenu {
                        if t.stage == .invited { Button("Cancel this invitation", systemImage: "xmark.circle", role: .destructive) { Task { do { try await center.leave(t.id, everything: false) } catch { failure = .init(error) } } } }
                        else { Button("Details", systemImage: "person.crop.circle") { managing = .init(id: t.id) }; Button("End this chat", systemImage: "door.left.hand.closed", role: .destructive) { managing = .init(id: t.id, ask: .leave) }; Button("Block \(t.name)", systemImage: "hand.raised", role: .destructive) { managing = .init(id: t.id, ask: .block) } }
                    }
                if t.id != center.talks.last?.id { Divider().padding(.leading, 90) }
            } }.background(Color.sheet, in: .rect(cornerRadius: 20)).padding(.horizontal, 16)
            Text(note).font(.footnote).foregroundStyle(Color.inkSoft).padding(.top, 18)
            Text("Touch and hold a chat to end it or block someone.").font(.footnote).foregroundStyle(Color.inkSoft).padding(.bottom, 18)
        }
    }
    private var strip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 16) {
                let live = center.me.statuses.contains { $0.status.isLive() }
                Button { if live { watching = .init(id: nil) } else { page = .status } } label: { face("My status", center.me.profile.picture, 0, live, portrait: center.me.profile.name).overlay(alignment: .topTrailing) { if !live { Image(systemName: "plus.circle.fill").symbolRenderingMode(.palette).foregroundStyle(.white, Color.coralFill).font(.title3).offset(x: 6, y: -6) } } }
                ForEach(center.talks.filter { $0.stage == .open && $0.statuses.contains { $0.isLive() } }) { t in Button { watching = .init(id: t.id) } label: { face(t.name, t.profile.picture, t.tint, true) } }
            }.buttonStyle(.plain).padding(.horizontal, 18).padding(.vertical, 10)
        }
    }
    private func face(_ n: String, _ p: Data?, _ tint: Int, _ ring: Bool, portrait: String? = nil) -> some View { VStack(spacing: 6) { Portrait(name: portrait ?? n, picture: p, tint: tint, size: 60, ring: ring).frame(width: 70, height: 70); Text(n).font(.caption).lineLimit(1).frame(maxWidth: 76) }.accessibilityElement(children: .combine) }
    private func row(_ t: Talk) -> some View {
        HStack(spacing: 14) {
            if t.stage == .invited { Image(systemName: "qrcode").font(.title).foregroundStyle(Color.inkSoft).frame(width: 56, height: 56) } else { Portrait(name: t.name, picture: t.profile.picture, tint: t.tint, size: 56).saturation(t.stage == .ended ? 0 : 1) }
            VStack(alignment: .leading, spacing: 3) { HStack { Text(t.stage == .invited ? "Invitation" : t.name).font(.headline).lineLimit(1); if t.verified { Image(systemName: "checkmark.seal.fill").font(.caption).foregroundStyle(Color.tint(2).back).accessibilityLabel("Checked in person") }; Spacer(); if let d = t.last?.at { Text(d, format: Calendar.current.isDateInToday(d) ? .dateTime.hour().minute() : .dateTime.day().month()).font(.caption).foregroundStyle(Color.inkSoft) } }
                HStack { Text(summary(t)).font(.subheadline).foregroundStyle(t.unread > 0 || t.stage == .asking ? Color.ink : Color.inkSoft).lineLimit(1); Spacer(); if t.unread > 0 { Text("\(t.unread)").font(.caption.bold()).monospacedDigit().foregroundStyle(.white).padding(.horizontal, 7).padding(.vertical, 2).background(Color.coralFill, in: .capsule).accessibilityLabel("\(t.unread) new") } } }
        }.padding(14).contentShape(.rect)
    }
    /// Says what kind of thing came last, never what it says, so a glance over a shoulder gives nothing away.
    private func summary(_ t: Talk) -> String {
        switch t.stage { case .invited: return "Waiting for them to answer"; case .asking: return "Answered your invitation"; case .ended: return "This chat has ended"; case .open: break }
        guard let n = t.last else { return "Say hello" }; let who = n.mine ? "You sent " : "Sent you "
        switch n.content { case .text: return who + "a message"; case .media(let m): return who + (m.kind == .photo ? "a photo" : m.kind == .video ? "a video" : "a voice message"); case .record: return who + "something from Records"; case .sticker: return who + "a sticker"; case .gone: return n.mine ? "You took something back" : "Something was taken back"; case .event(let e): return e == .started ? "Say hello" : e.words(t.name) }
    }
}

/// Read and agreed to once, before the first chat.
struct ChatRules: View {
    @Environment(ChatCenter.self) private var center
    let done: () -> Void
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("Before you chat").font(.display(.largeTitle)).padding(.top, 28)
                rule("Ask first", "Never send or ask for intimate pictures without the other person’s clear consent, and never of anyone under 18.")
                rule("Respect a take-back", "What someone shares stays theirs. They can take it back at any time.")
                rule("Block and report", "Every chat has both. People who threaten or blackmail are committing a crime, and you can get help.")
                rule("Know the limit", "A second phone can always photograph this one. Send private things only to someone you trust.")
                Button("I agree") { try? center.changeMe { $0.agreed = true }; Haptic.crease(); done() }.buttonStyle(PrimaryButton()).padding(.top, 8)
            }.padding(26).frame(maxWidth: 520).frame(maxWidth: .infinity)
        }.foregroundStyle(Color.ink).paperBackground().interactiveDismissDisabled()
    }
    private func rule(_ t: String, _ s: String) -> some View { VStack(alignment: .leading, spacing: 5) { Text(t).font(.headline); Text(s).foregroundStyle(Color.inkSoft).fixedSize(horizontal: false, vertical: true) } }
}

struct InviteView: View {
    @Environment(ChatCenter.self) private var center
    @Environment(\.dismiss) private var dismiss
    @State private var id: UUID?
    @State private var sending = false
    @State private var failure: Failure?
    private var talk: Talk? { center.talks.first { $0.id == id } }
    var body: some View {
        NavigationStack {
            if !center.me.agreed { ChatRules {}.toolbar { cancel } } else if center.me.profile.name.isEmpty { NameFirst().toolbar { cancel } } else {
                ScrollView { VStack(spacing: 20) {
                    if let t = talk, t.stage != .invited { Spacer(minLength: 80); Portrait(name: t.name, picture: nil, tint: t.tint, size: 110); Label("\(t.name) answered", systemImage: "checkmark.circle.fill").font(.display(.title)).foregroundStyle(Color.tint(2).back); Text("Open the chat and compare the four words with them before you say yes.").multilineTextAlignment(.center).foregroundStyle(Color.inkSoft); Button("Done") { dismiss() }.buttonStyle(PrimaryButton()).padding(.top, 10) }
                    else if let p = talk?.pending { code(p) } else if center.server == nil { EmptyFold(title: "Chat isn’t available yet", message: "This version of Foldlatch isn’t connected to a relay.") } else { ProgressView().controlSize(.large).padding(.top, 120) }
                }.padding(24).frame(maxWidth: 460).frame(maxWidth: .infinity) }.toolbar { cancel }
            }
        }.foregroundStyle(Color.ink).background(Color.paper.ignoresSafeArea()).failureAlert($failure)
        .task(id: center.me.agreed && !center.me.profile.name.isEmpty) { guard center.me.agreed, !center.me.profile.name.isEmpty, id == nil, center.server != nil else { return }; if let t = center.talks.first(where: { $0.stage == .invited && ($0.pending?.until ?? .distantPast) > .now }) { id = t.id } else { do { id = try await center.invite().id } catch { failure = .init(error) } } }
        .sheet(isPresented: $sending) { if let l = talk?.pending?.link { ActivityText(text: "Join me in a private chat on Foldlatch. Open this on your iPhone. It works once, for one person.\n\n\(center.server.flatMap { ChatStart.Ticket(l)?.web($0) } ?? l)") } }
    }
    private var cancel: some ToolbarContent { ToolbarItem(placement: .cancellationAction) { Button("Close", role: .cancel) { dismiss() } } }
    @ViewBuilder private func code(_ p: Talk.Pending) -> some View {
        Text("Invite one person").font(.display(.title)); Text("Together? Let them scan this in Foldlatch, under Chats.").multilineTextAlignment(.center).foregroundStyle(Color.inkSoft)
        if let q = CardCode.image(text: p.link) { Image(uiImage: q).interpolation(.none).resizable().scaledToFit().frame(maxWidth: 270).padding(30).background(.white, in: FoldedSheet(fold: 26, radius: 22)).overlay { FoldFlap(fold: 26).fill(Color.tint(0).back) }.accessibilityLabel("Invitation code").accessibilityIdentifier("invite-code") }
        Button("Send it instead", systemImage: "square.and.arrow.up") { sending = true }.buttonStyle(PrimaryButton())
        Text("It works once and ends \(p.until.formatted(.relative(presentation: .named))). You’ll see who answered before anything opens.").font(.footnote).multilineTextAlignment(.center).foregroundStyle(Color.inkSoft)
        Button("Already used? Make a new one") { Task { do { id = try await center.invite().id } catch { failure = .init(error) } } }.font(.subheadline).frame(minHeight: 44).accessibilityIdentifier("invite-again")
        Button("Cancel this invitation", role: .destructive) { if let id { Task { do { try await center.leave(id, everything: false); dismiss() } catch { failure = .init(error) } } } }.font(.subheadline).frame(minHeight: 44)
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-uitest") { Text(p.link).font(.system(size: 4)).accessibilityIdentifier("invite-link") }
        #endif
    }
}

struct JoinView: View {
    @Environment(ChatCenter.self) private var center
    @Environment(\.dismiss) private var dismiss
    let ticket: ChatStart.Ticket, joined: (UUID) -> Void
    @State private var found: (ChatStart.Invitation, Data)?
    @State private var why: String?
    @State private var busy = false
    var body: some View {
        NavigationStack {
            if !center.me.agreed { ChatRules {} } else if center.me.profile.name.isEmpty { NameFirst() } else {
                VStack(spacing: 20) {
                    if let (v, raw) = found {
                        Spacer(); Portrait(name: v.card.name, picture: nil, tint: Int(v.card.id.first ?? 0), size: 110); Text("\(v.card.name.isEmpty ? "Someone" : v.card.name) invites you").font(.display(.title)).multilineTextAlignment(.center)
                        Text("Anyone can write any name. Join only if this person told you to expect it. You can compare four words with them afterwards.").multilineTextAlignment(.center).foregroundStyle(Color.inkSoft); Spacer()
                        Button(busy ? "Joining…" : "Join the chat") { busy = true; Task { defer { busy = false }; do { let id = try await center.accept(v, raw); Haptic.unfold(); dismiss(); joined(id) } catch { why = error.localizedDescription; found = nil } } }.buttonStyle(PrimaryButton()).disabled(busy)
                        Button("No, thanks", role: .cancel) { dismiss() }.frame(minHeight: 44)
                    } else if let why { EmptyFold(title: "This invitation didn’t open", message: why); Button("Close") { dismiss() }.buttonStyle(PrimaryButton()) } else { ProgressView().controlSize(.large) }
                }.padding(26).frame(maxWidth: 460).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.paper.ignoresSafeArea())
                .task { guard found == nil, why == nil else { return }; do { found = try await center.look(ticket.link) } catch { why = (error as? VaultError) == .notFound ? "It was already used, was cancelled or has run out. Ask for a new one." : error.localizedDescription } }
            }
        }.foregroundStyle(Color.ink).interactiveDismissDisabled(busy)
    }
}

/// Paste uses iOS's own Paste button, so the app reads the clipboard only when the person taps it, with no permission prompt.
struct PasteInvite: View {
    let take: (String) -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""
    @State private var wrong = false
    var body: some View {
        NavigationStack {
            VStack(spacing: 22) {
                Image(systemName: "doc.on.clipboard").font(.system(size: 44)).foregroundStyle(Color.coral).padding(.top, 24)
                Text("Copy the invitation they sent you, then tap Paste. The whole message is fine.").multilineTextAlignment(.center).foregroundStyle(Color.inkSoft)
                PasteButton(payloadType: String.self) { items in
                    Task { @MainActor in if !items.contains(where: take) { wrong = true } }
                }
                .buttonBorderShape(.capsule).controlSize(.large).tint(.coral).accessibilityIdentifier("paste-invite")
                TextField("Or paste it here", text: $typed, axis: .vertical)
                    .lineLimit(1...4).textInputAutocapitalization(.never).autocorrectionDisabled().padding(14)
                    .background(Color.sheet, in: .rect(cornerRadius: 14)).accessibilityIdentifier("paste-invite-field")
                    .onSubmit { if !take(typed) { wrong = true } }
                Button("Use this invitation") { if !take(typed) { wrong = true } }.disabled(typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).font(.headline)
                if wrong { Text("That isn’t a Foldlatch invitation. Ask them to send a new one; each works once.").font(.footnote).foregroundStyle(Color.coral).multilineTextAlignment(.center) }
                Spacer()
            }
            .padding(.horizontal, 28).foregroundStyle(Color.ink).paperBackground()
            .navigationTitle("Paste an invitation").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}
