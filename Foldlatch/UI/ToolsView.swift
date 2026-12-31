import ImageIO
import PhotosUI
import SwiftUI

struct ToolsView: View {
    @State private var query = ""
    @Environment(\.colorScheme) private var scheme
    /// Everyday words people search with, so a tool turns up even when its name isn't what they think of.
    static let words: [String: String] = [
        "QR code": "scan barcode camera sticker parking menu", "Link": "url website address phishing fake", "Message": "sms text email whatsapp scam fraud bank",
        "Password": "strength leak breach pwned hacked", "Edit a photo": "crop blur hide face filter rotate redact markup", "Collage": "grid layout combine",
        "Clip": "slideshow movie reel music", "PDF": "sign signature merge join split crop lock password document scan word excel powerpoint office convert redact black out form",
        "Video": "trim cut mute compress shrink captions subtitles speed slow motion blur hide faces crop", "Mark a copy": "watermark id passport licence license stamp",
        "Smaller copies": "compress shrink resize reduce size convert format jpeg heic storage space", "Photo details": "location gps metadata exif date camera strip",
        "Is it really you?": "deepfake voice clone call family safe word", "Private browser": "web incognito tracker download save safari",
        "Who can get in": "share sharing access revoke links people", "Can you get back in?": "recovery key backup forgot test",
        "A call or message scared me": "scam help urgent police bank fraud", "Someone is threatening me": "blackmail sextortion threat nude images help",
    ]
    private func shows(_ t: String, _ s: String) -> Bool { Self.matches(query, t, s) }
    /// Every word typed must appear in the name, the line under it, or its everyday words. Case and accents don't matter.
    static func matches(_ query: String, _ t: String, _ s: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces); guard !q.isEmpty else { return true }
        let hay = "\(t) \(s) \(words[t] ?? "")"
        return q.split(separator: " ").allSatisfy { hay.localizedStandardContains($0) }
    }
    private var anything: Bool { query.trimmingCharacters(in: .whitespaces).isEmpty || Self.all.contains { shows($0.0, $0.1) } }
    static let all: [(String, String)] = [("QR code", "What it does before it opens"), ("Link", "Where it really goes"), ("Message", "Signs of a scam"), ("Password", "Strength and known leaks"), ("Edit a photo", "Nothing leaves your phone"), ("Collage", "2 to 10 photos on one sheet"), ("Clip", "Photos and videos in motion"), ("PDF", "Sign, join, split, crop, lock"), ("Video", "Trim, mute, make smaller"), ("Mark a copy", "Say what an ID copy is for"), ("Smaller copies", "Compress, resize, change format"), ("Photo details", "What it gives away"), ("Is it really you?", "Catch a copied voice on a call"), ("Private browser", "Blocks trackers, keeps nothing"), ("Who can get in", "Review people and links"), ("Can you get back in?", "Test your recovery key"), ("A call or message scared me", "What to do right now"), ("Someone is threatening me", "Blackmail and private pictures")]
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                if !anything { ContentUnavailableView.search(text: query).padding(.top, 40) }
                if query.isEmpty { NavigationLink { GuideView() } label: {
                    HStack(spacing: 16) { FoldMark(size: 54).accessibilityHidden(true); VStack(alignment: .leading, spacing: 4) { Text("Guide").font(.display(.title2)); Text("See what everything does, with a short demo of each.").font(.subheadline).foregroundStyle(Color.inkSoft).multilineTextAlignment(.leading) }; Spacer(minLength: 0); Image(systemName: "chevron.right").foregroundStyle(Color.inkSoft) }
                        .padding(18).background(Color.sheet, in: FoldedSheet(fold: 24)).shadow(color: .black.opacity(0.07), radius: 10, y: 4)
                }.buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityIdentifier("guide") }
                if [("QR code", "What it does before it opens"), ("Link", "Where it really goes"), ("Message", "Signs of a scam"), ("Password", "Strength and known leaks")].contains(where: shows) { group("Check before you trust") {
                    tile("QR code", "What it does before it opens", "qrcode.viewfinder", 0) { CheckView(kind: .code) }
                    tile("Link", "Where it really goes", "link", 3) { CheckView(kind: .link) }
                    tile("Message", "Signs of a scam", "text.bubble", 4) { CheckView(kind: .message) }
                    tile("Password", "Strength and known leaks", "key", 1) { PasswordTool() }
                } }
                if [("Edit a photo", "Nothing leaves your phone"), ("Collage", "2 to 10 photos on one sheet"), ("Clip", "Photos and videos in motion"), ("PDF", "Sign, join, split, crop, lock"), ("Video", "Trim, mute, make smaller"), ("Mark a copy", "Say what an ID copy is for"), ("Smaller copies", "Compress, resize, change format")].contains(where: shows) { group("Private studio") {
                    tile("Edit a photo", "Nothing leaves your phone", "slider.horizontal.3", 0) { StudioPicker(collage: false) }
                    tile("Collage", "2 to 10 photos on one sheet", "rectangle.3.group", 2) { InPlus(perk: .collage) { StudioPicker(collage: true) } }
                    tile("Clip", "Photos and videos in motion", "movieclapper", 4) { Picks.clip }
                    tile("PDF", "Sign, join, split, crop, lock", "doc.richtext", 1) { Picks.pdf }
                    tile("Video", "Trim, mute, make smaller", "film", 0) { Picks.video }
                    tile("Mark a copy", "Say what an ID copy is for", "signature", 2) { Picks.mark }
                    tile("Smaller copies", "Compress, resize, change format", "arrow.down.right.and.arrow.up.left", 3) { InPlus(perk: .smaller) { VaultPicker(title: "Smaller copies", hint: "Choose photos to make smaller copies of.", range: 1...50, fits: { $0.kind == .photo }) { ShrinkView(items: $0) } } }
                } }
                if [("Photo details", "What it gives away"), ("Is it really you?", "Catch a copied voice on a call"), ("Private browser", "Blocks trackers, keeps nothing"), ("Who can get in", "Review people and links"), ("Can you get back in?", "Test your recovery key")].contains(where: shows) { group("Protect yourself") {
                    tile("Photo details", "What it gives away", "location.slash", 2) { PhotoPrivacyView() }
                    tile("Is it really you?", "Catch a copied voice on a call", "person.wave.2", 0) { PeopleView() }
                    tile("Private browser", "Blocks trackers, keeps nothing", "safari", 3) { BrowserView() }
                    tile("Who can get in", "Review people and links", "person.2.badge.gearshape", 4) { AccessView() }
                    tile("Can you get back in?", "Test your recovery key", "lifepreserver", 1) { RecoveryTestView() }
                } }
                if [("A call or message scared me", "What to do right now"), ("Someone is threatening me", "Blackmail and private pictures")].contains(where: shows) { group("Get help") {
                    tile("A call or message scared me", "What to do right now", "phone.down", 0) { HelpView(topic: .call) }
                    tile("Someone is threatening me", "Blackmail and private pictures", "hand.raised", 4) { HelpView(topic: .threat) }
                } }
            }.padding()
        }.foregroundStyle(Color.ink).paperBackground().navigationTitle("Tools")
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search tools, like “compress” or “sign”")
        .transaction(value: query) { $0.animation = nil } // results swap at once, never fading over each other
    }
    @Environment(\.dynamicTypeSize) private var size
    private func group(_ t: String, @ViewBuilder _ c: () -> some View) -> some View { VStack(alignment: .leading, spacing: 14) { Text(t).font(.display(.title2)).accessibilityAddTraits(.isHeader); LazyVGrid(columns: [GridItem(.adaptive(minimum: size.isAccessibilitySize ? 300 : 158), spacing: 14)], spacing: 14, content: c) } }
    @ViewBuilder private func tile(_ t: String, _ s: String, _ i: String, _ tint: Int, @ViewBuilder _ to: () -> some View) -> some View {
        if shows(t, s) { NavigationLink(destination: to) { VStack(alignment: .leading, spacing: 8) { Image(systemName: i).font(.title2).foregroundStyle(scheme == .dark ? Color.tint(tint).front : Color.tint(tint).back).frame(height: 30); Spacer(minLength: 6); Text(t).font(.headline).multilineTextAlignment(.leading); Text(s).font(.caption).foregroundStyle(Color.inkSoft).multilineTextAlignment(.leading).lineLimit(2, reservesSpace: true) }.padding(16).frame(maxWidth: .infinity, minHeight: 138, alignment: .topLeading)
            .background { ZStack { FoldedSheet(fold: 24).fill(Color.sheet); FoldFlap(fold: 24).fill(Color.tint(tint).front) }.shadow(color: .black.opacity(0.07), radius: 10, y: 4) } }.buttonStyle(.plain).accessibilityElement(children: .combine) }
    }
}

/// The verdict: one plain sentence, the reasons, and never the word "safe".
struct Verdict: View {
    let worst: Finding.Level?
    var body: some View {
        let (t, s, i, c): (String, String, String, Color) = switch worst { case .danger: ("Don’t open this", "It has a warning sign that honest ones don’t have.", "hand.raised.fill", .coral); case .caution: ("Check first", "Read the points below before you go on.", "exclamationmark.triangle.fill", .orange); default: ("No warning signs found", "That doesn’t prove it’s honest. Is it what you expected, from someone you know?", "eye", .inkSoft) }
        HStack(alignment: .top, spacing: 14) { Image(systemName: i).font(.title).foregroundStyle(c); VStack(alignment: .leading, spacing: 4) { Text(t).font(.display(.title2)); Text(s).font(.subheadline).foregroundStyle(Color.inkSoft) } }.padding(.vertical, 6).accessibilityElement(children: .combine).accessibilityIdentifier("verdict")
    }
}
struct FindingRow: View { let f: Finding; var body: some View { Label { Text(f.text) } icon: { Image(systemName: f.level == .danger ? "xmark.octagon.fill" : f.level == .caution ? "exclamationmark.triangle.fill" : "info.circle").foregroundStyle(f.level == .danger ? Color.coral : f.level == .caution ? .orange : .inkSoft) } } }

struct CheckView: View {
    enum Kind { case code, link, message }
    let kind: Kind
    @State private var text = ""
    @State private var result: CodeCheck?
    @State private var message: ([Finding], [URL])?
    @State private var second: ScamAdvisor.Opinion?
    /// The message as it was checked. A second opinion is only ever about this text.
    @State private var checked = ""
    @State private var asking = false
    @State private var trail: LinkCheck.Trail?
    @State private var following = false
    @State private var warn: URL?
    @State private var scanning = false
    @State private var photo: PhotosPickerItem?
    @State private var failure: Failure?
    var body: some View {
        PaperForm {
            Section {
                if kind == .code { Button("Scan with the camera", systemImage: "camera.viewfinder") { scanning = true }; PhotosPicker(selection: $photo, matching: .images) { Label("Choose a picture or screenshot", systemImage: "photo") } }
                else { TextField(kind == .link ? "Paste a link" : "Paste the message", text: $text, axis: .vertical).lineLimit(kind == .link ? 1...4 : 4...12).textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityIdentifier("check-text"); PasteButton(payloadType: String.self) { s in Task { @MainActor in text = s.first ?? ""; check() } }.buttonBorderShape(.capsule); Button("Check") { check() }.disabled(text.trimmingCharacters(in: .whitespaces).isEmpty) }
            } footer: { Text("Checked on this phone. Nothing is sent, opened or kept.") }
            if let r = result { code(r) }
            if let (f, links) = message {
                Section { Verdict(worst: max(f.map(\.level).max() ?? .note, links.flatMap { LinkCheck.findings($0) }.map(\.level).max() ?? .note)); ForEach(f) { FindingRow(f: $0) } }
                ForEach(links, id: \.self) { u in Section("Link in the message") { Text(LinkCheck.site(LinkCheck.shownLetters((u.host(percentEncoded: false) ?? "").lowercased()))).font(.system(.title3, design: .monospaced)); ForEach(LinkCheck.findings(u)) { FindingRow(f: $0) }; follow(u) } }
                if ScamAdvisor.available { secondOpinion(f.map(\.level).max()) }
                Section { Text("Not sure? Contact the person or company using a number you already have, not one in the message.") }
            }
        }.paperBackground().navigationTitle(kind == .code ? "Check a QR code" : kind == .link ? "Check a link" : "Check a message")
        .fullScreenCover(isPresented: $scanning) { ScanSheet(hint: "Point at the code. It won’t be opened.") { show(CodeCheck($0)); return true } }
        .onChange(of: photo) { _, p in guard let p else { return }; photo = nil; Task { await read(p) } }
        // Once checked, the results follow the text, so they never describe words that are no longer there.
        .onChange(of: text) { _, t in guard t != checked else { return }; if kind == .message, message != nil { t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? (message = nil) : check() } else if result != nil { result = nil } }
        .alert("This link may be meant only for you", isPresented: .init(get: { warn != nil }, set: { if !$0 { warn = nil } }), presenting: warn) { u in Button("Look anyway") { go(u) }; Button("Cancel", role: .cancel) {} } message: { _ in Text("Looking could use up a one-time link, or tell the sender that your address is in use.") }
        .failureAlert($failure)
    }
    /// The second opinion can add a warning, never take one away: with warnings above, "ordinary" is shown as nothing more found.
    @ViewBuilder private func secondOpinion(_ rules: Finding.Level?) -> some View {
        Section {
            if let o = second {
                let l = ScamAdvisor.level(o.verdict), calm = l == .note && (rules ?? .note) > .note
                Label(o.verdict == .likelyScam ? "Likely a scam" : o.verdict == .suspicious ? "Looks suspicious" : calm ? "Nothing more found" : "Looks ordinary", systemImage: l == .danger ? "hand.raised.fill" : l == .caution ? "exclamationmark.triangle.fill" : calm ? "minus.circle" : "checkmark.seal").font(.headline).foregroundStyle(l == .note ? Color.ink : .coral)
                ForEach(o.reasons, id: \.self) { FindingRow(f: .init(level: l, text: $0)) }
                if !o.advice.isEmpty { Text(o.advice) }
            } else {
                Button { ask() } label: { HStack { Label("Ask Apple Intelligence", systemImage: "apple.intelligence"); if asking { Spacer(); ProgressView() } } }.disabled(asking).accessibilityIdentifier("ask-ai")
            }
        } header: { Text("A second opinion") } footer: { Text("Uses Apple’s model on this phone, which reads many languages. The message isn’t sent anywhere. It can be wrong: the warnings above still count.") }
    }
    private func ask() {
        asking = true; let t = checked
        Task { defer { asking = false }; do { let o = try await ScamAdvisor.opinion(t); guard t == checked else { return }; withAnimation { second = o }; o.verdict == .looksOrdinary ? Haptic.tap() : Haptic.refuse() } catch { failure = .init("Apple Intelligence couldn’t look at this message. The checks above still apply.") } }
    }
    @ViewBuilder private func code(_ r: CodeCheck) -> some View {
        let after = (trail?.stops.first == r.url ? trail?.stops : nil)?.dropFirst().flatMap { LinkCheck.findings($0) }.map(\.level).max(), worst = max(r.worst ?? .note, after ?? .note)
        Section { Verdict(worst: worst); LabeledContent { Text(r.title) } label: { Label("What it is", systemImage: r.symbol) }; Text(r.does) }
        if !r.facts.isEmpty { Section("What’s in it") { ForEach(Array(r.facts.enumerated()), id: \.offset) { n, f in VStack(alignment: .leading, spacing: 3) { Text(f.0).font(.caption).foregroundStyle(Color.inkSoft); Text(f.1).font(f.0 == "Real site" ? .system(.title2, design: .monospaced, weight: .semibold) : .body).tracking(f.0 == "Real site" ? 1.5 : 0).textSelection(.enabled) } } } }
        if !r.findings.isEmpty { Section("Worth knowing") { ForEach(r.findings) { FindingRow(f: $0) } } }
        if let u = r.url { Section { follow(u) } footer: { Text("Looking contacts each site from your phone, without cookies or scripts. The sites see your internet address.") }; if worst != .danger { Section { NavigationLink("Open in the private browser") { BrowserView(start: u) } } } }
    }
    @ViewBuilder private func follow(_ u: URL) -> some View {
        if let t = trail, t.stops.first == u {
            ForEach(Array(t.stops.enumerated()), id: \.offset) { n, s in Label { VStack(alignment: .leading) { Text(LinkCheck.site((s.host() ?? s.scheme ?? "").lowercased())).font(.headline); Text(s.absoluteString.prefix(160)).font(.caption).foregroundStyle(Color.inkSoft) } } icon: { Image(systemName: n == t.stops.count - 1 ? "mappin.circle.fill" : "arrow.down") } }
            if let e = t.ended { Text(e) }; if let n = t.title { LabeledContent("The page calls itself", value: n) }
            if let last = t.stops.last, last != u { ForEach(LinkCheck.findings(last)) { FindingRow(f: $0) } }
        } else { Button { if LinkCheck.isPersonal(u) { warn = u } else { go(u) } } label: { HStack { Text("See where it leads"); if following { Spacer(); ProgressView() } } }.disabled(following) }
    }
    private func go(_ u: URL) { following = true; Task { defer { following = false }; do { let t = try await LinkCheck.follow(u); withAnimation { trail = t } } catch { failure = .init("Foldlatch couldn’t reach that site. It may be gone, or your connection may be off.") } } }
    private func show(_ r: CodeCheck) { withAnimation { result = r; trail = nil }; r.worst == .danger ? Haptic.refuse() : Haptic.tap() }
    private func check() { if kind == .message { let l = MessageCheck.links(text); withAnimation { message = (MessageCheck.findings(text), l); trail = nil; second = nil; checked = text } } else { checked = text; show(CodeCheck(text)) } }
    private func read(_ p: PhotosPickerItem) async {
        guard let d = try? await p.loadTransferable(type: Data.self) else { failure = .init("That picture couldn’t be read."); return }
        let found = await MediaTools.work { () -> [String] in guard let i = MediaTools.downsample(d, max: 2400) else { return [] }; return (CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])?.features(in: CIImage(cgImage: i)) ?? []).compactMap { ($0 as? CIQRCodeFeature)?.messageString } }
        if let f = found.first { show(CodeCheck(f)) } else { failure = .init("There’s no QR code in that picture.") }
    }
}

struct PasswordTool: View {
    @State private var password = ""
    @State private var shown = false
    @State private var leaked: Bool?
    @State private var busy = false
    @State private var failure: Failure?
    var body: some View {
        PaperForm {
            Section { HStack { Group { if shown { TextField("A password", text: $password) } else { SecureField("A password", text: $password) } }.textInputAutocapitalization(.never).autocorrectionDisabled().textContentType(.oneTimeCode); Button(shown ? "Hide" : "Show", systemImage: shown ? "eye.slash" : "eye") { shown.toggle() }.labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44) }; if !password.isEmpty { StrengthBar(password: password) } } footer: { Text("Worked out on this phone and never saved.") }
            Section { Button(busy ? "Checking…" : "Look for it in known leaks") { busy = true; let p = password; Task { defer { busy = false }; do { leaked = try await LeakCheck.isLeaked(p) } catch { failure = .init(error) } } }.disabled(password.isEmpty || busy); if let l = leaked { FindingRow(f: .init(level: l ? .danger : .note, text: l ? "This password is in a known leak. Change it everywhere you use it." : "It isn’t in the leaks this service knows about.")) } } footer: { Text("Asks Have I Been Pwned. Only the first 5 characters of a scrambled form are sent, which many passwords share.") }
        }.paperBackground().navigationTitle("Check a password").onChange(of: password) { leaked = nil }.failureAlert($failure)
    }
}

/// What a picture quietly tells whoever gets it.
enum PhotoDetails {
    static func read(_ d: Data) -> [(String, String)] {
        guard let s = CGImageSourceCreateWithData(d as CFData, nil), let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any] else { return [] }
        let gps = p[kCGImagePropertyGPSDictionary] as? [CFString: Any], tiff = p[kCGImagePropertyTIFFDictionary] as? [CFString: Any], exif = p[kCGImagePropertyExifDictionary] as? [CFString: Any], iptc = p[kCGImagePropertyIPTCDictionary] as? [CFString: Any]; var o: [(String, String)] = []
        if let a = gps?[kCGImagePropertyGPSLatitude] as? Double, let b = gps?[kCGImagePropertyGPSLongitude] as? Double { o.append(("Exact place", String(format: "%.5f° %@, %.5f° %@", a, gps?[kCGImagePropertyGPSLatitudeRef] as? String ?? "", b, gps?[kCGImagePropertyGPSLongitudeRef] as? String ?? ""))) }
        if let t = (exif?[kCGImagePropertyExifDateTimeOriginal] ?? tiff?[kCGImagePropertyTIFFDateTime]) as? String { o.append(("When it was taken", t)) }
        let cam = [tiff?[kCGImagePropertyTIFFMake], tiff?[kCGImagePropertyTIFFModel]].compactMap { $0 as? String }.joined(separator: " "); if !cam.isEmpty { o.append(("Camera", cam)) }
        for (n, v) in [("Artist", tiff?[kCGImagePropertyTIFFArtist]), ("Edited with", tiff?[kCGImagePropertyTIFFSoftware]), ("Camera serial number", exif?[kCGImagePropertyExifBodySerialNumber]), ("Owner", exif?[kCGImagePropertyExifCameraOwnerName]), ("Caption", iptc?[kCGImagePropertyIPTCCaptionAbstract])] { if let t = v as? String, !t.isEmpty { o.append((n, t.plain(200))) } }
        return o
    }
    /// Draws the picture afresh, so nothing that isn't a pixel comes along.
    static func clean(_ d: Data) -> Data? { MediaTools.downsample(d, max: 12_000).flatMap { MediaTools.encode($0, quality: 0.95) } }
}
struct PhotoPrivacyView: View {
    @State private var item: PhotosPickerItem?
    @State private var data: Data?
    @State private var details: [(String, String)] = []
    @State private var clues: [MediaTools.Clue] = []
    @State private var sharing: [URL]?
    @State private var busy = false
    @State private var failure: Failure?
    var body: some View {
        PaperForm {
            Section { PhotosPicker(selection: $item, matching: .images) { Label("Choose a photo", systemImage: "photo") } } footer: { Text("Photos often carry the exact place and time they were taken. Some apps remove this when you share, and many don’t.") }
            if data != nil {
                Section("Hidden in this photo") { if details.isEmpty { Text("No place, date or camera details.") } else { ForEach(Array(details.enumerated()), id: \.offset) { LabeledContent($0.element.0, value: $0.element.1) } } }
                Section { if clues.isEmpty { Text("No signs, number plates or landmarks stood out.") } else { ForEach(clues, id: \.self) { c in Label { VStack(alignment: .leading, spacing: 2) { Text(c.text); Text(Self.name(c.kind)).font(.caption).foregroundStyle(Color.inkSoft) } } icon: { Image(systemName: Self.icon(c.kind)).foregroundStyle(Color.coral) } } } } header: { Text("In view, and could show where this is") } footer: { Text("AI can often guess a place from what’s in the picture. Crop these out, or cover them with Hide in the photo editor. This check can miss things.") }
                Section { Button(busy ? "Cleaning…" : "Share a clean copy") { share() }.disabled(busy) } footer: { Text("The copy has the picture and nothing else. What’s in view, such as a street sign or a badge, still shows.") }
            }
        }.paperBackground().navigationTitle("Photo details").failureAlert($failure)
        .onChange(of: item) { _, i in guard let i else { return }; item = nil; Task { guard let d = try? await i.loadTransferable(type: Data.self) else { failure = .init("That picture couldn’t be read."); return }; let r = await MediaTools.work { (PhotoDetails.read(d), MediaTools.downsample(d, max: 2400).map(MediaTools.clues) ?? []) }; details = r.0; clues = r.1; data = d } }
        .sheet(isPresented: .init(get: { sharing != nil }, set: { if !$0 { done() } })) { ShareSheet(urls: sharing ?? []) { done() } }
    }
    private static func name(_ k: MediaTools.Clue.Kind) -> String { switch k { case .street: "May be a street name"; case .plate: "May be a number plate"; case .sign: "Readable writing"; case .scene: "In the background" } }
    private static func icon(_ k: MediaTools.Clue.Kind) -> String { switch k { case .street: "signpost.right"; case .plate: "car"; case .sign: "textformat"; case .scene: "mountain.2" } }
    private func done() { sharing?.forEach { try? FileManager.default.removeItem(at: $0) }; sharing = nil }
    private func share() {
        guard let d = data else { return }; busy = true
        Task { defer { busy = false }; do { guard let c = await MediaTools.work({ PhotoDetails.clean(d) }) else { throw VaultError.unsupported }; let heic = c.dropFirst(4).prefix(4) == Data("ftyp".utf8); sharing = [try TemporaryCopy.write(c, "Photo.\(heic ? "heic" : "jpg")")] } catch { failure = .init(error) } }
    }
}

struct AccessView: View {
    @Environment(VaultStore.self) private var store
    @Environment(AppModel.self) private var model
    var body: some View {
        let x = store.index, live = (x.links ?? []).filter { $0.expires > .now }, unchecked = x.contacts.filter { c in !(x.verified ?? []).contains(c.id) }
        PaperForm {
            Section { Text("If someone may be watching you, think before removing them. They may notice, and it can make things worse. Get advice first, from a device they can’t reach.").font(.subheadline) }
            Section("Ways into this vault") {
                LabeledContent("PIN", value: "On"); LabeledContent(Biometrics.name, value: (store.session.isPrimary ? model.prefs.biometrics : x.shown?["face"] ?? model.prefs.biometrics) ? "On" : "Off")
                NavigationLink { Slowed { NewRecoveryView() } } label: { LabeledContent("Recovery key", value: "Anyone holding it") }
                NavigationLink { AutoFillView() } label: { LabeledContent("Passwords in other apps", value: (store.session.isPrimary ? x.autofill != nil : x.shown?["autofill"] ?? false) ? "On" : "Off") }
            }
            Section { NavigationLink { SharedVaultsView() } label: { LabeledContent("Shared vaults", value: "\(x.shared?.count ?? 0)") }; NavigationLink { LinksView() } label: { LabeledContent("Links still open", value: "\(live.count)") }; NavigationLink { SharingView() } label: { LabeledContent("People", value: unchecked.isEmpty ? "\(x.contacts.count)" : "\(x.contacts.count), \(unchecked.count) not checked in person") } } header: { Text("What others can reach") } footer: { Text("Removing someone stops what comes next. It can’t take back what they already saved.") }
            Section { NavigationLink("Break-in log") { BreakInView() }; NavigationLink("Change PIN") { Slowed { ChangePINView() } } }
        }.paperBackground().navigationTitle("Who can get in")
    }
}

struct RecoveryTestView: View {
    @Environment(AppModel.self) private var model
    @Environment(VaultStore.self) private var store
    @State private var key = ""
    @State private var second = ""
    @State private var busy = false
    @State private var works = false
    @State private var failure: Failure?
    var body: some View {
        PaperForm {
            Section { TextField("Recovery key, or your first sheet", text: $key, axis: .vertical).textInputAutocapitalization(.characters).autocorrectionDisabled(); TextField("Second sheet, if you split it", text: $second, axis: .vertical).textInputAutocapitalization(.characters).autocorrectionDisabled(); Button(busy ? "Testing…" : "Test it") { test() }.disabled(key.isEmpty || busy) } footer: { Text(works ? "It works. Put it back where you keep it." : "Find where you keep it and type it in. Nothing changes. This is the only way back in if you forget your PIN.") }
            Section { LabeledContent("Last tested", value: store.index.recoveryChecked?.formatted(date: .abbreviated, time: .omitted) ?? "Never"); LabeledContent("Last backup", value: store.index.lastBackup?.formatted(date: .abbreviated, time: .omitted) ?? "Never"); NavigationLink("Backup and space") { BackupView() } } footer: { Text("Once a year is a good habit. A key without a backup can’t bring back a lost phone’s contents.") }
        }.paperBackground().navigationTitle("Can you get back in?").navigationBarTitleDisplayMode(.inline).modifier(CallNotice()).failureAlert($failure)
    }
    private func test() {
        busy = true; let k = key, s = second.trimmingCharacters(in: .whitespacesAndNewlines), m = model.manager, id = store.session.vaultID, main = store.session.isPrimary
        Task { defer { busy = false; key = ""; second = "" }
            do {
                // A decoy knows only the key it made. Any other looks wrong there, just as a mistyped one would here.
                let made = store.index.keyMade
                let ok = try await Task.detached { let r = try s.isEmpty ? RecoveryKey(text: k) : RecoverySheets.combine(k, s), opens = try? m.unlock(recovery: r).vaultID == id; return main ? opens == true : r.digest == made }.value
                guard ok else { throw VaultError.wrongRecoveryKey }; try store.update { $0.recoveryChecked = .now }
                // A key proven here is the one that can rescue an album whose PIN is forgotten, so its public half is kept.
                if let r = try? s.isEmpty ? RecoveryKey(text: k) : RecoverySheets.combine(k, s) { try? store.setUpTravel(r, manager: m) }
                works = true; Haptic.unfold()
            } catch { works = false; failure = .init(error) } }
    }
}

struct HelpView: View {
    enum Topic { case call, threat }
    let topic: Topic
    @Environment(\.openURL) private var openURL
    @State private var leaving: URL?
    var body: some View {
        ScrollView { VStack(spacing: 14) {
            if topic == .call {
                card("Stop and hang up", "It isn’t rude. Real banks, companies and police expect it. A scammer will push you to stay on the line.")
                card("Call back on a number you know", "Use the one on your card or a past bill, not one they gave you. Use another phone, or wait a few minutes first.")
                card("If you gave a code, password or card number", "Call your bank now and ask them to block it. Change that password, starting with your email account. Then check who is signed in to your accounts.")
                card("If you installed an app they asked for", "Delete it, turn the phone off and on, and use another device to change your passwords.")
                card("Agree a family word", "A copied voice can sound exactly like someone you love. Choose a word only your family knows, never share it online, and ask for it when a call for help or money sounds urgent.")
            } else {
                card("It isn’t your fault", "This happens to a great many people. You can get help without being judged.")
                card("Don’t pay", "Paying rarely stops it. It usually brings more demands.")
                card("Keep the evidence", "Don’t delete the messages. Take screenshots showing names, dates and amounts, and import them here if that’s safe for you. Then block the person.")
                card("Report it", "Report the account on the app they used, and tell the police. If you’re under 18, tell an adult you trust.")
                link("StopNCII.org", "For adults. Helps stop private pictures spreading on many big sites. The pictures stay on your device.", "https://stopncii.org")
                link("Take It Down", "For pictures taken when you were under 18. Free, and you don’t give your name.", "https://takeitdown.ncmec.org")
            }
        }.padding() }.foregroundStyle(Color.ink).paperBackground().navigationTitle(topic == .call ? "Scam calls" : "Threats").navigationBarTitleDisplayMode(.inline)
        .alert("This opens your web browser", isPresented: .init(get: { leaving != nil }, set: { if !$0 { leaving = nil } }), presenting: leaving) { u in Button("Open") { openURL(u) }; Button("Cancel", role: .cancel) {} } message: { _ in Text("The visit will be in its history, where someone with your phone could see it.") }
    }
    private func card(_ t: String, _ s: String) -> some View { SheetCard { VStack(alignment: .leading, spacing: 6) { Text(t).font(.display(.title3)); Text(s).foregroundStyle(Color.inkSoft) } } }
    private func link(_ t: String, _ s: String, _ u: String) -> some View { Button { leaving = URL(string: u) } label: { SheetCard { VStack(alignment: .leading, spacing: 6) { Label(t, systemImage: "arrow.up.right.square").font(.headline).foregroundStyle(Color.coral); Text(s).multilineTextAlignment(.leading).foregroundStyle(Color.inkSoft) } } }.buttonStyle(.plain) }
}
