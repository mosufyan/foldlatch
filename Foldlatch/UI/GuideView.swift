import SwiftUI

/// One thing Foldlatch can do: why it's worth having, how to do it, and a drawn demonstration.
/// The Guide is the same in every vault, and remembers nothing about what was read.
struct Feature: Identifiable, Hashable {
    enum Go: Hashable { case tab(String), checkup, activity, mark, people, qr, link, message, password, edit, collage, clip, pdf, smaller, video, details, browser, access, recovery, call, threat, autofill, codes, cards, cover, slow, decoy, erase, attempts, disguise, shared, backup, siri, passkeys, travel, expiring, trusted, health }
    let id: String, title: String, icon: String, tint: Int, why: String, steps: [String], go: Go
    var note: String?

    static let groups: [(String, [Feature])] = [
        ("Keep things private", [
            .init(id: "add", title: "Add photos and papers", icon: "plus.rectangle.on.folder", tint: 0, why: "Move private things out of Photos, where anyone holding your unlocked phone can see them.", steps: ["In Library, tap Add and choose Photos and videos, Files or Scan papers.", "Pick what you want. Each file is encrypted with its own key.", "Foldlatch checks the copies, then offers to remove the originals."], go: .tab("library:add"), note: "Removed originals stay in Recently Deleted in Photos for up to 30 days. Delete them there too. Word, Excel and PowerPoint files open here as pages, without leaving Foldlatch."),
            .init(id: "camera", title: "Take it straight into the vault", icon: "camera", tint: 3, why: "The picture never appears in Photos, so there’s nothing to clean up later.", steps: ["In Library, tap the camera.", "Take a photo or film a video.", "It goes straight into your vault."], go: .tab("library:camera")),
            .init(id: "library", title: "Browse like Photos", icon: "square.grid.3x3", tint: 2, why: "Find any photo fast: newest at the bottom, sorted by the day it was taken.", steps: ["Pinch the grid to see more photos at once, or fewer and bigger.", "Tap Years or Months to jump through time. Touch and hold one to choose its cover.", "Tap Collections for albums, videos, screenshots, receipts and more."], go: .tab("library"), note: "Foldlatch sorts everything on your phone. Nothing is sent anywhere to do it."),
            .init(id: "map", title: "Your photos on a map", icon: "map", tint: 3, why: "See where your trips were: zoom from the whole globe down to the street.", steps: ["In Library, tap Collections, then Map.", "Pinch in: countries, states, cities and streets are named as you go.", "Tap a bubble to see the photos taken there."], go: .tab("library:map"), note: "The map comes from Apple, which learns only which areas are loaded, never your photos. Prefer a map that asks no one? Settings, then Map."),
            .init(id: "albums", title: "Albums with their own PIN", icon: "rectangle.stack.badge.person.crop", tint: 1, why: "Hand your phone to someone inside the vault, and the private album stays shut, its photos encrypted under its own PIN.", steps: ["In Library, tap Collections, then + by Albums, and choose a paper colour.", "Open Album options and tap Set a PIN.", "The album folds shut. Its photos, videos and files can’t be read until its PIN is entered."], go: .tab("library:collections"), note: "The album’s PIN encrypts what’s inside, so an open vault isn’t enough to read it. Names, dates, places and notes stay in the vault’s own encrypted list. Forgot the PIN? Open the album, tap Forgot the PIN? and type your recovery key. If both are lost, the menu on the locked album can only delete it. Touch and hold an album to choose its cover."),
            .init(id: "search", title: "Find anything", icon: "magnifyingglass", tint: 4, why: "Find a photo by what’s in it or by the words on it. Your phone works this out by itself.", steps: ["Open Search.", "Type what you remember, such as beach or receipt.", "Matching photos and papers appear as you type."], go: .tab("search"), note: "Need the words from a photo or a page? Open it, tap More, then Copy the words. They’re read on your phone and clear from the clipboard after a minute.")]),
        ("Passwords and cards", [
            .init(id: "passwords", title: "Fill in passwords", icon: "key", tint: 1, why: "A different strong password everywhere, and you don’t have to remember any of them.", steps: ["In Settings, open Passwords and codes and turn on Foldlatch.", "Tap a sign-in box in Safari or an app and choose Foldlatch.", "Show your face, and it fills in. New passwords can be saved as you sign up."], go: .autofill, note: "Deleted a login by mistake? In Records, open More, then Recently Deleted. It waits there for 30 days."),
            .init(id: "breach", title: "Breach alerts", icon: "exclamationmark.shield", tint: 0, why: "Hear when a site you use is breached, so you change that password before anyone tries it.", steps: ["In Records, open Password check and turn on Watch for breached sites.", "Once a day the public list of breached sites is compared with your logins, on this phone.", "A login whose site was breached since you last changed it is shown first. Open it and tap Change password on the site."], go: .health, note: "Nothing about you or your accounts is sent. Only the public list is downloaded. If you’ve already changed the password, the login has a button to say so."),
            .init(id: "codes", title: "Two-factor codes", icon: "123.rectangle", tint: 3, why: "A stolen password alone can’t get into your account.", steps: ["In Two-factor codes, tap Add and scan the site’s QR code.", "Foldlatch shows a new six-digit code every 30 seconds.", "Tap to copy it, or let Foldlatch fill it in."], go: .codes),
            .init(id: "passkeys", title: "Passkeys", icon: "person.badge.key", tint: 4, why: "Sign in with your face. There’s no password to guess, and a fake page gets nothing.", steps: ["When a site offers to make a passkey, choose Foldlatch.", "Next time, pick it and show your face to sign in.", "See them all in Records, under Passkeys."], go: .passkeys),
            .init(id: "expiring", title: "Expiring", icon: "calendar.badge.clock", tint: 3, why: "Never find out at the airport that your passport has run out.", steps: ["In Records, open Expiring and scan a passport, licence or card.", "The end date is read on your phone and saved with it.", "Turn on Remind me to hear 90, 30 and 7 days before."], go: .expiring, note: "Reminders say only that a date you saved is coming up, never what it is."),
            .init(id: "voice", title: "Voice notes", icon: "mic", tint: 1, why: "Record something private without it ever touching Voice Memos or the cloud.", steps: ["In Library, tap Add, then Voice note.", "Tap to record. Pause if you need to, then tap the square to stop. It’s sealed at once.", "Find it under Collections, in Voice Notes. What was said is written out on this phone, so Search finds it too."], go: .tab("library:voice"), note: "If this phone can’t understand your language by itself, the note is saved without words rather than sent away. If you leave the app while recording, what you’ve said so far is saved."),
            .init(id: "cards", title: "Cards and bank details", icon: "creditcard", tint: 0, why: "Keep card and account numbers ready without a photo of them in your gallery.", steps: ["In Cards and banking, tap Add and scan the card.", "Check the numbers. Foldlatch spots a mistyped digit.", "Numbers stay covered until you show them. To pay online, turn on Fill in cards in Settings, Passwords and codes."], go: .cards)]),
        ("Private studio", [
            .init(id: "edit", title: "Edit photos", icon: "slider.horizontal.3", tint: 0, why: "Professional tools without sending a private photo to another app.", steps: ["Open a photo and tap Edit.", "Change the light with the brightness graph as a guide, choose a look, crop, or tap Level to straighten the horizon.", "Save a copy, or replace the original. The old one waits in the trash."], go: .edit),
            .init(id: "hide", title: "Black out private details", icon: "eye.slash", tint: 4, why: "Send a photo of a letter or a screen without the parts nobody else should see.", steps: ["In the editor, choose Hide.", "Tap Find private details, or drag over anything yourself.", "Save. What’s under a box is erased from the copy."], go: .edit, note: "Look over the photo yourself too. Finding details automatically can miss some."),
            .init(id: "place", title: "Hide where a photo was taken", icon: "mappin.slash", tint: 2, why: "A street sign, a number plate or a famous building can give away where you were, even with the location removed.", steps: ["In the editor, choose Hide, then Find private details.", "Tap Signs and plates to black out street names, plates and shop names.", "Tap Blur the background to soften everything behind the people."], go: .edit, note: "It all happens on your phone. Saved copies never carry the location either."),
            .init(id: "collage", title: "Make a collage", icon: "rectangle.3.group", tint: 2, why: "Up to ten private photos on one sheet, ready for the person it’s for.", steps: ["Choose 2 to 10 photos.", "Pick a theme such as Polaroids or Scrapbook, or a grid on a colour or a soft copy of your photo.", "Add a few words and save it to your vault."], go: .collage),
            .init(id: "clip", title: "Make a clip or GIF", icon: "movieclapper", tint: 4, why: "Turn photos and videos into a short film without an online clip maker.", steps: ["Choose 2 to 20 photos and videos.", "Pick Story, or Moving collage. Trim, reorder and add your voice.", "Play it, then save it as a video or a GIF."], go: .clip),
            .init(id: "pdf", title: "Work with PDFs", icon: "doc.richtext", tint: 1, why: "Sign, join, split, crop and lock documents without uploading them to a website.", steps: ["Choose photos, PDFs, or Word, Excel and PowerPoint files. They become one document.", "Sign or fill it in, crop, turn, or type the words to black out. They’re removed for good, even from scanned pages.", "Save it whole, as pages, pictures or text. Hidden data such as the author and comments is removed, and you can add a password."], go: .pdf, note: "Pages you crop or black out are saved as pictures, so nothing is left behind. If a word to black out isn’t found, you’re told before anything is saved."),
            .init(id: "smaller", title: "Smaller copies", icon: "arrow.down.right.and.arrow.up.left", tint: 3, why: "Fit a photo under an upload limit, with no website involved.", steps: ["In Tools, open Smaller copies and choose photos.", "Pick a size limit, such as under 500 KB, or a longest side.", "Choose JPEG, HEIC or PNG. The originals stay as they are."], go: .smaller),
            .init(id: "mark", title: "Mark an ID copy", icon: "signature", tint: 2, why: "A copy of your passport sent for one reason shouldn’t be good for another.", steps: ["Choose a photo of the document, and say what it’s for, such as a rental application.", "Cover the ID number except its last 4 digits, and the face photo if they don’t need it.", "Save. The words, date and a reference code run right across the copy."], go: .mark, note: "It makes misuse harder, not impossible. Keep a note of which reference went to whom."),
            .init(id: "video", title: "Edit videos", icon: "film", tint: 3, why: "Send only the part that matters, looking its best, with nothing uploaded.", steps: ["Open a video and tap Edit. Drag the ends to keep the part you want.", "Crop any edge, change the speed, add a look, a title or captions made from what’s said, or hide every face.", "Save a copy. The place and camera details are left out."], go: .video)]),
        ("Share on your terms", [
            .init(id: "chat", title: "Private chat", icon: "bubble.left.and.bubble.right", tint: 4, why: "Talk to one person, and stay in charge of everything you send.", steps: ["In Chats, give your name once, then invite one person with a code or a link that works once.", "Compare the four words on both phones, so you know it’s really them.", "Choose how long each photo lasts, and touch and hold anything you sent to take it back."], go: .tab("chats"), note: "To end a chat or block someone, touch and hold their name in Chats. Screenshots come out empty, but a second phone can always photograph this one. An invitation works once: if it’s been used, tap Already used? Make a new one."),
            .init(id: "seal", title: "Send privately", icon: "lock.shield", tint: 0, why: "Only the person you choose can open it. Not us, and not the app that carries it.", steps: ["In Settings, open Private sharing and swap codes with the other person.", "Select what to send, then tap Share and Send privately.", "Send the sealed file any way you like. It opens only in their Foldlatch."], go: .tab("library:select"), note: "Compare safety numbers in person, so you know the code is really theirs. If something says where it was taken, the place is left out of the copy you send unless you turn on Include where it was taken."),
            .init(id: "link", title: "Share by link", icon: "link", tint: 3, why: "For someone without Foldlatch. A link alone isn’t enough to open it.", steps: ["Select what to send, then tap Share and Share by link.", "Enter their email address. A password is already suggested: send it a different way.", "They open the link, type the code we email them, then the password."], go: .tab("library:select"), note: "Passwords, cards and other records always need the password, and one that’s easy to guess is refused. Photos go without the place they were taken. Whoever opens it can still save it or photograph their screen."),
            .init(id: "shared", title: "Shared vaults", icon: "person.2", tint: 2, why: "One place for a family’s papers, passwords and photos.", steps: ["In Shared vaults, tap New shared vault and choose a folder you both can reach.", "Add people, and decide who can edit and who can only look.", "Everyone’s changes arrive sealed."], go: .shared, note: "Your own iPad counts too: share a vault with it, and both stay in step. Removing someone stops what comes next, not what they already saved. Photos go in without the place they were taken.")]),
        ("Check before you trust", [
            .init(id: "qr", title: "Check a QR code or link", icon: "qrcode.viewfinder", tint: 0, why: "See where it really goes before anything opens.", steps: ["Point the camera at a code, or paste a link.", "Foldlatch follows short links and looks for tricks.", "Read what it found, then decide."], go: .qr, note: "No warning signs doesn’t prove something is honest."),
            .init(id: "message", title: "Check a message", icon: "text.bubble", tint: 4, why: "Scam messages share the same signs. Here they’re pointed out.", steps: ["Copy the message and paste it here.", "It’s read on your phone and goes nowhere.", "See which warning signs it has, and what to do."], go: .message),
            .init(id: "people", title: "Is it really you?", icon: "person.wave.2", tint: 0, why: "A scammer can copy a voice. They can’t copy words that change every minute.", steps: ["Pair your phones while you’re together, by scanning a code.", "If a call worries you, open their name and ask for their three words.", "No match? Hang up, and call the number you already have."], go: .people),
            .init(id: "browser", title: "Private browser", icon: "safari", tint: 3, why: "Look something up and leave nothing on your phone.", steps: ["Open it from Tools and type an address or a search.", "Trackers, look-alike addresses and unencrypted pages are stopped.", "Save photos and videos by picture, then tap the flame to forget the visit."], go: .browser, note: "Websites still see your internet address, and your network can see which sites you visit. If a page offers a file or asks you something, it’s shown under the site’s name, and no file is saved unless you say yes."),
            .init(id: "player", title: "Watch in your language", icon: "captions.bubble", tint: 4, why: "Follow a video in Hindi or English without telling anyone what you’re watching.", steps: ["In the private browser, play a video and tap Video player.", "Tap Audio & Subtitles and choose a voice, subtitles or both. The voice takes the place of the original one, and the music stays.", "Drag along the video to look ahead. Close it, and nothing is kept."], go: .browser, note: "Your phone listens and translates by itself. The first time, it downloads the languages from Apple. On sites that stream, the page opens again once so the video can be heard. Singing goes quiet along with speech. Protected films and some sites can’t be translated, and a translation can get words wrong."),
            .init(id: "details", title: "Clean a photo", icon: "location.slash", tint: 2, why: "Photos can carry the place you live. Remove it before you share.", steps: ["Choose a photo.", "See the hidden place and date, and the signs in view that give a place away.", "Share a copy without them."], go: .details)]),
        ("When someone is close", [
            .init(id: "cover", title: "Turn the phone over", icon: "iphone.gen3.radiowaves.left.and.right", tint: 3, why: "One quick move, and it looks as if you were reading the news.", steps: ["In Settings, open Quick cover and turn it on.", "Choose what appears, such as a recipe or a page of yours.", "Turn the phone face down. The vault locks, and the page takes its place."], go: .cover),
            .init(id: "decoy", title: "Decoy vault", icon: "theatermasks", tint: 4, why: "If someone insists that you open the app, you have something harmless to show.", steps: ["In Settings, open Decoy vault and choose a second PIN.", "Put a few ordinary things in it.", "Type that PIN when you’re watched. The decoy opens."], go: .decoy, note: "It helps in person. An expert examining the phone’s storage could still tell."),
            .init(id: "travel", title: "Travel mode", icon: "airplane.departure", tint: 2, why: "Crossing a border? Leave chosen albums and passwords behind, so nothing on the phone can open them.", steps: ["In Settings, open Travel mode and set it up once with your recovery key.", "Choose the albums, and your passwords and records, to leave behind.", "Back home, type your recovery key to bring them all back."], go: .travel, note: "Only your recovery key brings them back, so keep it somewhere you can reach while away, and not on this phone. If you see Not sealed yet, tap Finish sealing before you go. You can’t make a new recovery key until everything is back."),
            .init(id: "erase", title: "Emergency erase", icon: "flame", tint: 1, why: "If you’re made to unlock the app, one PIN can make everything disappear for good.", steps: ["In Settings, open Emergency erase and choose an erase PIN.", "If you’re ever forced to open Foldlatch, type that PIN instead.", "Everything is erased, and the app looks newly installed."], go: .erase, note: "Nothing can bring it back, the recovery key included. Keep a backup somewhere safe."),
            .init(id: "attempts", title: "Break-in log", icon: "person.crop.rectangle.badge.xmark", tint: 0, why: "Know when somebody tried to guess your PIN.", steps: ["In Settings, open Break-in log and turn it on.", "A wrong PIN takes a photo with the front camera.", "When you next open the vault, tap See who tried."], go: .attempts),
            .init(id: "disguise", title: "Disguise", icon: "plus.forwardslash.minus", tint: 1, why: "Locked, Foldlatch looks like a calculator, notes or a stopwatch, and works like one. Its icon changes to match.", steps: ["In Settings, open Disguise and choose a cover.", "Opening Foldlatch now shows that app.", "Calculator: type your PIN and press equals. Notes: search for your PIN. Any cover: hold the top to see the PIN pad."], go: .disguise),
            .init(id: "slow", title: "Slow down big changes", icon: "hourglass", tint: 2, why: "A thief who saw your PIN can’t change everything in a minute.", steps: ["In Settings, open Slow down big changes and turn it on.", "Changing the PIN or recovery key now starts an hour’s wait.", "You can cancel it any time before the hour is up."], go: .slow)]),
        ("Never lose it", [
            .init(id: "checkup", title: "Security check-up", icon: "checkmark.seal", tint: 2, why: "See in one place what would make your vault safer, and fix each with a tap.", steps: ["In Settings, open Security check-up.", "Your score shows what’s done and what’s left.", "Tap anything in To do to fix it there and then."], go: .checkup),
            .init(id: "activity", title: "Activity", icon: "list.bullet.rectangle", tint: 4, why: "Know if someone screenshotted, shared or deleted something while the vault was open.", steps: ["In Settings, open Activity.", "Screenshots, recordings, shares, exports, deletions and PIN changes are listed by day.", "Turn on Only what’s worth a look to see just the warnings."], go: .activity, note: "It’s kept inside your encrypted vault. Openings aren’t listed, so a decoy vault looks just as normal."),
            .init(id: "recovery", title: "Your recovery key", icon: "lifepreserver", tint: 1, why: "It’s the only way back in if you forget your PIN. We can’t reset it.", steps: ["Write the key down or save its printable page when you make your vault.", "Keep it somewhere safe that isn’t this phone.", "Test it now and then, before you need it."], go: .recovery, note: "Making a new key ends emergency access for your trusted contact, so set it up again afterwards."),
            .init(id: "trusted", title: "Trusted contact", icon: "person.badge.shield.checkmark", tint: 3, why: "If something happens to you, someone you trust can still reach what you kept.", steps: ["In Chats, open a chat you’ve checked, tap their name, then Make them my trusted contact.", "Choose how long you have to refuse, and seal your recovery key for them.", "If they ask, you’re told. Unless you refuse in time, they get the key."], go: .trusted, note: "The key is sealed for them alone with post-quantum encryption. Our server can’t open it. If you add your email, the wait starts only once our warning to you is on its way. Blocking them, leaving the chat or making a new recovery key ends it."),
            .init(id: "backup", title: "Backups", icon: "externaldrive", tint: 3, why: "A lost phone doesn’t have to mean lost photos.", steps: ["In Settings, open Backup and space and choose a folder.", "Tap Back up now. Everything is sealed before it leaves the app.", "Test the backup, so you know it opens."], go: .backup, note: "After 30 days without a backup, a card in your Library reminds you. Tap Not now to hide it for another 30."),
            .init(id: "siri", title: "Siri and widgets", icon: "waveform", tint: 4, why: "Reach the vault’s camera or lock it in one step.", steps: ["Add a Foldlatch widget to your Home or Lock Screen, or a button to Control Centre.", "Tap it, or ask Siri: lock the vault, record a voice note, search, scan, or open your chats.", "Your phone and then your vault still have to be unlocked."], go: .siri),
            .init(id: "help", title: "Help with threats", icon: "hand.raised", tint: 0, why: "Calm steps for when someone frightens or blackmails you.", steps: ["In Tools, choose what happened.", "Read what to do now, and what not to do.", "Find people who can help, and keep the evidence safe."], go: .threat)])]
    static var all: [Feature] { groups.flatMap(\.1) }
}

private struct OpenTabKey: EnvironmentKey { static let defaultValue: @MainActor @Sendable (String) -> Void = { _ in } }
extension EnvironmentValues { var openTab: @MainActor @Sendable (String) -> Void { get { self[OpenTabKey.self] } set { self[OpenTabKey.self] = newValue } } }

struct GuideView: View {
    @State private var words = ""
    private var groups: [(String, [Feature])] {
        let w = words.trimmingCharacters(in: .whitespaces); guard !w.isEmpty else { return Feature.groups }
        return Feature.groups.map { ($0.0, $0.1.filter { f in ([f.title, f.why] + f.steps).contains { $0.localizedStandardContains(w) } }) }.filter { !$0.1.isEmpty }
    }
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 28) {
                ForEach(groups, id: \.0) { name, list in
                    VStack(alignment: .leading, spacing: 12) {
                        Text(name).font(.display(.title2)).accessibilityAddTraits(.isHeader)
                        VStack(spacing: 0) { ForEach(list) { f in
                            NavigationLink { FeaturePager(list: list, start: f) } label: { HStack(spacing: 14) { Image(systemName: f.icon).font(.title3).foregroundStyle(Color.tint(f.tint).back).frame(width: 34); VStack(alignment: .leading, spacing: 3) { Text(f.title).font(.headline); Text(f.why).font(.subheadline).foregroundStyle(Color.inkSoft).multilineTextAlignment(.leading) }; Spacer(minLength: 0); Image(systemName: "play.circle").font(.title3).foregroundStyle(Color.inkSoft).accessibilityHidden(true) }.padding(16).contentShape(.rect) }.buttonStyle(.plain).accessibilityIdentifier("guide-\(f.id)")
                            if f != list.last { Divider().padding(.leading, 64) }
                        } }.background(Color.sheet, in: .rect(cornerRadius: 18))
                    }
                }
                if groups.isEmpty { EmptyFold(title: "Nothing about that", message: "Try another word, such as photo, share or password.").frame(maxWidth: .infinity).padding(.top, 40) }
            }.padding().frame(maxWidth: 720).frame(maxWidth: .infinity)
        }.foregroundStyle(Color.ink).paperBackground().navigationTitle("Guide").searchable(text: $words, placement: .navigationBarDrawer(displayMode: .always), prompt: "What do you want to do?")
        // Try it can lead to a list of logins, and a login has to open from there too.
        .navigationDestination(for: PrivateRecord.self) { RecordView(id: $0.id) }
    }
}

/// Swipe left or right between the features of one group, like a set of short stories.
struct FeaturePager: View {
    @Environment(\.accessibilityReduceMotion) private var still
    let list: [Feature]
    @State private var current: Feature.ID
    @State private var playing = true
    init(list: [Feature], start: Feature) { self.list = list; _current = State(initialValue: start.id) }
    var body: some View {
        TabView(selection: $current) {
            ForEach(list) { f in FeatureView(f: f, playing: $playing, shown: current == f.id).tag(f.id) }
        }
        .tabViewStyle(.page(indexDisplayMode: .never)).background(Color.paper.ignoresSafeArea())
        .navigationTitle(list.first { $0.id == current }?.title ?? "").navigationBarTitleDisplayMode(.inline)
        .toolbar { if !still { Button(playing ? "Pause" : "Play", systemImage: playing ? "pause" : "play") { playing.toggle() } } }
    }
}

struct FeatureView: View {
    @Environment(\.openTab) private var openTab
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.colorScheme) private var scheme
    let f: Feature
    @Binding var playing: Bool
    /// The recording of the real app for this feature, when one ships with the app.
    private var film: URL? { GuideFilm.url(f.id, dark: scheme == .dark) }
    /// Only the page on screen plays, so neighbours waiting to the side stay still.
    var shown = true
    @State private var step = 0
    @State private var began = Date.now
    private static let beat = 2.8
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        #if DEBUG
        if TestSupport.filmDemo { filmed } else { page }
        #else
        page
        #endif
    }
    /// The demo alone, scaled to fill the screen, for recording the website's films.
    private var filmed: some View {
        GeometryReader { g in
            // The stage runs under the status bar and the home bar, so a dark scene is dark to the edges; what it shows stays between them.
            let s = g.size.width / 190, top = g.safeAreaInsets.top, bottom = g.safeAreaInsets.bottom, whole = g.size.height + top + bottom
            TimelineView(.animation) { t in
                let p = min(1, max(0, t.date.timeIntervalSince(began) / Self.beat))
                DemoStage(f: f, step: step, p: p, full: true, tall: whole / s, above: top / s, below: bottom / s).scaleEffect(s).frame(width: g.size.width, height: whole)
            }.ignoresSafeArea()
        }
        .background(Color.paper.ignoresSafeArea()).toolbar(.hidden, for: .navigationBar, .tabBar)
        .contentShape(.rect).onTapGesture { dismiss() }.accessibilityElement().accessibilityAddTraits(.isButton).accessibilityIdentifier("demo")
        .task(id: Beat(step: step, began: began, on: true)) { try? await Task.sleep(for: .seconds(Self.beat + 0.9)); if !Task.isCancelled { withAnimation(.snappy) { step = (step + 1) % f.steps.count }; began = .now } }
    }
    private var page: some View {
        GeometryReader { g in
            ScrollViewReader { reader in
                ScrollView {
                    VStack(spacing: 22) {
                        hero(g.size) { withAnimation(.snappy) { reader.scrollTo("details", anchor: .top) } }.frame(height: g.size.height)
                        details.id("details").padding(.horizontal, 20).padding(.bottom, 30).frame(maxWidth: 560)
                    }.frame(maxWidth: .infinity)
                }
                .scrollIndicators(.hidden)
            }
        }
        .foregroundStyle(Color.ink).paperBackground()
        .onChange(of: playing) { if playing { began = .now } }
        .onChange(of: shown) { if shown { step = 0; began = .now } }
        .task(id: Beat(step: step, began: began, on: playing && !still && shown && film == nil)) { guard playing, !still, shown, film == nil else { return }; try? await Task.sleep(for: .seconds(Self.beat + 0.9)); if !Task.isCancelled { withAnimation(.snappy) { step = (step + 1) % f.steps.count }; began = .now } }
    }
    /// The demo filling the screen, with a live caption and a way down to the steps.
    private func hero(_ box: CGSize, down scrollDown: @escaping () -> Void) -> some View {
        let room = box.height - (size.isAccessibilitySize ? 250 : 190)
        let k = max(1, min((box.width - 24) / 190, room / 268))
        return VStack(spacing: 0) {
            Group {
                if let film {
                    // The real app, recorded. It keeps the shape of a phone screen and fills the room there is.
                    let h = max(120, min(room + 40, (box.width - 48) * 1304 / 600)), w = h * 600 / 1304
                    FilmStage(url: film, playing: playing && shown && !still, steps: f.steps.count, marks: GuideFilm.marks(f.id, dark: scheme == .dark, steps: f.steps.count), step: $step)
                        .frame(width: w, height: h).background(Color.sheet).clipShape(.rect(cornerRadius: w * 0.12))
                        .overlay { RoundedRectangle(cornerRadius: w * 0.12).strokeBorder(Color.ink.opacity(0.14), lineWidth: 1) }
                        .shadow(color: .black.opacity(0.16), radius: 20, y: 10).padding(.top, 8)
                } else {
                    TimelineView(.animation(paused: still || !playing || !shown)) { t in
                        let p = still ? 1 : min(1, max(0, t.date.timeIntervalSince(began) / Self.beat))
                        DemoStage(f: f, step: step, p: p, full: true).clipShape(.rect(cornerRadius: 26)).scaleEffect(k).frame(width: 190 * k, height: 268 * k)
                            .shadow(color: .black.opacity(0.12), radius: 18, y: 8)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.rect).onTapGesture { if !still { playing.toggle(); Haptic.select() } }
            .accessibilityElement().accessibilityLabel("Demo: \(f.steps[step])").accessibilityHint(playing ? "Double-tap to pause" : "Double-tap to play").accessibilityAddTraits(.isButton).accessibilityIdentifier("demo")
            VStack(spacing: 12) {
                HStack(spacing: 6) { ForEach(f.steps.indices, id: \.self) { n in Capsule().fill(n == step ? Color.coral : Color.ink.opacity(0.18)).frame(width: n == step ? 22 : 7, height: 7) } }.accessibilityHidden(true)
                Text(f.steps[step]).font(.title3.weight(.medium)).multilineTextAlignment(.center).lineLimit(3).minimumScaleFactor(0.8).frame(maxWidth: 520).contentTransition(.opacity).id(step).transition(.opacity)
                    .accessibilityLabel("Step \(step + 1) of \(f.steps.count): \(f.steps[step])")
                Button { scrollDown() } label: { VStack(spacing: 2) { Text("How it works").font(.subheadline.weight(.semibold)); Image(systemName: "chevron.compact.down").font(.title3) }.foregroundStyle(Color.inkSoft).frame(minWidth: 44, minHeight: 44) }
                    .buttonStyle(.plain).accessibilityIdentifier("how-it-works")
            }.padding(.horizontal, 24).padding(.bottom, 18)
        }
        .background(Color.tint(f.tint).front.opacity(0.28).ignoresSafeArea())
    }
    private var details: some View {
        VStack(spacing: 22) {
            Text(f.why).font(.display(.title3)).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 4) { ForEach(Array(f.steps.enumerated()), id: \.offset) { n, s in
                Button { show(n) } label: { HStack(alignment: .firstTextBaseline, spacing: 14) { Text("\(n + 1)").font(.headline).monospacedDigit().foregroundStyle(step == n ? .white : Color.ink).frame(width: 30, height: 30).background(step == n ? Color.coralFill : Color.ink.opacity(0.08), in: .circle); Text(s).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true) }.padding(12).background(step == n ? Color.sheet : .clear, in: .rect(cornerRadius: 14)).contentShape(.rect) }
                    .buttonStyle(.plain).accessibilityAddTraits(step == n ? .isSelected : []).accessibilityIdentifier("step-\(n)")
            } }
            if let n = f.note { Label(n, systemImage: "info.circle").font(.footnote).foregroundStyle(Color.inkSoft).frame(maxWidth: .infinity, alignment: .leading) }
            if case .tab(let t) = f.go { Button("Try it") { openTab(t) }.buttonStyle(PrimaryButton()) } else { NavigationLink("Try it") { place }.buttonStyle(PrimaryButton()) }
        }
    }
    private struct Beat: Equatable { let step: Int, began: Date, on: Bool }
    private func show(_ n: Int) { withAnimation(.snappy) { step = n }; began = .now; Haptic.select() }
    @ViewBuilder private var place: some View {
        switch f.go {
        case .tab: EmptyView()
        case .checkup: CheckUpView()
        case .travel: TravelView()
        case .expiring: ExpiringView()
        case .trusted: TrustStatusView()
        case .health: HealthView()
        case .activity: ActivityView()
        case .qr: CheckView(kind: .code)
        case .link: CheckView(kind: .link)
        case .message: CheckView(kind: .message)
        case .password: PasswordTool()
        case .edit: StudioPicker(collage: false)
        case .collage: InPlus(perk: .collage) { StudioPicker(collage: true) }
        case .clip: Picks.clip
        case .pdf: Picks.pdf
        case .smaller: InPlus(perk: .smaller) { VaultPicker(title: "Smaller copies", hint: "Choose photos to make smaller copies of.", range: 1...50, fits: { $0.kind == .photo }) { ShrinkView(items: $0) } }
        case .video: Picks.video
        case .mark: Picks.mark
        case .people: PeopleView()
        case .details: PhotoPrivacyView()
        case .browser: BrowserView()
        case .access: AccessView()
        case .recovery: RecoveryTestView()
        case .call: HelpView(topic: .call)
        case .threat: HelpView(topic: .threat)
        case .autofill: AutoFillView()
        case .codes: CodesView()
        case .passkeys: PasskeysView()
        case .cards: CardsView()
        case .cover: QuickCoverView()
        case .slow: SlowDownView()
        case .decoy: DecoyView()
        case .erase: EraseView()
        case .attempts: BreakInView()
        case .disguise: DisguiseView()
        case .shared: SharedVaultsView()
        case .backup: BackupView()
        case .siri: AssistantsView()
        }
    }
}

// MARK: The demonstrations

/// A small drawn phone. `step` is the step being shown and `p` how far along it is, from 0 to 1.
struct DemoStage: View {
    let f: Feature, step: Int, p: Double
    /// Drawn as the whole screen, with no phone outline of its own.
    var full = false
    /// Units of height when the stage stands as tall as a phone screen; nil keeps the card's own shape.
    var tall: Double? = nil
    private let w = 190.0, h = 268.0
    /// Room kept clear at the top and bottom of a tall stage, for the status bar and the home bar. Backgrounds still run under them.
    var above = 0.0, below = 0.0
    private var H: Double { tall ?? h }
    /// How much taller the part that shows things is than the card's design.
    private var grow: Double { (H - above - below) / h }
    /// A height in the card's design, moved to where it falls on a taller stage.
    private func Y(_ y: Double) -> Double { above + y * grow }
    /// A distance, not a place: it grows with the stage but doesn't start below the status bar.
    private func S(_ y: Double) -> Double { y * grow }
    var body: some View {
        ZStack { RoundedRectangle(cornerRadius: full ? 0 : 26).fill(Color.paper); scene }.frame(width: w, height: H).clipShape(.rect(cornerRadius: full ? 0 : 26)).overlay { if !full { RoundedRectangle(cornerRadius: 26).strokeBorder(Color.ink.opacity(0.75), lineWidth: 3) } }
            .rotation3DEffect(.degrees(f.id == "cover" && step == 2 ? 180 * hump(0, 1) : 0), axis: (0, 1, 0)).shadow(color: .black.opacity(full ? 0 : 0.15), radius: 12, y: 6).dynamicTypeSize(.large)
    }
    /// Eased progress between two moments of a step.
    private func e(_ a: Double, _ b: Double) -> Double { let x = min(1, max(0, (p - a) / (b - a))); return x * x * (3 - 2 * x) }
    private func hump(_ a: Double, _ b: Double) -> Double { sin(.pi * e(a, b)) }

    private func photo(_ n: Int, _ a: Double, _ b0: Double) -> some View {
        let t = Color.tint(n), b = b0 * grow
        return ZStack { LinearGradient(colors: [t.front.opacity(0.7), t.front], startPoint: .top, endPoint: .bottom); Circle().fill(.white.opacity(0.85)).frame(width: a * 0.22).offset(x: a * (n % 2 == 0 ? 0.2 : -0.18), y: -b * 0.2); Ellipse().fill(t.back).frame(width: a * 1.5, height: b * 0.6).offset(x: a * (n % 2 == 0 ? -0.25 : 0.25), y: b * 0.42) }.frame(width: a, height: b).clipShape(.rect(cornerRadius: min(a, b) * 0.1))
    }
    private func title(_ t: String) -> some View { Text(t).font(.system(size: 14, weight: .semibold, design: .serif)).position(x: w / 2, y: Y(28)) }
    private func bar(_ a: Double, _ o: Double = 0.18) -> some View { Capsule().fill(Color.ink.opacity(o)).frame(width: a, height: 6) }
    private func pill(_ t: String, _ i: String? = nil, on: Bool = true) -> some View { HStack(spacing: 4) { if let i { Image(systemName: i) }; Text(t) }.font(.system(size: 11, weight: .semibold)).foregroundStyle(on ? .white : Color.ink).padding(.horizontal, 12).frame(height: 28).background(on ? Color.coralFill : Color.sheet, in: .capsule) }
    private func card<C: View>(_ a: Double, _ b: Double, @ViewBuilder _ c: () -> C) -> some View { c().frame(width: a, height: b).background(Color.sheet, in: .rect(cornerRadius: 12)).shadow(color: .black.opacity(0.08), radius: 5, y: 2) }
    /// The fingertip: it travels, then presses.
    private func finger(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, _ a: Double = 0.1, _ b: Double = 0.5) -> some View {
        let k = e(a, b), press = hump(b, b + 0.16); return Circle().fill(Color.ink.opacity(0.28)).overlay { Circle().strokeBorder(.white.opacity(0.9), lineWidth: 2) }.frame(width: 30, height: 30).scaleEffect(1 - press * 0.25).position(x: x0 + (x1 - x0) * k, y: Y(y0 + (y1 - y0) * k))
    }
    private func grid(_ on: Set<Int> = [], ticks: Double = 0, from: Int = 0, drop: Double = 1) -> some View {
        ZStack { ForEach(0..<9) { n in photo(n + from, 52, 52).overlay(alignment: .bottomTrailing) { if on.contains(n) { Image(systemName: "checkmark.circle.fill").font(.system(size: 15)).foregroundStyle(.white, Color.coralFill).padding(3).scaleEffect(ticks) } }.position(x: 37 + Double(n % 3) * 58, y: Y(82 + Double(n / 3) * 58 - (1 - drop) * 60 * Double(3 - n / 3))).opacity(drop) } }
    }
    private func rows(_ n: Int, _ top: Double = 70) -> some View { ForEach(0..<n, id: \.self) { k in card(160, 40) { HStack { Circle().fill(Color.tint(k).front).frame(width: 20); VStack(alignment: .leading, spacing: 5) { bar(70, 0.5); bar(48) }; Spacer() }.padding(.horizontal, 10) }.position(x: w / 2, y: Y(top + Double(k) * 48)) } }
    private func setting(_ t: String, _ i: String) -> some View {
        ZStack { title("Settings"); ForEach(0..<4) { k in card(164, 36) { HStack { Image(systemName: k == 1 ? i : ["lock", "", "shield", "info.circle"][k]).font(.system(size: 12)).foregroundStyle(Color.coral); if k == 1 { Text(t).font(.system(size: 11, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7) } else { bar(64) }; Spacer(); if k == 1 { Capsule().fill(e(0.6, 0.75) > 0.5 ? Color.coralFill : Color.ink.opacity(0.2)).frame(width: 28, height: 17).overlay { Circle().fill(.white).frame(width: 13).offset(x: -5.5 + 11 * e(0.6, 0.75)) } } }.padding(.horizontal, 10) }.position(x: w / 2, y: Y(74 + Double(k) * 46)) }; finger(120, 240, 164, 120) }
    }
    private func keypad(_ typed: Int, cover: Bool = false) -> some View {
        ZStack { if cover { RoundedRectangle(cornerRadius: 0).fill(.black); Text(["0", "4", "47", "471", "4719"][min(4, typed)]).font(.system(size: 32, weight: .light)).foregroundStyle(.white).frame(width: 160, alignment: .trailing).position(x: w / 2, y: Y(58)) } else { Color.night; HStack(spacing: 10) { ForEach(0..<4) { k in Circle().fill(k < typed ? Color.tint(0).front : .white.opacity(0.2)).frame(width: 11) } }.position(x: w / 2, y: Y(58)) }
            ForEach(0..<12) { k in Circle().fill(cover && k % 3 == 2 && k > 8 ? Color.orange : .white.opacity(0.14)).frame(width: 34).overlay { Text(k < 9 ? "\(k + 1)" : ["C", "0", cover ? "=" : "⌫"][k - 9]).font(.system(size: 14, weight: .medium)).foregroundStyle(.white) }.position(x: 47 + Double(k % 3) * 48, y: Y(108 + Double(k / 3) * 42)) } }
    }
    private func done(_ t: String, _ i: String = "checkmark.shield.fill") -> some View { let k = e(0.35, 0.65); return VStack(spacing: 8) { Image(systemName: i).font(.system(size: 34)).foregroundStyle(Color.coral); Text(t).font(.system(size: 12, weight: .semibold)).multilineTextAlignment(.center) }.frame(width: 140, height: 100).background(Color.sheet, in: FoldedSheet(fold: 16, radius: 14)).shadow(radius: 10, y: 4).scaleEffect(0.8 + 0.2 * k).opacity(k).position(x: w / 2, y: Y(h / 2 + 10)) }
    private func browser<C: View>(_ u: String, @ViewBuilder _ c: () -> C) -> some View { ZStack { card(164, 28) { HStack(spacing: 4) { Image(systemName: "lock.fill"); Text(u) }.font(.system(size: 10, weight: .medium)) }.position(x: w / 2, y: Y(30)); c() } }
    private func warning(_ t: String, _ k: Double) -> some View { card(158, 34) { HStack(spacing: 6) { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange); Text(t).lineLimit(1).minimumScaleFactor(0.7); Spacer(minLength: 0) }.font(.system(size: 11, weight: .medium)).padding(.horizontal, 10) }.opacity(k).offset(y: (1 - k) * 12) }
    private func fold(_ k: Double) -> some View { FoldMark().scaleEffect(1 - 0.06 * k).position(x: w / 2, y: Y(h / 2)) }

    private var scene: AnyView {
        switch f.id {
        case "add": AnyView(addDemo)
        case "camera": AnyView(cameraDemo)
        case "albums": AnyView(albumsDemo)
        case "library": AnyView(libraryDemo)
        case "map": AnyView(mapDemo)
        case "search": AnyView(searchDemo)
        case "passwords": AnyView(passwordsDemo)
        case "codes": AnyView(codesDemo)
        case "passkeys": AnyView(passkeysDemo)
        case "cards": AnyView(cardsDemo)
        case "edit": AnyView(editDemo)
        case "hide": AnyView(hideDemo)
        case "pdf": AnyView(pdfDemo)
        case "place": AnyView(placeDemo)
        case "smaller": AnyView(smallerDemo)
        case "collage": AnyView(collageDemo)
        case "clip": AnyView(clipDemo)
        case "video": AnyView(videoDemo)
        case "mark": AnyView(markDemo)
        case "people": AnyView(peopleDemo)
        case "chat": AnyView(chatDemo)
        case "seal": AnyView(sealDemo)
        case "link": AnyView(linkDemo)
        case "shared": AnyView(sharedDemo)
        case "qr": AnyView(qrDemo)
        case "message": AnyView(messageDemo)
        case "browser": AnyView(browserDemo)
        case "player": AnyView(playerDemo)
        case "details": AnyView(detailsDemo)
        case "cover": AnyView(coverDemo)
        case "decoy": AnyView(decoyDemo)
        case "erase": AnyView(eraseDemo)
        case "attempts": AnyView(attemptsDemo)
        case "disguise": AnyView(disguiseDemo)
        case "slow": AnyView(slowDemo)
        case "recovery": AnyView(recoveryDemo)
        case "backup": AnyView(backupDemo)
        case "siri": AnyView(siriDemo)
        case "checkup": AnyView(checkupDemo)
        case "travel": AnyView(travelDemo)
        case "expiring": AnyView(expiringDemo)
        case "voice": AnyView(voiceDemo)
        case "breach": AnyView(breachDemo)
        case "trusted": AnyView(trustedDemo)
        case "activity": AnyView(activityDemo)
        default: AnyView(helpDemo)
        }
    }
    @ViewBuilder private var addDemo: some View {
        switch step {
            case 0: title("Library"); grid(); Group { pill("Photos and videos", "photo", on: false); pill("Files", "folder", on: false).offset(y: S(32)); pill("Scan papers", "doc.viewfinder", on: false).offset(y: S(64)) }.position(x: 112, y: Y(76)).opacity(e(0.45, 0.6)); Image(systemName: "plus.circle.fill").font(.system(size: 22)).foregroundStyle(Color.coral).position(x: 164, y: Y(28)); finger(90, 230, 164, 28, 0.05, 0.35)
            case 1: title("Photos"); grid([0, 4, 5], ticks: e(0.2, 0.4)); finger(40, 230, 160, 146, 0, 0.3); Image(systemName: "lock.fill").font(.system(size: 30)).foregroundStyle(Color.ink).scaleEffect(e(0.6, 0.85)).position(x: w / 2, y: Y(h - 28))
            default: grid().opacity(0.4); done("Checked. Remove the originals?", "checkmark.circle.fill"); pill("Remove 3").position(x: w / 2, y: Y(232)).opacity(e(0.6, 0.8)) }
    }
    @ViewBuilder private var cameraDemo: some View {
        switch step {
            case 0: title("Library"); grid(); Image(systemName: "camera.fill").font(.system(size: 18)).foregroundStyle(Color.coral).position(x: 164, y: Y(28)); finger(80, 230, 164, 28)
            case 1: Color.black; photo(3, 176, 190).position(x: w / 2, y: Y(110)); Circle().fill(.white).frame(width: 40).overlay { Circle().strokeBorder(.black, lineWidth: 2).padding(3) }.position(x: w / 2, y: Y(236)); Color.white.opacity(hump(0.6, 0.8) * 0.9); finger(150, 180, w / 2, 236, 0.1, 0.5)
            default: fold(1 - e(0.5, 0.95)); photo(3, 100, 110).scaleEffect(1 - 0.85 * e(0.05, 0.55)).opacity(1 - e(0.45, 0.6)).position(x: w / 2, y: Y(80 + 54 * e(0.05, 0.55))) }
    }
    /// The Library's bottom bar, with one choice lit.
    private func spans(_ lit: Int) -> some View {
        HStack(spacing: 0) { ForEach(Array(["Years", "Months", "All", "Collections"].enumerated()), id: \.offset) { k, t in Text(t).font(.system(size: 8.5, weight: .semibold)).foregroundStyle(Color.ink).frame(width: k == 3 ? 52 : 38, height: 20).background(k == lit ? Color.sheet : .clear, in: .capsule).shadow(color: .black.opacity(k == lit ? 0.1 : 0), radius: 2, y: 1) } }
            .padding(3).background(Color.ink.opacity(0.08), in: .capsule).position(x: w / 2, y: Y(h - 26))
    }
    @ViewBuilder private var libraryDemo: some View {
        switch step {
        case 0:
            // Pinch: three across, then five.
            let k = e(0.35, 0.75), n = 3 + 2 * k, side = (w - 4) / n
            ZStack { ForEach(0..<30) { i in photo(i, side - 1.5, side - 1.5).clipShape(.rect(cornerRadius: 1)).position(x: 2 + side / 2 + Double(i % 5) * side, y: Y(46 + side / 2 + Double(i / 5) * side)).opacity(Double(i % 5) < n - 0.01 ? 1 : 0) } }
            Text("Dec 2 – 24, 2026").font(.system(size: 13, weight: .semibold, design: .serif)).position(x: 76, y: Y(28))
            ForEach([-1.0, 1.0], id: \.self) { d in Circle().fill(Color.ink.opacity(0.28)).overlay { Circle().strokeBorder(.white.opacity(0.9), lineWidth: 2) }.frame(width: 26).position(x: w / 2 + d * (48 - 34 * e(0.2, 0.8)), y: Y(140 + d * (38 - 26 * e(0.2, 0.8)))).opacity(1 - e(0.85, 1)) }
            spans(2)
        case 1:
            ForEach(0..<3) { i in photo(i + 3, 168, 62).overlay(alignment: .topLeading) { VStack(alignment: .leading, spacing: 1) { Text(["October", "November", "December"][i]).font(.system(size: 13, weight: .bold, design: .rounded)); Text("\([4, 2, 5][i]) items").font(.system(size: 8, weight: .semibold)) }.foregroundStyle(.white).shadow(color: .black.opacity(0.3), radius: 2).padding(8) }.position(x: w / 2, y: Y(50 + Double(i) * 68 + 10 * (1 - e(0, 0.4)))).opacity(e(0, 0.3)) }
            finger(150, 230, w / 2, 186, 0.35, 0.75); spans(1)
        default:
            Text("Collections").font(.system(size: 14, weight: .semibold, design: .serif)).position(x: w / 2, y: Y(26))
            Text("Pinned").font(.system(size: 11, weight: .bold, design: .serif)).position(x: 32, y: Y(50))
            HStack(spacing: 8) { photo(2, 52, 52); photo(5, 52, 52); photo(7, 52, 52) }.position(x: w / 2 - 4 + 14 * (1 - e(0, 0.4)), y: Y(84)).opacity(e(0, 0.3))
            Text("Media Types").font(.system(size: 11, weight: .bold, design: .serif)).position(x: 43, y: Y(128))
            ForEach(0..<3) { i in card(168, 26) { HStack(spacing: 7) { Image(systemName: ["video", "camera.viewfinder", "receipt"][i]).font(.system(size: 10)).foregroundStyle(Color.coral).frame(width: 14); Text(["Videos", "Screenshots", "Receipts"][i]).font(.system(size: 10)); Spacer(); Text("\([3, 8, 2][i])").font(.system(size: 9)).foregroundStyle(Color.inkSoft) }.padding(.horizontal, 9) }.position(x: w / 2, y: Y(152 + Double(i) * 30)).opacity(e(0.15 + Double(i) * 0.1, 0.45 + Double(i) * 0.1)) }
            spans(3)
        }
    }
    @ViewBuilder private var mapDemo: some View {
        let spots: [(Double, Double, Int, Int)] = [(64, 96, 4, 2), (100, 112, 2, 5), (128, 186, 2, 3), (40, 150, 3, 0)]
        switch step {
        case 0:
            Text("Collections").font(.system(size: 14, weight: .semibold, design: .serif)).position(x: w / 2, y: Y(26))
            Text("Pinned").font(.system(size: 11, weight: .bold, design: .serif)).position(x: 32, y: Y(50))
            MiniMap(places: [[38.7, -9.1], [48.9, 2.3], [35.7, 139.7], [40.7, -74], [-33.9, 18.4]]).frame(width: 76, height: 76).clipShape(.rect(cornerRadius: 12)).position(x: 52, y: Y(100)).scaleEffect(1 + 0.06 * hump(0.5, 0.75), anchor: .topLeading)
            Text("Map").font(.system(size: 10, weight: .semibold)).position(x: 26, y: Y(148))
            photo(5, 76, 76).position(x: 138, y: Y(100))
            finger(150, 230, 52, 100, 0.2, 0.55)
        case 1:
            MiniMap(places: []).frame(width: w * 2.6 * H / h, height: w * 1.3 * H / h).position(x: w / 2 + 40 - 30 * e(0.1, 0.8), y: Y(h / 2 + 24)).scaleEffect(1 + 0.25 * e(0.1, 0.8))
            ForEach(Array(spots.enumerated()), id: \.offset) { k, s in photo(s.3, 34, 34).overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.white, lineWidth: 2) }.clipShape(.rect(cornerRadius: 8)).overlay(alignment: .topTrailing) { Text("\(s.2)").font(.system(size: 8, weight: .bold)).foregroundStyle(.white).frame(width: 15, height: 15).background(Color.coralFill, in: .circle).offset(x: 6, y: S(-6)) }.position(x: s.0, y: Y(s.1 + 30)).scaleEffect(e(0.05 + Double(k) * 0.12, 0.3 + Double(k) * 0.12)) }
        default:
            MiniMap(places: []).frame(width: w * 3.2, height: w * 1.6).position(x: w / 2 + 10, y: Y(h / 2 + 30)).opacity(0.55)
            card(176, 132) { VStack(alignment: .leading, spacing: 6) { Text("4 photos").font(.system(size: 11, weight: .semibold)); HStack(spacing: 3) { ForEach(0..<4) { k in photo(k + 2, 38, 38) } } }.padding(10) }.position(x: w / 2, y: Y(h - 80 + 60 * (1 - e(0.05, 0.4))))
        }
    }
    @ViewBuilder private var albumsDemo: some View {
        switch step {
            case 0: title("New album"); FoldedSheet(fold: 20).fill(Color.tint(Int(p * 4.9)).front).frame(width: 110, height: 90).position(x: w / 2, y: Y(105)); ForEach(0..<5) { k in Circle().fill(Color.tint(k).front).frame(width: 22).overlay { if Int(p * 4.9) == k { Circle().stroke(Color.ink, lineWidth: 2) } }.position(x: 35 + Double(k) * 30, y: Y(190)) }; finger(35, 214, 155, 200, 0, 1)
            case 1: title("Album options"); rows(1); pill("Set a PIN", "lock").position(x: w / 2, y: Y(150)); finger(140, 230, w / 2, 150)
            default: title("Lisbon"); photo(1, 120, 96).position(x: w / 2, y: Y(130)); FoldedSheet(fold: 20).fill(Color.tint(1).front).frame(width: 130, height: 106).overlay { Image(systemName: "lock.fill").font(.title).foregroundStyle(Color.tint(1).back) }.scaleEffect(x: 1, y: e(0.2, 0.65), anchor: .bottom).position(x: w / 2, y: Y(130)) }
    }
    @ViewBuilder private var searchDemo: some View {
        let word = "beach", shown = String(word.prefix(step == 0 ? 0 : step == 1 ? Int(e(0.1, 0.9) * 5) : 5)); card(160, 32) { HStack { Image(systemName: "magnifyingglass"); Text(shown.isEmpty ? "Search" : shown).foregroundStyle(shown.isEmpty ? Color.inkSoft : Color.ink); Spacer() }.font(.system(size: 12)).padding(.horizontal, 10) }.position(x: w / 2, y: Y(36)); if step == 2 { ForEach(0..<2) { k in photo(3 + k * 2, 76, 90).scaleEffect(0.7 + 0.3 * e(0.1 + Double(k) * 0.15, 0.5)).opacity(e(0.1 + Double(k) * 0.15, 0.5)).position(x: 54 + Double(k) * 83, y: Y(120)) }; bar(80, 0.4).position(x: w / 2, y: Y(185)) } else { grid().offset(y: S(12)).opacity(step == 1 ? 1 - 0.7 * e(0.2, 0.9) : 1); if step == 0 { finger(120, 230, 80, 36) } }
    }
    @ViewBuilder private var passwordsDemo: some View {
        switch step {
            case 0: setting("Passwords and codes", "key")
            case 1, 2: browser("shop.example") { card(158, 32) { HStack { Text(step == 2 && p > 0.6 ? "ana@mail.example" : "Email").foregroundStyle(step == 2 && p > 0.6 ? Color.ink : Color.inkSoft); Spacer() }.font(.system(size: 11)).padding(.horizontal, 10) }.position(x: w / 2, y: Y(90)); card(158, 32) { HStack { Text(step == 2 && p > 0.6 ? "••••••••••••••" : "Password").foregroundStyle(step == 2 && p > 0.6 ? Color.ink : Color.inkSoft); Spacer() }.font(.system(size: 11)).padding(.horizontal, 10) }.position(x: w / 2, y: Y(130)); if step == 1 { pill("Foldlatch", "key.fill", on: false).position(x: w / 2, y: Y(200)).opacity(e(0.35, 0.5)); finger(120, 90, w / 2, 200, 0.5, 0.75) } else { Image(systemName: "faceid").font(.system(size: 44)).foregroundStyle(Color.coral).position(x: w / 2, y: Y(200)).opacity(1 - e(0.6, 0.75)).scaleEffect(1 + 0.05 * hump(0.1, 0.5)) } }
            default: EmptyView() }
    }
    @ViewBuilder private var codesDemo: some View {
        switch step {
            case 0: Color.black; Image(systemName: "qrcode").font(.system(size: 80)).foregroundStyle(.white).position(x: w / 2, y: Y(130)); RoundedRectangle(cornerRadius: 14).stroke(Color.tint(1).front, lineWidth: 4).frame(width: 150 - 40 * e(0.1, 0.7), height: 150 - 40 * e(0.1, 0.7)).position(x: w / 2, y: Y(130))
            default: title("Two-factor codes"); card(164, 84) { HStack { VStack(alignment: .leading, spacing: 6) { Text("Shop").font(.system(size: 12, weight: .semibold)); Text(step == 1 && p < 0.5 ? "482 915" : "017 327").font(.system(size: 20, design: .monospaced)) }; Spacer(); Circle().trim(from: 0, to: step == 1 ? (p < 0.5 ? 1 - p * 2 : 1 - (p - 0.5) * 0.6) : 0.6).stroke(Color.coral, lineWidth: 4).rotationEffect(.degrees(-90)).frame(width: 28) }.padding(12) }.position(x: w / 2, y: Y(100)); if step == 2 { finger(130, 230, 80, 108); pill("Copied", "checkmark", on: false).position(x: w / 2, y: Y(180)).opacity(e(0.6, 0.75)) } }
    }
    @ViewBuilder private var passkeysDemo: some View {
        switch step {
            case 0:
                title("shop.example")
                card(164, 118) { VStack(spacing: 10) { Image(systemName: "person.badge.key").font(.system(size: 26)).foregroundStyle(Color.coral); Text("Make a passkey?").font(.system(size: 13, weight: .semibold)); pill("Use Foldlatch", "key") } }.position(x: w / 2, y: Y(128)).scaleEffect(0.9 + 0.1 * e(0, 0.3)).opacity(e(0, 0.3))
                finger(150, 230, w / 2, 160, 0.3, 0.7)
            case 1:
                title("shop.example")
                Image(systemName: "faceid").font(.system(size: 64, weight: .light)).foregroundStyle(Color.coral).scaleEffect(1 - 0.12 * hump(0.1, 0.5)).position(x: w / 2, y: Y(122))
                pill("Signed in", "checkmark", on: false).position(x: w / 2, y: Y(212)).opacity(e(0.55, 0.75))
            default:
                title("Passkeys")
                VStack(spacing: 8) {
                    ForEach(Array(["shop.example", "bank.example", "mail.example"].enumerated()), id: \.offset) { k, s in
                        card(164, 44) { HStack(spacing: 8) { Text(String(s.prefix(1)).uppercased()).font(.system(size: 12, weight: .bold)).foregroundStyle(.white).frame(width: 26, height: 26).background(Color.tint(k + 2).front, in: .rect(cornerRadius: 7)); VStack(alignment: .leading, spacing: 3) { Text(s).font(.system(size: 11, weight: .semibold)); bar(54) }; Spacer() }.padding(.horizontal, 10) }
                            .opacity(e(Double(k) * 0.15, Double(k) * 0.15 + 0.3)).offset(y: S(10 * (1 - e(Double(k) * 0.15, Double(k) * 0.15 + 0.3))))
                    }
                }.position(x: w / 2, y: Y(140))
        }
    }
    @ViewBuilder private var cardsDemo: some View {
        let plate = ZStack { RoundedRectangle(cornerRadius: 12).fill(LinearGradient(colors: [Color.tint(4).back, Color.tint(3).back], startPoint: .topLeading, endPoint: .bottomTrailing)); VStack(alignment: .leading, spacing: 14) { RoundedRectangle(cornerRadius: 3).fill(Color.tint(1).front).frame(width: 24, height: 18); Text(step == 2 && p > 0.6 ? "4242 4242 4242 4242" : step == 1 ? "4242 4242 4242 4242" : "••••  ••••  ••••  4242").font(.system(size: 12, design: .monospaced)).foregroundStyle(.white) }.frame(width: 150, alignment: .leading) }.frame(width: 166, height: 104)
            switch step { case 0: Color.black; plate.position(x: w / 2, y: Y(130)); Rectangle().fill(Color.tint(1).front).frame(width: 166, height: 2).position(x: w / 2, y: Y(80 + 100 * hump(0, 1))); case 1: title("Check the numbers"); plate.position(x: w / 2, y: Y(110)); pill("Number looks right", "checkmark", on: false).position(x: w / 2, y: Y(190)).opacity(e(0.3, 0.5)); default: title("Cards and banking"); plate.position(x: w / 2, y: Y(110)); pill("Show", "eye", on: false).position(x: w / 2, y: Y(190)); finger(140, 240, w / 2, 190) }
    }
    @ViewBuilder private var editDemo: some View {
        switch step {
            case 0: Color.black; photo(0, 170, 180).position(x: w / 2, y: Y(115)); Image(systemName: "slider.horizontal.3").font(.system(size: 18)).foregroundStyle(.white).position(x: w / 2, y: Y(240)); finger(150, 150, w / 2, 240)
            case 1: Color.black; photo(0, 166, 160).saturation(0.6 + e(0.1, 0.9) * 0.9).brightness(-0.12 + 0.2 * e(0.1, 0.9)).position(x: w / 2, y: Y(104)); Capsule().fill(.white.opacity(0.25)).frame(width: 140, height: 4).position(x: w / 2, y: Y(214)); Circle().fill(Color.studio).frame(width: 18).position(x: 40 + 100 * e(0.1, 0.9), y: Y(214)); finger(40, 220, 140, 220, 0.1, 0.9); HStack(spacing: 20) { ForEach(["slider.horizontal.3", "camera.filters", "crop", "eye.slash"], id: \.self) { Image(systemName: $0) } }.font(.system(size: 13)).foregroundStyle(.white).position(x: w / 2, y: Y(244))
            default: photo(0, 90, 110).saturation(0.6).position(x: w / 2 - 34 * e(0.1, 0.5), y: Y(110)); photo(0, 90, 110).saturation(1.5).brightness(0.08).position(x: w / 2 + 34 * e(0.1, 0.5), y: Y(120)); pill("Saved in your vault", "checkmark", on: false).position(x: w / 2, y: Y(214)).opacity(e(0.5, 0.7)) }
    }
    @ViewBuilder private var hideDemo: some View {
        if f.id == "pdf", step == 0 { title("Make a PDF"); ForEach(0..<3) { k in photo(k, 70, 90).rotationEffect(.degrees(Double(k - 1) * 14 * (1 - e(0.2, 0.7)))).position(x: w / 2 + Double(k - 1) * (48 * (1 - e(0.2, 0.7)) + 4), y: Y(140 + Double(k) * 4)) } } else if f.id == "pdf", step == 1 { title("3 pages"); ForEach(0..<3) { k in let a = Double([0, 1, 2][k]), b = Double([1, 0, 2][k]), x = a + (b - a) * e(0.35, 0.8); card(48, 64) { VStack(alignment: .leading, spacing: 5) { bar(30, 0.4); bar(24); bar(30); Text("\(k + 1)").font(.system(size: 10, weight: .bold)) } }.position(x: 37 + x * 58, y: Y(120 - (k == 0 ? 14 * hump(0.35, 0.8) : 0))) }; finger(37, 130, 95, 130, 0.35, 0.8) } else {
                card(150, 190) { VStack(alignment: .leading, spacing: 12) { bar(90, 0.5); bar(120); bar(110); bar(60); bar(118); bar(80); bar(104) } }.position(x: w / 2, y: Y(118)); let k = step == 0 ? 0 : step == 1 ? e(0.35, 0.8) : 1; RoundedRectangle(cornerRadius: 2).fill(.black).frame(width: 116 * k, height: 16).position(x: 32 + 58 * k, y: Y(105)); RoundedRectangle(cornerRadius: 2).fill(.black).frame(width: step == 0 ? 0 : 70, height: 16).position(x: 68, y: Y(123)).opacity(step == 0 ? 0 : e(0.05, 0.2) + (step == 2 ? 1 : 0))
                if step == 0 { pill("Hide", "eye.slash").position(x: w / 2, y: Y(238)); finger(150, 170, w / 2, 238) } else if step == 1 { finger(32, 110, 148, 110, 0.35, 0.8) } else { pill(f.id == "pdf" ? "Smaller file" : "Erased for good", "checkmark", on: false).position(x: w / 2, y: Y(238)).opacity(e(0.3, 0.5)) } }
    }
    @ViewBuilder private var placeDemo: some View {
        let soft = step == 2 ? e(0.15, 0.6) : 0, covered = step == 0 ? 0 : step == 1 ? e(0.3, 0.6) : 1
        ZStack {
            LinearGradient(colors: [Color(red: 0.62, green: 0.78, blue: 0.95), Color(red: 0.97, green: 0.86, blue: 0.72)], startPoint: .top, endPoint: .bottom)
            ZStack {
                HStack(alignment: .bottom, spacing: 4) { ForEach(Array([58.0, 96, 72, 124, 84].enumerated()), id: \.offset) { _, h in RoundedRectangle(cornerRadius: 3).fill(Color(red: 0.34, green: 0.38, blue: 0.54)).frame(width: 27, height: h) } }.frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 26)
                Rectangle().fill(Color(red: 0.55, green: 0.52, blue: 0.5)).frame(height: 26).frame(maxHeight: .infinity, alignment: .bottom)
            }.blur(radius: 7 * soft)
            Text("ELM ST").font(.system(size: 11, weight: .heavy)).foregroundStyle(.white).padding(.horizontal, 6).padding(.vertical, 3).background(Color(red: 0.08, green: 0.45, blue: 0.3), in: .rect(cornerRadius: 2)).overlay { Rectangle().fill(.black).opacity(covered) }.blur(radius: 7 * soft).position(x: 42, y: Y(46))
            Image(systemName: "figure.stand").font(.system(size: 78, weight: .regular)).foregroundStyle(Color(red: 0.11, green: 0.12, blue: 0.23)).position(x: 118, y: Y(128))
        }.frame(width: 166, height: 184).clipShape(.rect(cornerRadius: 14)).position(x: w / 2, y: Y(112))
        switch step {
            case 0: pill("Find private details", "sparkle.magnifyingglass").position(x: w / 2, y: Y(236)); finger(150, 180, w / 2, 236)
            case 1: pill("Signs and plates (1)", "eye.slash").position(x: w / 2, y: Y(236)); finger(150, 180, w / 2, 236, 0.05, 0.3)
            default: pill("Blur the background", "person.and.background.dotted").position(x: w / 2, y: Y(236)).opacity(e(0.0, 0.2))
        }
    }
    @ViewBuilder private var collageDemo: some View {
        switch step {
            case 0: title("Choose photos"); grid([0, 1, 3, 4, 8].filter { Double($0) / 9 < p * 1.3 }.reduce(into: Set<Int>()) { $0.insert($1) }, ticks: 1); finger(40, 90, 160, 200, 0, 0.8)
            case 1, 2: Color.black; let c = e(0.3, 0.7); RoundedRectangle(cornerRadius: 4).fill(.white).frame(width: 160, height: 176).position(x: w / 2, y: Y(108)); let one = step == 1 ? 1 - c : 0.0; photo(0, 74 + 30 * one, 74).position(x: 56 + 15 * one, y: Y(62)); photo(1, 74 - 30 * one, 74).position(x: 134 + 15 * one, y: Y(62)); photo(2, 48, 72).position(x: 43, y: Y(139)); photo(3, 48, 72).position(x: 95, y: Y(139)); photo(4, 48, 72).position(x: 147, y: Y(139)); if step == 2 { Text("Lisbon, just us").font(.system(size: 11, design: .serif)).foregroundStyle(.black).position(x: w / 2, y: Y(186)).opacity(e(0.1, 0.4)); pill("Save").position(x: w / 2, y: Y(238)); finger(150, 190, w / 2, 238, 0.4, 0.7) } else { finger(120, 62, 95, 62, 0.3, 0.7) }
            default: EmptyView() }
    }
    @ViewBuilder private var markDemo: some View {
        let id = card(156, 100) { HStack(alignment: .top, spacing: 10) { photo(3, 44, 56); VStack(alignment: .leading, spacing: 8) { bar(72); bar(54); bar(64) } }.padding(12) }
        switch step {
            case 0: title("Mark a copy"); id.position(x: w / 2, y: Y(104)); finger(150, 220, 104, 108)
            case 1: title("Only for"); id.position(x: w / 2, y: Y(104)).opacity(0.5); card(156, 34) { Text(String("Rental application".prefix(Int(p * 1.6 * 18)))).font(.system(size: 11, weight: .medium)) }.position(x: w / 2, y: Y(188))
            default: id.position(x: w / 2, y: Y(104)).saturation(1 - e(0.1, 0.4)); VStack(spacing: 12) { ForEach(0..<4) { _ in Text("Only for Rental application, 21 Dec").font(.system(size: 9, weight: .semibold)).foregroundStyle(Color.ink.opacity(0.55)).fixedSize() } }.rotationEffect(.degrees(-24)).frame(width: 150, height: 94).clipped().position(x: w / 2, y: Y(104)).opacity(e(0.3, 0.6)); pill("Saved in your vault", "checkmark").position(x: w / 2, y: Y(196)).opacity(e(0.6, 0.8)) }
    }
    @ViewBuilder private var peopleDemo: some View {
        switch step {
            case 0: title("Pair with someone"); Image(systemName: "qrcode").font(.system(size: 78)).position(x: w / 2, y: Y(118)); RoundedRectangle(cornerRadius: 14).stroke(Color.tint(0).front, lineWidth: 4).frame(width: 140 - 34 * e(0.1, 0.7), height: 140 - 34 * e(0.1, 0.7)).position(x: w / 2, y: Y(118))
            case 1: title("Ask Mum for her words"); card(160, 74) { Text("lantern maple\notter").font(.system(size: 17, weight: .semibold, design: .serif)).multilineTextAlignment(.center) }.position(x: w / 2, y: Y(112)); Capsule().fill(Color.coral).frame(width: max(1, 130 * (1 - p)), height: 4).position(x: w / 2, y: Y(166))
            default: Image(systemName: "phone.down.fill").font(.system(size: 40)).foregroundStyle(Color.coral).position(x: w / 2, y: Y(84)).rotationEffect(.degrees(6 * hump(0, 0.4))); Text("The words don’t match").font(.system(size: 14, weight: .semibold, design: .serif)).position(x: w / 2, y: Y(136)); warning("Hang up and call back", e(0.3, 0.55)).position(x: w / 2, y: Y(180)) }
    }
    @ViewBuilder private var clipDemo: some View {
        switch step {
            case 0: title("Choose 2 to 20"); grid([0, 2, 4, 7].filter { Double($0) / 9 < p * 1.3 }.reduce(into: Set<Int>()) { $0.insert($1) }, ticks: 1); Image(systemName: "video.fill").font(.system(size: 11)).foregroundStyle(.white).position(x: 85, y: Y(128))
            default: Color.black; let k = Int(p * 3), q = p * 3 - Double(k), a = min(1, q / 0.3); ZStack { photo((k + 2) % 3, 120, 168).offset(x: -120 * a); photo(k % 3, 120, 168).scaleEffect(1 + 0.08 * q).offset(x: 120 * (1 - a)) }.frame(width: 120, height: 168).clipShape(.rect(cornerRadius: 8)).position(x: w / 2, y: Y(102)); if step == 1 { ForEach(0..<4) { n in photo(n, 36, 36).overlay { if k == n { RoundedRectangle(cornerRadius: 4).stroke(Color.studio, lineWidth: 2.5) } }.position(x: 32 + Double(n) * 42, y: Y(224)) } } else { HStack(spacing: 8) { pill("Video", "film"); pill("GIF", "square.stack", on: false) }.position(x: w / 2, y: Y(226)); finger(150, 160, 62, 226, 0.4, 0.75) } }
    }
    @ViewBuilder private var videoDemo: some View {
        Color.black; photo(3, 170, 130).saturation(1).position(x: w / 2, y: Y(84)); let a = step == 0 ? 0 : step == 1 ? e(0.1, 0.45) * 0.25 : 0.25, b = step == 0 ? 1 : step == 1 ? 1 - e(0.55, 0.9) * 0.35 : 0.65; HStack(spacing: 0) { ForEach(0..<6) { photo($0 % 2 == 0 ? 3 : 2, 26, 34) } }.position(x: w / 2, y: Y(178)); RoundedRectangle(cornerRadius: 5).stroke(Color.studio, lineWidth: 4).frame(width: 156 * (b - a), height: 38).position(x: 17 + 156 * (a + b) / 2, y: Y(178)); if step == 0 { Image(systemName: "slider.horizontal.3").foregroundStyle(.white).position(x: w / 2, y: Y(236)); finger(150, 140, w / 2, 236) } else if step == 1 { finger(17 + 156 * (p < 0.5 ? a : b), 184, 17 + 156 * (p < 0.5 ? a : b), 184) } else { HStack(spacing: 8) { pill("Silent", "speaker.slash"); pill("540p", on: false) }.position(x: w / 2, y: Y(234)).opacity(e(0.1, 0.35)) }
    }
    private func note(_ s: String, mine: Bool) -> some View { Text(s).font(.system(size: 11)).padding(.horizontal, 10).padding(.vertical, 7).foregroundStyle(mine ? .white : Color.ink).background { NotePaper(mine: mine) } }
    @ViewBuilder private var chatDemo: some View {
        switch step {
            case 0: title("Invite one person"); card(104, 104) { Image(systemName: "qrcode").font(.system(size: 74)) }.position(x: w / 2, y: Y(120)); note("Ana answered", mine: false).position(x: w / 2, y: Y(214)).opacity(e(0.6, 0.8))
            case 1: photo(3, 110, 76).position(x: w / 2, y: Y(92)); HStack(spacing: 6) { ForEach(Array(["1.circle", "timer", "calendar", "infinity"].enumerated()), id: \.offset) { k, i in Image(systemName: i).font(.system(size: 17)).foregroundStyle(k == 1 && e(0.45, 0.55) > 0.5 ? .white : Color.ink).frame(width: 36, height: 44).background(k == 1 && e(0.45, 0.55) > 0.5 ? Color.coralFill : Color.sheet, in: FoldedSheet(fold: 10, radius: 8)) } }.position(x: w / 2, y: Y(168)); Text("5 seconds, once").font(.system(size: 12, weight: .semibold)).position(x: w / 2, y: Y(214)).opacity(e(0.55, 0.7)); finger(150, 240, w / 2 - 21, 168)
            default: note("Only for you", mine: true).position(x: 128, y: Y(80)); ZStack { photo(3, 100, 74).opacity(1 - e(0.65, 0.8)); Text("You took this back").font(.system(size: 10).italic()).frame(width: 108, height: 34).overlay { RoundedRectangle(cornerRadius: 10).stroke(Color.ink.opacity(0.3), style: .init(lineWidth: 1, dash: [3, 3])) }.opacity(e(0.72, 0.9)) }.position(x: 128, y: Y(138)); pill("Take back", "arrow.uturn.backward").position(x: w / 2, y: Y(226)).opacity(1 - e(0.7, 0.8)); finger(150, 270, w / 2, 226) }
    }
    @ViewBuilder private var sealDemo: some View {
        switch step {
            case 0: title("Swap codes"); ForEach(0..<2) { k in card(70, 92) { Image(systemName: "qrcode").font(.system(size: 46)) }.position(x: k == 0 ? 52 + 86 * e(0.3, 0.8) : 138 - 86 * e(0.3, 0.8), y: Y(120 + (k == 0 ? -26 : 26) * hump(0.3, 0.8))) }; Text("They match").font(.system(size: 12, weight: .semibold)).position(x: w / 2, y: Y(200)).opacity(e(0.8, 0.95))
            case 1: grid([1, 4], ticks: 1).opacity(1 - 0.75 * e(0.6, 0.7)); pill("Send privately", "lock.shield").position(x: w / 2, y: Y(238)); finger(150, 160, w / 2, 238, 0.05, 0.4)
                card(174, 40) { HStack(spacing: 6) { Text("Include where it was taken").font(.system(size: 10, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8); Spacer(minLength: 0); Capsule().fill(Color.ink.opacity(0.2)).frame(width: 28, height: 17).overlay { Circle().fill(.white).frame(width: 13).offset(x: -5.5) } }.padding(.horizontal, 10) }.position(x: w / 2, y: Y(140)).opacity(e(0.6, 0.75))
            default: Image(systemName: "envelope.fill").font(.system(size: 54)).foregroundStyle(Color.tint(0).front).overlay { Image(systemName: "lock.fill").foregroundStyle(.white).offset(y: S(6)) }.position(x: 30 + 130 * e(0.1, 0.7), y: Y(130 - 40 * hump(0.1, 0.7))); Image(systemName: "person.crop.circle.badge.checkmark").font(.system(size: 34)).foregroundStyle(Color.coral).position(x: 156, y: Y(220)).opacity(e(0.65, 0.85)) }
    }
    @ViewBuilder private var linkDemo: some View {
        switch step {
            case 0: grid([3], ticks: 1); pill("Share by link", "link").position(x: w / 2, y: Y(238)); finger(150, 160, w / 2, 238)
            case 1: title("Share by link"); card(160, 32) { HStack { Text(String("ben@mail.example".prefix(Int(16 * e(0.05, 0.6))))); Spacer() }.font(.system(size: 11)).padding(.horizontal, 10) }.position(x: w / 2, y: Y(80)); Group { pill("Password", "key", on: e(0.6, 0.7) > 0.5); pill("Ends in 7 days", "calendar", on: e(0.75, 0.85) > 0.5).offset(y: S(38)) }.position(x: w / 2, y: Y(136))
            default: browser("foldlatch") { Text("Type the code we emailed").font(.system(size: 11, weight: .medium)).position(x: w / 2, y: Y(84)); HStack(spacing: 5) { ForEach(0..<6) { k in card(22, 32) { Text(Double(k) < p * 9 ? "\([4, 0, 7, 2, 9, 1][k])" : "").font(.system(size: 15, weight: .semibold)) } } }.position(x: w / 2, y: Y(122)); photo(3, 110, 70).position(x: w / 2, y: Y(200)).opacity(e(0.75, 0.95)) } }
    }
    @ViewBuilder private var sharedDemo: some View {
        switch step {
            case 0: title("New shared vault"); FoldedSheet(fold: 24).fill(Color.tint(2).front).frame(width: 130, height: 100).overlay { Text("Family").font(.system(size: 16, weight: .semibold, design: .serif)) }.scaleEffect(0.7 + 0.3 * e(0.1, 0.5)).position(x: w / 2, y: Y(130))
            case 1: title("Family"); rows(3); Text("Look and edit").font(.system(size: 10, weight: .semibold)).padding(5).background(Color.tint(2).front, in: .capsule).position(x: 138, y: Y(118)).opacity(e(0.35, 0.5)); Text("Only look").font(.system(size: 10, weight: .semibold)).padding(5).background(Color.tint(1).front, in: .capsule).position(x: 142, y: Y(166)).opacity(e(0.6, 0.75))
            default: Image(systemName: "folder.fill").font(.system(size: 60)).foregroundStyle(Color.tint(2).back).position(x: w / 2, y: Y(120)); ForEach(0..<2) { k in let q = (p + Double(k) * 0.5).truncatingRemainder(dividingBy: 1); Image(systemName: "lock.doc.fill").font(.system(size: 22)).foregroundStyle(Color.coral).position(x: k == 0 ? 20 + 75 * q : 170 - 75 * q, y: Y(216 - 90 * q)).opacity(1 - e(0.8, 1) * 0) } }
    }
    @ViewBuilder private var qrDemo: some View {
        switch step {
            case 0: Color.black; Image(systemName: "qrcode").font(.system(size: 80)).foregroundStyle(.white).position(x: w / 2, y: Y(130)); RoundedRectangle(cornerRadius: 14).stroke(Color.tint(0).front, lineWidth: 4).frame(width: 150 - 40 * e(0.1, 0.7), height: 150 - 40 * e(0.1, 0.7)).position(x: w / 2, y: Y(130))
            case 1: ForEach(Array(["short.example/x1", "go.example/track", "paypa1.example"].enumerated()), id: \.offset) { k, s in card(150, 32) { Text(s).font(.system(size: 11, weight: .medium)).foregroundStyle(k == 2 ? Color.coral : Color.ink) }.position(x: w / 2, y: Y(70 + Double(k) * 62)).opacity(e(Double(k) * 0.28, Double(k) * 0.28 + 0.2)); if k < 2 { Image(systemName: "arrow.down").foregroundStyle(Color.inkSoft).position(x: w / 2, y: Y(101 + Double(k) * 62)).opacity(e(Double(k) * 0.28 + 0.15, Double(k) * 0.28 + 0.3)) } }
            default: Image(systemName: "hand.raised.fill").font(.system(size: 44)).foregroundStyle(Color.coral).position(x: w / 2, y: Y(72)); Text("Don’t open this").font(.system(size: 15, weight: .semibold, design: .serif)).position(x: w / 2, y: Y(118)); warning("Imitates a known name", e(0.2, 0.45)).position(x: w / 2, y: Y(160)); warning("Hides behind a short link", e(0.4, 0.65)).position(x: w / 2, y: Y(202)) }
    }
    @ViewBuilder private var messageDemo: some View {
        let bubble = Text("Your parcel is held. Pay the fee today and send us the code.").font(.system(size: 12)).padding(12).frame(width: 156, alignment: .leading).background(Color.sheet, in: .rect(cornerRadius: 14)); switch step {
            case 0: title("Check a message"); bubble.position(x: w / 2, y: Y(110)).opacity(e(0.45, 0.6)); pill("Paste", "doc.on.clipboard").position(x: w / 2, y: Y(214)); finger(150, 130, w / 2, 214, 0.05, 0.4)
            case 1: bubble.position(x: w / 2, y: Y(110)); Rectangle().fill(Color.coral.opacity(0.7)).frame(width: 156, height: 2).position(x: w / 2, y: Y(74 + 72 * hump(0, 1))); Label("On your phone", systemImage: "iphone").font(.system(size: 11, weight: .medium)).position(x: w / 2, y: Y(200))
            default: title("Don’t trust this"); warning("Hurries you", e(0.05, 0.3)).position(x: w / 2, y: Y(84)); warning("Asks for money", e(0.25, 0.5)).position(x: w / 2, y: Y(126)); warning("Asks for a code", e(0.45, 0.7)).position(x: w / 2, y: Y(168)) }
    }
    @ViewBuilder private var browserDemo: some View {
        switch step {
            case 0: browser(String("recipes.example".prefix(Int(15 * e(0.1, 0.6))))) { photo(1, 156, 90).position(x: w / 2, y: Y(110)).opacity(e(0.65, 0.85)); VStack(alignment: .leading, spacing: 9) { bar(140); bar(120); bar(134) }.position(x: w / 2, y: Y(190)).opacity(e(0.65, 0.85)) }
            case 1: browser("recipes.example") { Image(systemName: "shield.lefthalf.filled").font(.system(size: 60)).foregroundStyle(Color.tint(3).back).position(x: w / 2, y: Y(140)); ForEach(0..<3) { k in Image(systemName: "eye.fill").foregroundStyle(Color.coral).position(x: w / 2 + cos(Double(k) * 2.1) * (95 - 45 * hump(0, 1)), y: Y(140 + sin(Double(k) * 2.1) * (95 - 45 * hump(0, 1)))).opacity(1 - e(0.7, 1) * 0.8) } }
            default: if p < 0.7 { title("6 on this page"); grid([0, 2, 4], ticks: e(0.1, 0.35)); pill("Save 3 items").position(x: w / 2, y: Y(238)).opacity(e(0.35, 0.5)); finger(150, 230, w / 2, 238, 0.35, 0.5) } else { browser("recipes.example") { photo(1, 156, 90).position(x: w / 2, y: Y(110)) }.opacity(1 - e(0.75, 0.95)); Image(systemName: "flame.fill").font(.system(size: 24 + 40 * hump(0.7, 1))).foregroundStyle(.orange).position(x: w / 2, y: Y(232 - 70 * hump(0.7, 1))) } }
    }
    @ViewBuilder private var playerDemo: some View {
        switch step {
            case 0: browser("films.example") { photo(3, 156, 90).position(x: w / 2, y: Y(110)); VStack(alignment: .leading, spacing: 9) { bar(140); bar(120) }.position(x: w / 2, y: Y(184)); pill("Video player", "play.rectangle.fill").position(x: w / 2, y: Y(238)).opacity(e(0.2, 0.4)); finger(130, 150, w / 2, 238, 0.5, 0.7) }
            case 1: Color.black; VStack(alignment: .leading, spacing: 12) { Text("Audio & Subtitles").font(.system(size: 14, weight: .bold)); ForEach(Array(["Off", "Hindi", "English"].enumerated()), id: \.offset) { k, t in HStack(spacing: 8) { Image(systemName: "checkmark").foregroundStyle(Color.coral).opacity((k == 1) == (p > 0.55) && k < 2 ? 1 : 0); Text(t) }.font(.system(size: 13, weight: .medium)) } }.foregroundStyle(.white).position(x: w / 2, y: Y(120)); finger(140, 220, w / 2, 122, 0.25, 0.5)
            default: Color.black; photo(3, 170, 110).saturation(1).position(x: w / 2, y: Y(110)); Text("आपका स्वागत है").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).padding(.horizontal, 8).padding(.vertical, 3).background(.black.opacity(0.7), in: .rect(cornerRadius: 5)).position(x: w / 2, y: Y(150)); ZStack(alignment: .leading) { Capsule().fill(.white.opacity(0.3)).frame(width: 150, height: 4); Capsule().fill(.white).frame(width: 30 + 80 * e(0.2, 0.7), height: 4) }.position(x: w / 2, y: Y(210)); finger(Double(w) / 2 - 45, 210, Double(w) / 2 + 35, 210, 0.2, 0.7)
        }
    }
    @ViewBuilder private var detailsDemo: some View {
        photo(2, 150, 120).position(x: w / 2, y: Y(84)); switch step {
            case 0: finger(140, 220, 100, 90)
            default: ForEach(Array([("mappin", "Home, 38.72, -9.13"), ("camera", "iPhone"), ("calendar", "14 June, 18:02")].enumerated()), id: \.offset) { k, v in Label(v.1, systemImage: v.0).font(.system(size: 11, weight: .medium)).strikethrough(step == 2 && p > 0.2 + Double(k) * 0.2).opacity(step == 1 ? e(Double(k) * 0.2, Double(k) * 0.2 + 0.25) : 1 - 0.75 * e(0.2 + Double(k) * 0.2, 0.4 + Double(k) * 0.2)).position(x: w / 2, y: Y(172 + Double(k) * 26)) } }
    }
    @ViewBuilder private var coverDemo: some View {
        switch step {
            case 0: setting("Quick cover", "iphone")
            case 1: title("Then show"); ForEach(Array(["The latest in AI", "A recipe", "A page of yours"].enumerated()), id: \.offset) { k, s in card(160, 38) { HStack { Text(s).font(.system(size: 11, weight: .medium)); Spacer(); if k == 1, p > 0.6 { Image(systemName: "checkmark").foregroundStyle(Color.coral) } }.padding(.horizontal, 12) }.position(x: w / 2, y: Y(80 + Double(k) * 48)) }; finger(150, 230, 120, 128)
            default: if p < 0.5 { grid(); title("Library") } else { browser("recipes.example") { photo(1, 156, 90).position(x: w / 2, y: Y(110)); VStack(alignment: .leading, spacing: 9) { bar(140); bar(120); bar(134) }.position(x: w / 2, y: Y(190)) } } }
    }
    @ViewBuilder private var decoyDemo: some View {
        switch step {
            case 0: keypad(Int(p * 5.5))
            case 1: title("Library"); ForEach(0..<4) { k in photo(k + 1, 74, 74).opacity(e(Double(k) * 0.18, Double(k) * 0.18 + 0.2)).position(x: 54 + Double(k % 2) * 82, y: Y(96 + Double(k / 2) * 82)) }
            default: if p < 0.55 { keypad(Int(p * 9)) } else { title("Library"); ForEach(0..<4) { k in photo(k + 1, 74, 74).position(x: 54 + Double(k % 2) * 82, y: Y(96 + Double(k / 2) * 82)) }; FoldingDoors(closed: 1 - e(0.55, 0.95)) } }
    }
    @ViewBuilder private var eraseDemo: some View {
        switch step {
            case 0: setting("Emergency erase", "flame")
            case 1: keypad(Int(p * 7.5))
            default: if p < 0.35 { keypad(6) } else { VStack(spacing: 10) { FoldMark(size: 54); Text("Foldlatch").font(.system(size: 17, weight: .semibold, design: .serif)); pill("Make my vault", on: true) }.position(x: w / 2, y: Y(130)).opacity(e(0.4, 0.75)); FoldingDoors(closed: 1 - e(0.35, 0.6)) } }
    }
    @ViewBuilder private var attemptsDemo: some View {
        switch step {
            case 0: setting("Break-in log", "person.crop.rectangle")
            case 1: keypad(Int(p * 7)).offset(x: 8 * sin(p * 60) * hump(0.6, 0.85)); Color.white.opacity(hump(0.75, 0.95) * 0.8)
            default: title("Break-in log"); card(160, 110) { HStack(spacing: 12) { Image(systemName: "person.crop.square.fill").font(.system(size: 48)).foregroundStyle(Color.tint(0).back); VStack(alignment: .leading, spacing: 6) { Text("Wrong PIN").font(.system(size: 12, weight: .semibold)); Text("Today, 18:02").font(.system(size: 10)) } } }.scaleEffect(0.8 + 0.2 * e(0.1, 0.4)).opacity(e(0.1, 0.4)).position(x: w / 2, y: Y(120)) }
    }
    @ViewBuilder private var disguiseDemo: some View {
        switch step {
        case 0: title("Cover"); ForEach(Array([("Foldlatch", "AppIconPreview"), ("Calculator", "IconSumsPreview"), ("Notes", "IconNotesPreview"), ("Stopwatch", "IconTimerPreview")].enumerated()), id: \.offset) { k, c in card(164, 40) { HStack(spacing: 8) { Image(c.1).resizable().frame(width: 26, height: 26).clipShape(.rect(cornerRadius: 6)); Text(c.0).font(.system(size: 11, weight: .medium)); Spacer(); if (k == 1 && p > 0.55) || (k == 0 && p <= 0.55) { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Color.coral) } }.padding(.horizontal, 10) }.position(x: w / 2, y: Y(70 + Double(k) * 48)) }; finger(150, 240, 120, 118, 0.1, 0.45)
        case 1: photo(3, w, h); ForEach(0..<8) { k in RoundedRectangle(cornerRadius: 9).fill(.white.opacity(0.35)).frame(width: 32, height: 32).position(x: 32 + Double(k % 4) * 42, y: Y(150 + Double(k / 4) * 44)) }
            ZStack { Image("AppIconPreview").resizable().opacity(1 - e(0.35, 0.6)); Image("IconSumsPreview").resizable().opacity(e(0.35, 0.6)) }.frame(width: 64, height: 64).clipShape(.rect(cornerRadius: 15)).rotation3DEffect(.degrees(180 * e(0.3, 0.65)), axis: (0, 1, 0)).position(x: 53, y: Y(76))
        default: keypad(Int(min(4, p * 7)), cover: true); FoldMark(size: 90).position(x: w / 2, y: Y(h / 2)).opacity(e(0.7, 0.85)); finger(143, 200, 143, 234, 0.4, 0.62) }
    }
    @ViewBuilder private var pdfDemo: some View {
        let page = card(132, 176) { VStack(alignment: .leading, spacing: 8) { bar(96, 0.5); bar(110); bar(84); bar(104); Spacer(); bar(60) }.padding(14) }
        switch step {
        case 0: title("PDF"); ForEach(0..<3) { k in photo(k + 2, 46, 60).rotationEffect(.degrees(Double(k - 1) * 8 * (1 - e(0.4, 0.8)))).position(x: w / 2 + Double(k - 1) * 52 * (1 - e(0.4, 0.8)), y: Y(130)).opacity(1 - e(0.6, 0.85)) }; page.position(x: w / 2, y: Y(140)).opacity(e(0.6, 0.85))
        case 1: page.position(x: w / 2, y: Y(140)); Path { q in q.move(to: CGPoint(x: 70, y: 200)); for x in stride(from: 0.0, through: 60 * e(0.1, 0.7), by: 2) { q.addLine(to: CGPoint(x: 70 + x, y: 200 - 8 * sin(x / 5) - x * 0.1)) } }.stroke(Color(red: 0.1, green: 0.16, blue: 0.4), style: .init(lineWidth: 2.4, lineCap: .round, lineJoin: .round)); pill("Signature", "signature").position(x: w / 2, y: Y(248))
        default: page.position(x: w / 2, y: Y(130)).opacity(1 - e(0.5, 0.7) * 0.5); Image(systemName: "lock.fill").font(.system(size: 40)).foregroundStyle(Color.coral).scaleEffect(e(0.1, 0.4)).position(x: w / 2, y: Y(130)); pill("Saved to your vault", "checkmark").position(x: w / 2, y: Y(240)).opacity(e(0.5, 0.7)) }
    }
    @ViewBuilder private var smallerDemo: some View {
        let k = e(0.15, 0.75)
        switch step {
        case 0: title("Photos"); grid([1, 3], ticks: e(0.2, 0.4)); finger(40, 230, 100, 96, 0, 0.3)
        case 1: title("Smaller copies"); ForEach(Array(["Under 200 KB", "Under 500 KB", "Under 1 MB"].enumerated()), id: \.offset) { n, t in card(160, 36) { HStack { Text(t).font(.system(size: 11, weight: .medium)); Spacer(); if n == 1, p > 0.5 { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Color.coral) } }.padding(.horizontal, 12) }.position(x: w / 2, y: Y(80 + Double(n) * 46)) }; finger(150, 240, 120, 126, 0.1, 0.45)
        default: photo(2, 140 - 60 * k, 140 - 60 * k).position(x: w / 2, y: Y(118)); Text(String(format: "%.1f MB", 4.2 - 3.8 * k)).font(.system(size: 18, weight: .semibold, design: .rounded)).monospacedDigit().position(x: w / 2, y: Y(216)); pill("JPEG").position(x: w / 2, y: Y(248)).opacity(e(0.6, 0.8)) }
    }
    @ViewBuilder private var slowDemo: some View {
        switch step {
            case 0: setting("Slow down big changes", "hourglass")
            default: title(step == 1 ? "Change PIN" : "Waiting"); Circle().stroke(Color.ink.opacity(0.12), lineWidth: 10).frame(width: 110).position(x: w / 2, y: Y(118)); Circle().trim(from: 0, to: step == 1 ? 1 - 0.25 * p : 0.75 * (1 - e(0.6, 0.8))).stroke(Color.coral, style: .init(lineWidth: 10, lineCap: .round)).rotationEffect(.degrees(-90)).frame(width: 110).position(x: w / 2, y: Y(118)); Text(step == 1 ? "\(60 - Int(p * 15)) min" : p > 0.65 ? "Stopped" : "45 min").font(.system(size: 17, weight: .semibold)).position(x: w / 2, y: Y(118)); if step == 2 { pill("Cancel the wait").position(x: w / 2, y: Y(220)); finger(150, 160, w / 2, 220) } }
    }
    @ViewBuilder private var voiceDemo: some View {
        switch step {
        case 0:
            title("Voice note")
            HStack(spacing: 3) { ForEach(0..<22, id: \.self) { k in Capsule().fill(Color.coral.opacity(0.5)).frame(width: 3, height: 6 + 40 * abs(sin(Double(k) * 0.7 + p * 9)) * e(0.15, 0.3)) } }.position(x: w / 2, y: Y(110))
            Text(String(format: "00:%02d", Int(p * 12))).font(.system(size: 22, weight: .light, design: .rounded)).monospacedDigit().position(x: w / 2, y: Y(166))
            RoundedRectangle(cornerRadius: p > 0.15 ? 6 : 20).fill(Color.coral).frame(width: p > 0.15 ? 22 : 40, height: p > 0.15 ? 22 : 40).position(x: w / 2, y: Y(222))
            finger(150, 260, w / 2, 222, 0, 0.12)
        case 1:
            title("Sealing")
            Image(systemName: "waveform").font(.system(size: 34)).foregroundStyle(Color.coral).position(x: w / 2, y: Y(96)).opacity(1 - e(0.3, 0.6))
            Image(systemName: "lock.fill").font(.system(size: 34)).foregroundStyle(Color.coral).position(x: w / 2, y: Y(96)).opacity(e(0.3, 0.6))
            card(164, 52) { Text("“Call the landlord about the deposit on Friday.”").font(.system(size: 10)).multilineTextAlignment(.center).padding(8) }.position(x: w / 2, y: Y(180)).opacity(e(0.55, 0.85))
        default:
            title("Search")
            card(164, 30) { HStack(spacing: 5) { Image(systemName: "magnifyingglass"); Text("landlord".prefix(Int(8 * e(0.05, 0.4)))); Spacer() }.font(.system(size: 11)).padding(.horizontal, 10) }.position(x: w / 2, y: Y(64))
            card(164, 44) { HStack(spacing: 8) { Image(systemName: "waveform").foregroundStyle(Color.coral); VStack(alignment: .leading, spacing: 1) { Text("Voice note").font(.system(size: 10, weight: .semibold)); Text("…call the landlord…").font(.system(size: 9)).foregroundStyle(Color.inkSoft) }; Spacer() }.padding(.horizontal, 10) }.position(x: w / 2, y: Y(120)).opacity(e(0.45, 0.7))
        }
    }
    @ViewBuilder private var expiringDemo: some View {
        switch step {
        case 0:
            title("Scan")
            RoundedRectangle(cornerRadius: 8).fill(Color.tint(1).front.opacity(0.9)).frame(width: 140, height: 92).overlay(alignment: .bottom) { VStack(spacing: 2) { ForEach(0..<2) { _ in Text("P<UTO<<<<<<<<<<<<<<<").font(.system(size: 7, design: .monospaced)).foregroundStyle(.white.opacity(0.85)) } }.padding(.bottom, 6) }.position(x: w / 2, y: Y(120))
            RoundedRectangle(cornerRadius: 10).strokeBorder(Color.coral, style: .init(lineWidth: 2, dash: [6, 4])).frame(width: 156, height: 108).position(x: w / 2, y: Y(120)).opacity(e(0.1, 0.4))
            Rectangle().fill(Color.coral.opacity(0.7)).frame(width: 140, height: 2).position(x: w / 2, y: Y(78 + 84 * e(0.3, 0.9)))
        case 1:
            title("Passport")
            card(164, 52) { VStack(spacing: 3) { Text("Ends 15 April 2032").font(.system(size: 12, weight: .semibold)); Text("Read on this phone").font(.system(size: 9)).foregroundStyle(Color.inkSoft) } }.position(x: w / 2, y: Y(110)).scaleEffect(0.9 + 0.1 * e(0.1, 0.4)).opacity(e(0.05, 0.3))
            pill("Remind me", "bell", on: p > 0.55).position(x: w / 2, y: Y(190))
            finger(150, 240, w / 2, 190, 0.35, 0.6)
        default:
            title("Expiring")
            ForEach(0..<3) { k in
                card(164, 38) { HStack { Image(systemName: "calendar").font(.system(size: 12)).foregroundStyle(k == 0 ? Color.orange : Color.coral); VStack(alignment: .leading, spacing: 1) { Text(["Driving licence", "Passport", "Card"][k]).font(.system(size: 10, weight: .semibold)); Text(["Ends in 21 days", "Ends in 5 years", "Ends in 2 years"][k]).font(.system(size: 9)).foregroundStyle(k == 0 ? Color.orange : Color.inkSoft) }; Spacer() } }.position(x: w / 2, y: Y(70 + Double(k) * 46))
            }
            card(168, 40) { HStack(spacing: 6) { Image(systemName: "bell.fill").font(.system(size: 11)).foregroundStyle(Color.coral); Text("A date you saved is in 21 days.").font(.system(size: 9)) } }.position(x: w / 2, y: Y(226 - 20 * e(0.3, 0.6))).opacity(e(0.3, 0.6))
        }
    }
    @ViewBuilder private var travelDemo: some View {
        let albums: [(String, Bool)] = [("Trips", true), ("Family", false), ("Work", true)]
        switch step {
        case 0: setting("Travel mode", "airplane.departure")
        case 1:
            title("Travel mode")
            ForEach(Array(albums.enumerated()), id: \.offset) { n, a in
                let on = a.1 && p > 0.3 + Double(n) * 0.12
                card(164, 34) { HStack { Text(a.0).font(.system(size: 11, weight: .medium)); Spacer(); Capsule().fill(on ? Color.coral : Color.ink.opacity(0.15)).frame(width: 30, height: 18).overlay(alignment: on ? .trailing : .leading) { Circle().fill(.white).padding(2) } } }.position(x: w / 2, y: Y(70 + Double(n) * 42))
            }
            pill("Leave them behind", "airplane.departure", on: p > 0.75).position(x: w / 2, y: Y(220))
            finger(150, 250, w / 2, 220, 0.6, 0.85)
        default:
            title("Left behind")
            let gone = e(0.05, 0.45)
            ForEach(0..<2) { k in photo(k, 54, 54).position(x: w / 2 - 32 + Double(k) * 64, y: Y(96 - gone * 40)).opacity(1 - gone).scaleEffect(1 - gone * 0.4) }
            Image(systemName: "lock.fill").font(.system(size: 30)).foregroundStyle(Color.coral).position(x: w / 2, y: Y(104)).opacity(gone).scaleEffect(0.6 + gone * 0.4)
            card(164, 44) { VStack(spacing: 3) { Text("1 album, 2 items, 4 records").font(.system(size: 10, weight: .semibold)); Text("Only your recovery key opens them").font(.system(size: 9)).foregroundStyle(Color.inkSoft) } }.position(x: w / 2, y: Y(170)).opacity(e(0.4, 0.7))
            pill("Bring them back", "airplane.arrival", on: false).position(x: w / 2, y: Y(230)).opacity(e(0.6, 0.85))
        }
    }
    @ViewBuilder private var breachDemo: some View {
        switch step {
        case 0:
            title("Password check")
            card(164, 40) { HStack { Text("Watch for breached sites").font(.system(size: 10, weight: .medium)); Spacer(); Capsule().fill(p > 0.6 ? Color.coral : Color.ink.opacity(0.15)).frame(width: 30, height: 18).overlay(alignment: p > 0.6 ? .trailing : .leading) { Circle().fill(.white).frame(width: 14).padding(2) } } }.position(x: w / 2, y: Y(120))
            finger(150, 230, w / 2 + 60, 120, 0.2, 0.55)
        case 1:
            title("Comparing on this phone")
            ForEach(0..<4) { k in let on = e(0.1 + Double(k) * 0.15, 0.3 + Double(k) * 0.15)
                card(164, 30) { HStack(spacing: 6) { Image(systemName: "globe").font(.system(size: 10)).foregroundStyle(Color.inkSoft); Text(["shop.example", "mail.example", "forum.example", "bank.example"][k]).font(.system(size: 10)); Spacer(); Image(systemName: k == 2 ? "exclamationmark.triangle.fill" : "checkmark").font(.system(size: 10)).foregroundStyle(k == 2 ? Color.coral : .green).opacity(on) } }.position(x: w / 2, y: Y(70 + Double(k) * 40))
            }
        default:
            title("forum.example")
            card(172, 96) { VStack(alignment: .leading, spacing: 10) { Label("Forum was breached", systemImage: "exclamationmark.shield"); Label("Change password on the site", systemImage: "safari"); Label("I’ve already changed this password", systemImage: "checkmark") }.font(.system(size: 9.5, weight: .medium)).foregroundStyle(Color.coral).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8) }.position(x: w / 2, y: Y(116)).scaleEffect(0.9 + 0.1 * e(0, 0.4))
            finger(150, 240, w / 2, 116, 0.35, 0.7)
        }
    }
    @ViewBuilder private var trustedDemo: some View {
        switch step {
        case 0:
            title("Ana")
            card(170, 36) { HStack(spacing: 6) { Image(systemName: "person.badge.shield.checkmark").foregroundStyle(Color.coral); Text("Make them my trusted contact").font(.system(size: 10, weight: .medium)); Spacer() } }.position(x: w / 2, y: Y(120))
            finger(150, 230, w / 2, 120, 0.25, 0.6)
        case 1:
            title("Trusted contact")
            card(170, 34) { HStack { Text("Time to refuse").font(.system(size: 10)); Spacer(); Text(p > 0.4 ? "7 days" : "2 days").font(.system(size: 10, weight: .semibold)).foregroundStyle(Color.coral) } }.position(x: w / 2, y: Y(90))
            let seal = e(0.5, 0.85)
            Image(systemName: "key.fill").font(.system(size: 26)).foregroundStyle(Color.ink).position(x: w / 2, y: Y(160)).opacity(1 - seal)
            Image(systemName: "lock.shield.fill").font(.system(size: 30)).foregroundStyle(Color.coral).position(x: w / 2, y: Y(160)).opacity(seal).scaleEffect(0.6 + 0.4 * seal)
            Text("Sealed for Ana alone").font(.system(size: 10)).foregroundStyle(Color.inkSoft).position(x: w / 2, y: Y(200)).opacity(seal)
        default:
            title("Emergency access")
            card(170, 60) { VStack(spacing: 4) { Text("Ana will get your key in 7 days").font(.system(size: 10, weight: .semibold)); Text("unless you refuse").font(.system(size: 9)).foregroundStyle(Color.inkSoft) } }.position(x: w / 2, y: Y(110))
            HStack(spacing: 10) { pill("Refuse", "hand.raised", on: p > 0.6); pill("Allow it", on: false) }.position(x: w / 2, y: Y(190))
        }
    }
    @ViewBuilder private var checkupDemo: some View {
        let score = step == 0 ? 0 : step == 1 ? 50 * e(0.1, 0.7) : 50 + 25 * e(0.35, 0.75)
        switch step {
        case 0: setting("Security check-up", "checkmark.seal")
        default:
            title("Security check-up")
            ZStack { Circle().stroke(Color.ink.opacity(0.1), lineWidth: 9); Circle().trim(from: 0, to: score / 100).stroke(Color.coral, style: .init(lineWidth: 9, lineCap: .round)).rotationEffect(.degrees(-90)); Text("\(Int(score))").font(.system(size: 26, weight: .semibold, design: .serif)).monospacedDigit() }.frame(width: 84, height: 84).position(x: w / 2, y: Y(98))
            ForEach(0..<2) { k in let fixed = step == 2 && k == 0 && p > 0.4
                card(164, 36) { HStack(spacing: 8) { Image(systemName: fixed ? "checkmark.circle.fill" : "exclamationmark.circle.fill").font(.system(size: 14)).foregroundStyle(fixed ? Color.green : Color.coral); Text(["Make a backup", "Set an erase PIN"][k]).font(.system(size: 11, weight: .medium)); Spacer(); Image(systemName: "chevron.right").font(.system(size: 9)).foregroundStyle(.secondary) }.padding(.horizontal, 10) }.position(x: w / 2, y: Y(172 + Double(k) * 44)) }
            if step == 2 { finger(150, 250, 90, 172, 0, 0.25) }
        }
    }
    @ViewBuilder private var activityDemo: some View {
        let rows: [(String, String, Bool)] = [("Screenshot taken", "camera.viewfinder", true), ("Shared by link", "link", false), ("2 items deleted", "trash", true), ("PIN changed", "key", true)]
        switch step {
        case 0: setting("Activity", "list.bullet.rectangle")
        default:
            title("Activity")
            card(164, 30) { HStack(spacing: 6) { Image(systemName: "checkmark.seal").foregroundStyle(Color.coral); Text("This record is whole") }.font(.system(size: 10, weight: .medium)) }.position(x: w / 2, y: Y(62))
            let shown = step == 2 && p > 0.35 ? rows.filter(\.2) : rows
            ForEach(Array(shown.enumerated()), id: \.element.0) { n, r in card(164, 32) { HStack(spacing: 8) { Image(systemName: r.1).font(.system(size: 11)).foregroundStyle(r.2 ? Color.orange : Color.coral).frame(width: 16); Text(r.0).font(.system(size: 10, weight: .medium)); Spacer(); Text("\(9 + n):1\(n)").font(.system(size: 9)).foregroundStyle(.secondary) }.padding(.horizontal, 10) }.position(x: w / 2, y: Y(98 + Double(n) * 35)).opacity(step == 1 ? e(Double(n) * 0.15, Double(n) * 0.15 + 0.25) : 1) }.animation(.easeInOut(duration: 0.35), value: shown.count)
            if step == 2 { pill("Only what’s worth a look", "line.3.horizontal.decrease", on: p > 0.35).position(x: w / 2, y: Y(246)); finger(150, 200, w / 2, 246, 0, 0.3) }
        }
    }
    @ViewBuilder private var recoveryDemo: some View {
        let sheet = card(140, 150) { VStack(spacing: 8) { Text("Recovery key").font(.system(size: 12, weight: .semibold, design: .serif)); ForEach(0..<4) { k in Text(["K7QX-M2", "9TRB-4H", "PLWN-83", "C6VD-1Z"][k]).font(.system(size: 12, design: .monospaced)).opacity(step == 0 ? e(Double(k) * 0.2, Double(k) * 0.2 + 0.2) : 1) } } }; switch step { case 0: sheet.position(x: w / 2, y: Y(125)); Image(systemName: "pencil").font(.system(size: 28)).position(x: 70 + 60 * (p * 4).truncatingRemainder(dividingBy: 1), y: Y(100 + 24 * Double(Int(p * 3.99)))); case 1: Image(systemName: "archivebox.fill").font(.system(size: 80)).foregroundStyle(Color.tint(1).back).position(x: w / 2, y: Y(180)); sheet.scaleEffect(1 - 0.75 * e(0.1, 0.7)).opacity(1 - e(0.6, 0.75)).position(x: w / 2, y: Y(90 + 70 * e(0.1, 0.7))); default: done("Your key works") }
    }
    @ViewBuilder private var backupDemo: some View {
        switch step { case 0: title("Choose folder"); rows(3); finger(150, 230, 90, 118); case 1: photo(0, 60, 60).position(x: w / 2, y: Y(70)).opacity(1 - e(0.3, 0.5)); Image(systemName: "lock.doc.fill").font(.system(size: 40)).foregroundStyle(Color.coral).position(x: w / 2, y: Y(70 + 100 * e(0.5, 0.9))).opacity(e(0.3, 0.5)); Image(systemName: "externaldrive.fill").font(.system(size: 60)).foregroundStyle(Color.tint(3).back).position(x: w / 2, y: Y(214)); default: done("Your backup opens") }
    }
    @ViewBuilder private var siriDemo: some View {
        switch step { case 0: photo(3, w, h); ForEach(0..<8) { k in RoundedRectangle(cornerRadius: 9).fill(.white.opacity(0.35)).frame(width: 32, height: 32).position(x: 32 + Double(k % 4) * 42, y: Y(150 + Double(k / 4) * 44)) }; FoldedSheet(fold: 16, radius: 14).fill(Color.night).frame(width: 74, height: 74).overlay { FoldMark(size: 40) }.scaleEffect(e(0.2, 0.5)).position(x: 53, y: Y(76)); case 1: photo(3, w, h); Text("Lock my vault").font(.system(size: 14, weight: .semibold)).padding(12).background(.white, in: .capsule).foregroundStyle(.black).position(x: w / 2, y: Y(90)).opacity(e(0.1, 0.3)); Circle().fill(AngularGradient(colors: [.blue, .purple, .orange, .blue], center: .center)).frame(width: 44 + 14 * hump(0.1, 0.9)).blur(radius: 3).position(x: w / 2, y: Y(222)); default: Image(systemName: "faceid").font(.system(size: 56)).foregroundStyle(Color.coral).position(x: w / 2, y: Y(100)); HStack(spacing: 10) { ForEach(0..<6) { k in Circle().fill(Double(k) < p * 8 ? Color.coral : Color.ink.opacity(0.15)).frame(width: 11) } }.position(x: w / 2, y: Y(180)) }
    }
    @ViewBuilder private var helpDemo: some View {
        switch step { case 0: title("Get help"); rows(2, 90); finger(140, 230, 90, 90); case 1: title("Right now"); ForEach(Array([("xmark", "Don’t pay"), ("camera", "Keep the messages"), ("person.2", "Tell someone")].enumerated()), id: \.offset) { k, v in card(158, 38) { HStack { Image(systemName: v.0).foregroundStyle(Color.coral); Text(v.1).font(.system(size: 12, weight: .medium)); Spacer() }.padding(.horizontal, 12) }.opacity(e(Double(k) * 0.22, Double(k) * 0.22 + 0.22)).position(x: w / 2, y: Y(86 + Double(k) * 48)) }; default: done("You’re not alone in this", "heart.fill") }
    }
}

/// The pickers that lead to a tool, shared by Tools and the Guide.
@MainActor enum Picks {
    static var clip: some View { InPlus(perk: .clip) { VaultPicker(title: "Clip", hint: "Choose 2 to 20 photos and videos.", range: 2...20, fits: { $0.kind != .document }) { ClipView(items: $0) } } }
    static var pdf: some View { InPlus(perk: .pdf) { VaultPicker(title: "PDF", hint: "Choose photos, PDFs, or Word, Excel and PowerPoint files, up to 40. They become one PDF, in the order shown.", range: 1...40, fits: { $0.kind == .photo || $0.utType.conforms(to: .pdf) || PDFWork.isOffice($0.utType) }) { PDFStudio(items: $0) } } }
    static var mark: some View { VaultPicker(title: "Mark a copy", hint: "Choose a photo of the document.", range: 1...1, fits: { $0.kind == .photo }) { MarkView(item: $0[0]) } }
    static var video: some View { InPlus(perk: .video) { VaultPicker(title: "Edit a video", hint: "Choose a video.", range: 1...1, fits: { $0.kind == .video }) { VideoStudio(item: $0[0]) } } }
}
