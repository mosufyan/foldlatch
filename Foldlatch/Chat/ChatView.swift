import SwiftUI

struct ChatView: View {
    @Environment(ChatCenter.self) private var center
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    @State private var draft = ""
    @State private var voice = VoiceRecorder()
    @State private var player = VoicePlayer()
    @State private var page: Page?
    @State private var secret: Secret?
    @State private var held: UUID?
    @State private var risky: Risky?
    @State private var sharing: PrivateRecord?
    @State private var here = false
    @State private var failure: Failure?
    @FocusState private var typing: Bool
    enum Page: Identifiable { case person, stickers, records, vault, camera, card(PrivateRecord), send([ChatSource]); var id: String { switch self { case .person: "person"; case .stickers: "stickers"; case .records: "records"; case .vault: "vault"; case .camera: "camera"; case .card(let r): r.id.uuidString; case .send(let s): s.map(\.id.uuidString).joined() } } }
    struct Secret: Identifiable { let id: UUID }
    struct Risky: Identifiable { let record: PrivateRecord; var id: UUID { record.id } }
    var body: some View {
        Group { if let t = center.talk(id) { switch t.stage { case .asking: AnswerView(talk: t); default: chat(t) } } else { Color.clear.onAppear { dismiss() } } }
            .foregroundStyle(Color.ink).background(Color.paper.ignoresSafeArea()).toolbar(.hidden, for: .tabBar).failureAlert($failure)
    }
    private func chat(_ t: Talk) -> some View {
        VStack(spacing: 0) {
            if t.recording { Label("\(t.name)’s screen is being recorded or shared", systemImage: "record.circle").font(.subheadline.weight(.semibold)).foregroundStyle(.white).padding(.vertical, 9).frame(maxWidth: .infinity).background(Color.coralFill, ignoresSafeAreaEdges: []).accessibilityIdentifier("recording-banner") }
            if t.stage == .open, !t.verified { Button { page = .person } label: { HStack(spacing: 10) { Image(systemName: "checkmark.shield").font(.title3).foregroundStyle(Color.coral); VStack(alignment: .leading, spacing: 2) { Text("Not checked yet").font(.subheadline.weight(.semibold)); Text("Compare the four words with \(t.name) in person or on a call.").font(.caption).foregroundStyle(Color.inkSoft) }; Spacer(); Text("Check").font(.subheadline.weight(.semibold)).foregroundStyle(Color.coral) }.padding(.horizontal, 16).padding(.vertical, 10).background(Color.sheet) }.buttonStyle(.plain).accessibilityIdentifier("not-checked") }
            Shield { ChatPaper(talk: t, playing: player.note, part: player.part, open: open, hold: { n in typing = false; withAnimation(.snappy(duration: 0.25)) { held = n.id }; Haptic.crease() }, record: { page = .card($0) }).environment(center) }
            if t.stage == .ended { ended(t) } else if let n = t.notes.first(where: { $0.id == held }) { MarkBar(note: n, close: { withAnimation(.snappy(duration: 0.25)) { held = nil } }, mark: mark, back: back) } else { bar(t) }
        }
        .navigationTitle(t.name).navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Details, end or block", systemImage: "ellipsis.circle") { page = .person }.accessibilityIdentifier("chat-more") }; ToolbarItem(placement: .principal) { Button { page = .person } label: { HStack(spacing: 9) { Portrait(name: t.name, picture: t.profile.picture, tint: t.tint, size: 30); VStack(alignment: .leading, spacing: 0) { Text(t.name).font(.headline).lineLimit(1); if !center.online.contains(id), t.stage == .open { Text("Waiting for a connection").font(.caption2).foregroundStyle(Color.inkSoft) } } }.contentShape(.rect) }.buttonStyle(.plain).accessibilityLabel("\(t.name), details").accessibilityIdentifier("person") } }
        .sheet(item: $page) { p in switch p {
            case .person: PersonPage(id: id) { page = nil; dismiss() }
            case .stickers: StickerPicker { name, image in page = nil; run { try await center.sticker(name: name, image: image, in: id) } }
            case .records: RecordChooser { r in page = nil; sharing = r }
            case .vault: NavigationStack { VaultPicker(title: "Send from your vault", hint: "Choose up to 10. They get a clean copy, without the place or date.", range: 1...10, fits: { $0.kind != .document }) { SendMedia(id: id, sources: $0.map { .vault($0) }) { page = nil } }.toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { page = nil } } } }
            case .camera: CameraView { r in switch r { case .success(let u): Task { try? await Task.sleep(for: .milliseconds(600)); page = .send([.file(u)]) }; case .failure(let e): failure = .init(e) } }.ignoresSafeArea()
            case .card(let r): RecordCard(record: r)
            case .send(let s): SendMedia(id: id, sources: s)
        } }
        .fullScreenCover(item: $secret) { SecretView(talk: id, note: $0.id) }
        .alert(sharing.map { "Send “\($0.title.isEmpty ? $0.kind.title : $0.title)” to \(t.name)?" } ?? "", isPresented: .init(get: { sharing != nil }, set: { if !$0 { sharing = nil } }), presenting: sharing) { r in
            Button("Send to \(t.name)") { sharing = nil; if t.recording { risky = .init(record: r) } else { run { try await center.record(r, in: id) } } }
            Button("Cancel", role: .cancel) { sharing = nil }
        } message: { _ in Text("\(t.name) gets their own copy. Taking it back removes it from the chat, but not a password they already copied or kept in their Records. If you ever need to stop them using it, change the password.") }
        .sheet(item: $risky) { r in RecordingWarning(name: t.name, words: "What you send could be kept by whoever is recording. Wait until it stops, or send this one anyway.") { run { try await center.record(r.record, in: id) } } }
        .task(id: t.unread) { await center.readAll(id) }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.userDidTakeScreenshotNotification)) { _ in Task { await center.screenshot(in: id) } }
        .onChange(of: player.note.map(isThere)) { _, there in if there == false { player.stop() } } // taken back while it plays
        .onChange(of: center.captured) { if center.captured { player.stop() } }.onAppear { here = true }.onDisappear { here = false; voice.drop(); player.stop() }
    }
    private func isThere(_ n: UUID) -> Bool { if case .media? = center.talk(id)?.notes.first(where: { $0.id == n })?.content { true } else { false } }
    /// Long text goes as several messages. Whatever couldn't be sent comes back to the field, unless something new is there.
    private func send() {
        var rest = draft.messages(); guard rest.count <= 10 else { failure = .init("That’s too long for a chat. Send it in smaller parts."); return }; draft = ""
        Task { do { while let s = rest.first { try await center.text(s, in: id); rest.removeFirst() }; Haptic.tap() } catch { if draft.isEmpty { draft = rest.joined(separator: "\n") }; failure = .init(error); Haptic.refuse() } }
    }
    private func run(_ f: @escaping () async throws -> Void) { Task { do { try await f(); Haptic.tap() } catch { failure = .init(error); Haptic.refuse() } } }
    private func mark(_ n: ChatNote, _ s: String?) { withAnimation(.snappy(duration: 0.25)) { held = nil }; run { try await center.mark(n.id, s, in: id) } }
    private func back(_ n: ChatNote) { withAnimation(.snappy(duration: 0.25)) { held = nil }; run { try await center.takeBack([n.id], in: id) } }
    private func open(_ n: ChatNote, _ m: ChatMedia) {
        guard m.kind == .voice else { secret = .init(id: n.id); return }
        if player.note == n.id { player.stop(); return }; run {
            let d = try await center.open(n.id, in: id); while center.captured, here { try await Task.sleep(for: .milliseconds(200)) } // a recording that began while it loaded hears nothing
            if here, isThere(n.id) { try player.play(d, note: n.id) }
        }
    }

    @ViewBuilder private func bar(_ t: Talk) -> some View {
        if voice.on || voice.made != nil { VoiceBar(voice: voice) { m in page = .send([.voice(m.data, m.seconds, m.wave)]); voice.drop() } }
        else {
            HStack(alignment: .bottom, spacing: 8) {
                Menu { Button("From your vault", systemImage: "photo.on.rectangle") { page = .vault }; Button("Camera", systemImage: "camera") { if UIImagePickerController.isSourceTypeAvailable(.camera) { page = .camera } else { failure = .init("This device has no camera available.") } }; Button("A password or record", systemImage: "key") { page = .records } } label: { Image(systemName: "plus").font(.title3.weight(.semibold)).frame(width: 44, height: 44).background(Color.sheet, in: .circle) }.accessibilityLabel("Share something")
                HStack(alignment: .bottom, spacing: 2) {
                    TextField("Message", text: $draft, axis: .vertical).lineLimit(1...6).focused($typing).padding(.vertical, 11).padding(.leading, 16).accessibilityIdentifier("message")
                    Button { typing = false; page = .stickers } label: { Image(systemName: "face.smiling").font(.title3).foregroundStyle(Color.inkSoft).frame(width: 42, height: 44) }.accessibilityLabel("Stickers")
                }.background(Color.sheet, in: .rect(cornerRadius: 22))
                if draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { Button { typing = false; Task { await voice.start(); if voice.refused { failure = .init("The microphone is off. Turn it on for Foldlatch in the Settings app.") } } } label: { Image(systemName: "mic.fill").font(.title3).frame(width: 44, height: 44).background(Color.sheet, in: .circle) }.accessibilityLabel("Record a voice message") }
                else { Button { send() } label: { Image(systemName: "arrow.up").font(.title3.bold()).foregroundStyle(.white).frame(width: 44, height: 44).background(Color.coralFill, in: .circle) }.accessibilityLabel("Send") }
            }.padding(.horizontal, 12).padding(.vertical, 8)
        }
    }
    private func ended(_ t: Talk) -> some View { VStack(spacing: 10) { Text("\(t.name) ended this chat, or it was idle too long.").font(.subheadline).foregroundStyle(Color.inkSoft).multilineTextAlignment(.center); Button("Delete it from this phone", role: .destructive) { center.forget(id); dismiss() }.font(.headline).frame(minHeight: 44) }.padding().frame(maxWidth: .infinity) }
}

/// Someone answered. Nothing they do reaches this phone until the answer is yes.
private struct AnswerView: View {
    @Environment(ChatCenter.self) private var center
    @Environment(\.dismiss) private var dismiss
    let talk: Talk
    @State private var busy = false
    @State private var failure: Failure?
    var body: some View {
        ScrollView { VStack(spacing: 20) {
            Portrait(name: talk.name, picture: nil, tint: talk.tint, size: 104).padding(.top, 30); Text("Is this \(talk.name)?").font(.display(.title)).multilineTextAlignment(.center)
            Text("Someone used your invitation and gave this name. Ask them to read the four words on their screen, in person or on a call where you know their voice.").multilineTextAlignment(.center).foregroundStyle(Color.inkSoft)
            WordCard(words: talk.words)
            Button("The words match, start chatting") { go { try await center.approve(talk.id); try center.verify(talk.id, true) } }.buttonStyle(PrimaryButton()).disabled(busy)
            Button("Start without checking") { go { try await center.approve(talk.id) } }.font(.headline).frame(minHeight: 44).disabled(busy)
            Text("You can check the words later. Until then the chat says it isn’t checked.").font(.footnote).foregroundStyle(Color.inkSoft).multilineTextAlignment(.center)
            Button("No, turn them away", role: .destructive) { go { try await center.leave(talk.id, everything: false); dismiss() } }.frame(minHeight: 44).disabled(busy)
        }.padding(26).frame(maxWidth: 460).frame(maxWidth: .infinity) }.navigationTitle("Invitation").navigationBarTitleDisplayMode(.inline).failureAlert($failure)
    }
    private func go(_ f: @escaping () async throws -> Void) { busy = true; Task { defer { busy = false }; do { try await f(); Haptic.unfold() } catch { failure = .init(error) } } }
}
struct WordCard: View { let words: [String]
    var body: some View { SheetCard { LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 14) { ForEach(Array(words.enumerated()), id: \.offset) { Text($1).font(.display(.title3)).frame(maxWidth: .infinity) } } }.accessibilityElement(children: .combine).accessibilityIdentifier("words") }
}

// MARK: The paper the chat is written on

struct ChatPaper: View {
    @Environment(ChatCenter.self) private var center
    let talk: Talk, playing: UUID?, part: Double, open: (ChatNote, ChatMedia) -> Void, hold: (ChatNote) -> Void, record: (PrivateRecord) -> Void
    @State private var place = ScrollPosition(edge: .bottom)
    private var lastMine: UUID? { talk.notes.last { n in if case .event = n.content { false } else { n.mine } }?.id }
    var body: some View {
        ScrollView {
            LazyVStack(spacing: 5) {
                ForEach(Array(talk.notes.enumerated()), id: \.element.id) { i, n in
                    let before = i > 0 ? talk.notes[i - 1] : nil
                    if before.map({ !Calendar.current.isDate($0.at, inSameDayAs: n.at) }) ?? true { Text(n.at, format: .dateTime.weekday(.wide).day().month(.wide)).font(.caption.weight(.semibold)).foregroundStyle(Color.inkSoft).padding(.top, 18).padding(.bottom, 6) }
                    line(n).padding(.top, before?.mine == n.mine ? 0 : 8)
                    if n.id == lastMine { Text(state(n)).font(.caption2).foregroundStyle(Color.inkSoft).frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, 6).accessibilityIdentifier("state") }
                }
            }.padding(.horizontal, 14).padding(.vertical, 10).frame(maxWidth: 760).frame(maxWidth: .infinity)
        }.defaultScrollAnchor(.bottom).scrollPosition($place).onChange(of: lastMine) { withAnimation(.snappy) { place.scrollTo(edge: .bottom) } } // what you send comes into view, wherever you were reading
        .scrollDismissesKeyboard(.interactively).foregroundStyle(Color.ink)
        .background { creases }
    }
    /// Two soft creases, as if the chat had been unfolded.
    private var creases: some View { GeometryReader { g in ZStack { ForEach([0.34, 0.68], id: \.self) { y in LinearGradient(colors: [.clear, Color.ink.opacity(0.028), .clear], startPoint: .top, endPoint: .bottom).frame(height: 14).position(x: g.size.width / 2, y: g.size.height * y) } } }.background(Color.paper).accessibilityHidden(true) }
    private func state(_ n: ChatNote) -> String { if !n.sent { return "Waiting to send" }; if let o = n.opened { return "Opened \(o.formatted(date: .omitted, time: .shortened))" }; if let r = talk.readUpTo, r >= n.at.addingTimeInterval(-1) { return "Seen" }; return "Sent" }
    @ViewBuilder private func line(_ n: ChatNote) -> some View {
        if case .event(let e) = n.content { Label(e.words(talk.name), systemImage: e == .started ? "lock" : e == .ended || e == .unreadable ? "xmark.circle" : "eye.trianglebadge.exclamationmark").font(.footnote).foregroundStyle(e == .started ? Color.inkSoft : Color.coral).multilineTextAlignment(.center).padding(.vertical, 8).padding(.horizontal, 20) }
        else {
            HStack { if n.mine { Spacer(minLength: 54) }
                bubble(n).overlay(alignment: n.mine ? .bottomLeading : .bottomTrailing) { marks(n) }.padding(.bottom, n.myMark != nil || n.theirMark != nil ? 14 : 0)
                    .contentShape(.rect).onTapGesture { tap(n) }.gesture(Hold { hold(n) }).accessibilityAction(named: "React or take back") { hold(n) }
                if !n.mine { Spacer(minLength: 54) } }
        }
    }
    /// Tapping and holding live on the same view. A tap further inside would swallow the hold, and then a photo couldn't be taken back.
    private func tap(_ n: ChatNote) { switch n.content { case .record(let r): record(r); case .media(let m) where m.kind != .voice && !n.mine && (m.key != nil || m.local != nil): open(n, m); default: break } }
    @ViewBuilder private func marks(_ n: ChatNote) -> some View { let m = [n.theirMark, n.myMark].compactMap { $0 }; if !m.isEmpty { Text(m.joined()).font(.callout).padding(.horizontal, 7).padding(.vertical, 3).background(Color.paper, in: .capsule).overlay { Capsule().stroke(Color.ink.opacity(0.12)) }.offset(x: n.mine ? -10 : 10, y: 15).transition(.scale).accessibilityLabel("Reactions \(m.joined(separator: " "))") } }
    @ViewBuilder private func bubble(_ n: ChatNote) -> some View {
        switch n.content {
        case .text(let s): let big = s.count <= 3 && s.unicodeScalars.allSatisfy { $0.properties.isEmojiPresentation || $0.value == 0xFE0F || $0.value == 0x200D || $0.properties.isEmojiModifier || $0.value == 0x2764 }
            if big { Text(s).font(.system(size: 52)) } else { Text(s).padding(.horizontal, 15).padding(.vertical, 10).foregroundStyle(n.mine ? .white : Color.ink).background { NotePaper(mine: n.mine) } }
        case .sticker(let name, let image): StickerView(name: name, image: image)
        case .gone(let mine): Label(mine ? talk.deletes.isEmpty && talk.outbox.isEmpty ? "You took this back" : "Taking this back" : "\(talk.name) took this back", systemImage: "arrow.uturn.backward").font(.subheadline.italic()).foregroundStyle(Color.inkSoft).padding(.horizontal, 15).padding(.vertical, 10).overlay { RoundedRectangle(cornerRadius: 16).stroke(Color.ink.opacity(0.16), style: .init(lineWidth: 1, dash: [4, 4])) }
        case .record(let r): HStack(spacing: 12) { Image(systemName: r.kind.symbol).font(.title3).foregroundStyle(n.mine ? .white : Color.coral).frame(width: 30); VStack(alignment: .leading, spacing: 2) { Text(r.title.isEmpty ? r.kind.title : r.title).font(.headline); Text("Tap to look").font(.caption).opacity(0.75) } }.padding(14).padding(.trailing, 12).foregroundStyle(n.mine ? .white : Color.ink).background { NotePaper(mine: n.mine) }.accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityAction { record(r) }
        case .media(let m): if m.kind == .voice { VoiceNote(note: n, media: m, playing: playing == n.id, part: part) { open(n, m) } } else { MediaNote(note: n, media: m) { open(n, m) } }
        case .event: EmptyView()
        }
    }
}
/// A finger that stays for 0.3 seconds. SwiftUI's own gesture needed more than twice that next to a tap inside a scrolling list.
private struct Hold: UIGestureRecognizerRepresentable {
    let act: () -> Void
    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer { let r = UILongPressGestureRecognizer(); r.minimumPressDuration = 0.3; return r }
    func handleUIGestureRecognizerAction(_ r: UILongPressGestureRecognizer, context: Context) { if r.state == .began { act() } }
}
struct NotePaper: View { let mine: Bool
    var body: some View { ZStack { FoldedSheet(fold: 11, radius: 17).fill(mine ? Color.coralFill : Color.sheet); FoldFlap(fold: 11).fill(mine ? Color.black.opacity(0.28) : Color.ink.opacity(0.14)) }.scaleEffect(x: mine ? 1 : -1).shadow(color: .black.opacity(mine ? 0 : 0.05), radius: 5, y: 2) }
}

private struct MediaNote: View {
    @Environment(ChatCenter.self) private var center
    let note: ChatNote, media: ChatMedia, open: () -> Void
    @State private var shown: CGImage?
    private var ready: Bool { media.key != nil || media.local != nil }
    private var ratio: CGFloat { min(1.6, max(0.62, CGFloat(media.width ?? 3) / CGFloat(max(1, media.height ?? 4)))) }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                if let shown { Image(decorative: shown, scale: 1).resizable().scaledToFill() } else { LinearGradient(colors: [Color.tint(4).front, Color.tint(3).back], startPoint: .topLeading, endPoint: .bottomTrailing).opacity(ready ? 1 : 0.3) }
                if note.mine { if media.kind == .video { Image(systemName: "play.fill").font(.title).foregroundStyle(.white).shadow(radius: 4) } }
                else if ready, shown == nil { VStack(spacing: 8) { Image(systemName: media.kind == .video ? "play.fill" : "lock.fill").font(.title2); Text("Tap to open").font(.headline) }.foregroundStyle(.white) }
                else if !ready { VStack(spacing: 8) { Image(systemName: "checkmark").font(.title3); Text("Opened").font(.headline) }.foregroundStyle(Color.inkSoft) }
                else if media.kind == .video { Image(systemName: "play.fill").font(.title).foregroundStyle(.white).shadow(radius: 4) }
            }.frame(width: 220, height: note.mine || ready ? 220 / ratio : 96).clipped()
            VStack(alignment: .leading, spacing: 4) { if !media.caption.isEmpty { Text(media.caption) }; Label(media.rule.title, systemImage: media.rule.icon).font(.caption).opacity(0.8) }.padding(.horizontal, 12).padding(.vertical, 9).frame(width: 220, alignment: .leading).foregroundStyle(note.mine ? .white : Color.ink).background(note.mine ? Color.coralFill : Color.sheet)
        }.clipShape(FoldedSheet(fold: 24, radius: 18)).overlay { FoldFlap(fold: 24).fill(Color.black.opacity(0.3)) }
        .accessibilityElement(children: .combine).accessibilityLabel("\(media.kind.title), \(media.rule.title). \(note.mine ? "" : ready ? "Tap to open" : "Opened")").accessibilityAddTraits(note.mine || !ready ? [] : .isButton)
        .task(id: media.local) {
            if let p = media.preview { shown = await MediaTools.work { MediaTools.downsample(p, max: 260) } }
            else if media.kind == .photo, let l = media.local { let f = center.files; shown = await MediaTools.work { (try? f.kept(l)).flatMap { MediaTools.downsample($0, max: 700) } } } else { shown = nil }
        }
    }
}
private struct VoiceNote: View {
    let note: ChatNote, media: ChatMedia, playing: Bool, part: Double, tap: () -> Void
    private var ready: Bool { !note.mine && (media.key != nil || media.local != nil) }
    var body: some View {
        HStack(spacing: 12) {
            Button(action: tap) { Image(systemName: playing ? "stop.fill" : ready ? "play.fill" : note.mine ? "waveform" : "checkmark").font(.title3).frame(width: 40, height: 40).background((note.mine ? Color.white : Color.coral).opacity(0.18), in: .circle) }.buttonStyle(.plain).disabled(!ready).accessibilityLabel(playing ? "Stop" : "Play voice message")
            VStack(alignment: .leading, spacing: 5) { WaveLine(wave: media.wave ?? [], part: playing ? part : 0).frame(width: 132, height: 26); HStack { Text(Duration.seconds(media.duration ?? 0).formatted(.time(pattern: .minuteSecond))).monospacedDigit(); if !media.rule.isKept { Label(media.rule.title, systemImage: media.rule.icon) } }.font(.caption2).opacity(0.8) }
        }.padding(11).padding(.trailing, 10).foregroundStyle(note.mine ? .white : Color.ink).background { NotePaper(mine: note.mine) }
    }
}
struct WaveLine: View { let wave: [UInt8], part: Double
    var body: some View { Canvas { c, z in let n = max(1, wave.count), w = z.width / CGFloat(n); for (i, v) in wave.enumerated() { let h = max(3, z.height * CGFloat(v) / 100), r = CGRect(x: CGFloat(i) * w, y: (z.height - h) / 2, width: max(1.5, w * 0.6), height: h); var p = c; p.opacity = Double(i) / Double(n) < part ? 1 : 0.5; p.fill(Path(roundedRect: r, cornerRadius: 1.5), with: .foreground) } }.accessibilityHidden(true) }
}
private struct VoiceBar: View {
    let voice: VoiceRecorder, send: ((data: Data, seconds: Double, wave: [UInt8])) -> Void
    var body: some View {
        HStack(spacing: 14) {
            Button { voice.drop() } label: { Image(systemName: "trash").font(.title3).frame(width: 44, height: 44) }.accessibilityLabel("Throw away")
            WaveLine(wave: Array(voice.levels.suffix(44)), part: 1).frame(height: 34).foregroundStyle(Color.coral)
            Text("\(Int(voice.time)) of 60").font(.subheadline).monospacedDigit().foregroundStyle(voice.time > 50 ? Color.coral : Color.inkSoft)
            if voice.on { Button { voice.stop() } label: { Image(systemName: "stop.fill").font(.title3).foregroundStyle(.white).frame(width: 44, height: 44).background(Color.coralFill, in: .circle) }.accessibilityLabel("Stop recording") }
            else if let m = voice.made { Button { send(m) } label: { Image(systemName: "arrow.up").font(.title3.bold()).foregroundStyle(.white).frame(width: 44, height: 44).background(Color.coralFill, in: .circle) }.accessibilityLabel("Choose how it’s sent") }
        }.padding(.horizontal, 12).padding(.vertical, 8)
    }
}
private struct MarkBar: View {
    let note: ChatNote, close: () -> Void, mark: (ChatNote, String?) -> Void, back: (ChatNote) -> Void
    @State private var other = ""
    @FocusState private var picking: Bool
    var body: some View {
        VStack(spacing: 12) {
            if !isGone { HStack(spacing: 4) { ForEach(["❤️", "😂", "😮", "😢", "🔥", "👍"], id: \.self) { e in Button { mark(note, note.myMark == e ? nil : e) } label: { Text(e).font(.system(size: 30)).frame(maxWidth: .infinity, minHeight: 48).background(note.myMark == e ? Color.coral.opacity(0.22) : .clear, in: .circle) }.accessibilityLabel("React with \(e)") }
                TextField("", text: $other, prompt: Text("Aa")).multilineTextAlignment(.center).frame(width: 44, height: 44).background(Color.ink.opacity(0.07), in: .circle).focused($picking).onChange(of: other) { if let c = other.last, c.unicodeScalars.contains(where: { $0.properties.isEmoji && $0.value > 255 }) { mark(note, String(c)) } else { other = "" } }.accessibilityLabel("Another emoji") } }
            HStack { if note.mine, !isGone { Button("Take back", systemImage: "arrow.uturn.backward", role: .destructive) { back(note) }.frame(maxWidth: .infinity, minHeight: 44) }; Button("Cancel") { close() }.frame(maxWidth: .infinity, minHeight: 44) }.font(.headline)
        }.padding(14).background(Color.sheet, in: .rect(cornerRadius: 24)).padding(.horizontal, 10).padding(.bottom, 8).transition(.move(edge: .bottom).combined(with: .opacity))
    }
    private var isGone: Bool { if case .gone = note.content { true } else { false } }
}
