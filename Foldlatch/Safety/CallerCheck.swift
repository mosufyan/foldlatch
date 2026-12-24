import CoreImage.CIFilterBuiltins
import CryptoKit
import SwiftUI

/// Two people who met in person can prove who they are on a call. A cloned voice doesn't know the words.
struct KnownPerson: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    let secret: Data
    /// Whether this phone showed the code. The two sides have different words, so hearing one side's never gives away the other's.
    let showed: Bool
    var made = Date.now

    static let period = 60
    static let words = "acorn amber anchor apple april arrow aspen atlas autumn bacon badge bagel balloon bamboo banjo barley basket beacon beaver berry bicycle birch biscuit blanket blossom bonfire bottle branch bridge bronze bubble bucket butter button cabin cactus camel camera candle canoe canyon carpet carrot castle cedar cello cherry chimney cinnamon circus clover cobalt coconut comet compass copper coral cotton cradle crayon cricket crystal curtain daisy dancer desert diamond dolphin donkey dragon drummer eagle easel echo ember engine falcon feather fiddle flamingo flannel forest fossil fountain garden garlic gazelle ginger glacier goblet granite guitar hammer harbor harvest hazel helmet honey hornet iceberg igloo indigo island ivory jacket jaguar jasmine jelly jigsaw jungle kayak kettle kitten ladder lagoon lantern lemon leopard library lilac lizard lobster magnet mango maple marble meadow melon mirror mitten monkey mosaic muffin mustard napkin nectar needle nickel noodle nutmeg oatmeal ocean olive onion orange orchard orchid otter oyster paddle palace panda paper parade parrot parsley peach peanut pebble pelican pencil penguin pepper piano pigeon pillow pilot pine planet plum pocket pony poppy potato prairie puddle puffin pumpkin puppet puzzle quartz quilt rabbit raccoon radish raisin raven ribbon river robin rocket rooster saddle saffron salmon sandal sapphire satin scarf seashell shadow silver skylark snowman spider spinach sponge squirrel stable starfish sugar sunset swallow tadpole tango teapot temple thimble thistle thunder tiger timber toffee tomato trumpet tulip tunnel turnip turtle umbrella valley vanilla velvet violet violin walnut walrus waterfall whale whisker willow window winter wizard yogurt zebra".split(separator: " ").map(String.init)

    /// Three words for this minute: about fifteen million possibilities, and a guess is only good once.
    static func words(_ secret: Data, showing: Bool, at date: Date) -> [String] {
        var m = Data("foldlatch/1/caller/".utf8); m.append(showing ? 1 : 0); m.appendInt(UInt64(max(0, date.timeIntervalSince1970)) / UInt64(period))
        let d = Data(HMAC<SHA256>.authenticationCode(for: m, using: SymmetricKey(data: secret)))
        return (0..<3).map { words[Int(d.int(at: $0 * 4, as: UInt32.self)) % words.count] }
    }
    func theirs(_ d: Date = .now) -> [String] { Self.words(secret, showing: !showed, at: d) }
    func mine(_ d: Date = .now) -> [String] { Self.words(secret, showing: showed, at: d) }

    private static let start = "foldlatch-person:"
    static func text(_ secret: Data) -> String { start + secret.base64URL }
    static func secret(_ text: String) -> Data? { guard text.hasPrefix(start), let d = Data(base64URL: String(text.dropFirst(start.count))), d.count == 32 else { return nil }; return d }
}

struct PeopleView: View {
    @Environment(VaultStore.self) private var store
    @State private var adding = false
    @State private var failure: Failure?
    private var people: [KnownPerson] { (store.index.people ?? []).sorted { $0.name.localizedCompare($1.name) == .orderedAscending } }
    var body: some View {
        PaperForm {
            Section { Text("Scammers can copy a voice from a few seconds of video. Pair with someone while you’re together. Later, if a call worries you, ask for their three words.").font(.subheadline) }
            if !people.isEmpty { Section("People you’ve met") { ForEach(people) { p in NavigationLink { PersonView(id: p.id) } label: { Label(p.name, systemImage: "person.wave.2") } } } }
            Section { Button("Pair with someone", systemImage: "plus") { adding = true } } footer: { Text("Both of you need Foldlatch. If they don’t have it, agree on a secret phrase in person and keep it in a note.") }
        }.paperBackground().navigationTitle("Is it really you?").navigationBarTitleDisplayMode(.inline).sheet(isPresented: $adding) { PairView() }.failureAlert($failure)
    }
}

struct PersonView: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    @State private var telling = false
    @State private var dropping = false
    @State private var failure: Failure?
    var body: some View {
        if let p = store.index.people?.first(where: { $0.id == id }) {
            PaperForm {
                TimelineView(.periodic(from: .now, by: 1)) { t in
                    let left = KnownPerson.period - Int(t.date.timeIntervalSince1970) % KnownPerson.period
                    VStack(spacing: 14) {
                        Text("Ask \(p.name) for their words").font(.headline)
                        Text(p.theirs(t.date).joined(separator: " ")).font(.display(.title)).multilineTextAlignment(.center).contentTransition(.opacity).privacySensitive().accessibilityIdentifier("their-words")
                        ProgressView(value: Double(left), total: Double(KnownPerson.period)).tint(.coral).accessibilityHidden(true); Text("New words in \(left) seconds").font(.caption).monospacedDigit().foregroundStyle(Color.inkSoft)
                    }.frame(maxWidth: .infinity).padding(.vertical, 12)
                }
                Section { Text("Don’t read these out. If what they say doesn’t match, hang up and call them on a number you already have.") }
                Section { if telling { TimelineView(.periodic(from: .now, by: 1)) { t in LabeledContent("Your words", value: p.mine(t.date).joined(separator: " ")).privacySensitive().accessibilityIdentifier("my-words") } } else { Button("Show my words") { telling = true } } } footer: { Text("Only after their words matched, if they want to check you too.") }
                Section { Button("Remove \(p.name)", role: .destructive) { dropping = true } } footer: { Text("Paired \(p.made.formatted(date: .long, time: .omitted))") }
            }.paperBackground().navigationTitle(p.name).navigationBarTitleDisplayMode(.inline).failureAlert($failure)
            .confirmationDialog("Remove \(p.name)?", isPresented: $dropping, titleVisibility: .visible) { Button("Remove", role: .destructive) { do { try store.update { $0.people?.removeAll { $0.id == id } }; dismiss() } catch { failure = .init(error) } } } message: { Text("You’d have to meet again to pair.") }
        }
    }
}

struct PairView: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var secret = Data.random(32)
    @State private var showing = false
    @State private var scanning = false
    @State private var failure: Failure?
    private var ready: Bool { !name.trimmingCharacters(in: .whitespaces).isEmpty }
    var body: some View {
        NavigationStack {
            PaperForm {
                Section { TextField("Their name", text: $name).accessibilityIdentifier("person-name") } footer: { Text("Do this only when you’re in the same room. Anyone who photographs the code could copy it.") }
                if showing {
                    Section { VStack(spacing: 14) { if let i = Self.image(KnownPerson.text(secret)) { Image(uiImage: i).interpolation(.none).resizable().scaledToFit().frame(maxWidth: 240).padding(14).background(.white, in: .rect(cornerRadius: 16)).accessibilityLabel("Pairing code") }; Text("Let them scan this. Then check that their screen shows:").multilineTextAlignment(.center)
                        TimelineView(.periodic(from: .now, by: 1)) { t in Text(KnownPerson.words(secret, showing: true, at: t.date).joined(separator: " ")).font(.display(.title3)) } }.frame(maxWidth: .infinity) }
                    Button("It matches") { keep(secret, showed: true) }.buttonStyle(PrimaryButton()).listRowInsets(.init()).listRowBackground(Color.clear)
                } else {
                    Section { Button("Show a code", systemImage: "qrcode") { showing = true }; Button("Scan theirs", systemImage: "qrcode.viewfinder") { scanning = true } }.disabled(!ready)
                }
            }.paperBackground().navigationTitle("Pair with someone").navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } } }.failureAlert($failure)
            .fullScreenCover(isPresented: $scanning) { ScanSheet(hint: "Point at the code on their phone") { t in guard let s = KnownPerson.secret(t) else { return false }; keep(s, showed: false); return true } }
        }
    }
    private func keep(_ s: Data, showed: Bool) {
        let p = KnownPerson(name: name.plain(60), secret: s, showed: showed)
        do { try store.update { x in x.people = (x.people ?? []).filter { $0.secret != s } + [p] }; Haptic.crease(); dismiss() } catch { failure = .init(error) }
    }
    static func image(_ s: String) -> UIImage? {
        let f = CIFilter.qrCodeGenerator(); f.message = Data(s.utf8); f.correctionLevel = "M"
        return f.outputImage.flatMap { CIContext().createCGImage($0.transformed(by: .init(scaleX: 10, y: 10)), from: $0.extent.applying(.init(scaleX: 10, y: 10))) }.map { UIImage(cgImage: $0) }
    }
}
