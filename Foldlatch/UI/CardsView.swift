import LocalAuthentication
import SwiftUI
import VisionKit

/// Asks for the face again before money details are shown or copied, so an unlocked phone left on a table isn't enough.
/// Phones without Face ID or Touch ID set up rely on the vault's lock.
enum Reauth {
    static func ask(_ why: String) async -> Bool {
        let c = LAContextFactory.make(why); var e: NSError?
        if c.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &e) { return (try? await c.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: why)) == true }
        if skips(e?.code) { return true }
        // No Face ID: the phone's passcode instead. Only a phone with no passcode at all has nothing to ask.
        let p = LAContext(); var pe: NSError?
        guard p.canEvaluatePolicy(.deviceOwnerAuthentication, error: &pe) else { return skips(pe?.code) }
        return (try? await p.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: why)) == true
    }
    /// Failing on purpose until Face ID shuts off must not open anything, so then the phone's passcode is needed.
    /// Only a phone with no passcode at all has nothing to ask. Without Face ID set up, the passcode is asked for instead.
    static func skips(_ code: Int?) -> Bool { code == LAError.passcodeNotSet.rawValue
    }
}
extension PrivateRecord { var isMoney: Bool { kind == .card || kind == .bank } }

/// A card or account drawn as a folded sheet. Shows only the last four digits.
struct MoneyCard: View {
    let record: PrivateRecord
    var number: String?
    private var raw: String { record.kind == .card ? record.value("Number") : record.value("Account number").isEmpty ? record.value("IBAN") : record.value("Account number") }
    private var name: String { record.value(record.kind == .card ? "Name on card" : "Name on account") }
    var body: some View {
        let t = Color.tint(record.tint ?? (record.kind == .card ? 4 : 3)), late = record.expires.map { $0 < .now } ?? false
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) { Text(record.title.isEmpty ? record.kind.title : record.title).font(.display(.title3)).lineLimit(1); Text(record.kind == .bank ? "Bank account" : record.value("Type").isEmpty ? "Card" : "\(record.value("Type")) card").font(.caption.weight(.medium)).opacity(0.85) }
                Spacer(minLength: 34)
            }
            Spacer(minLength: 14)
            if record.kind == .card { RoundedRectangle(cornerRadius: 5).fill(.white.opacity(0.35)).overlay { HStack(spacing: 5) { ForEach(0..<3) { _ in Capsule().fill(.white.opacity(0.5)).frame(width: 1.5) } }.padding(.vertical, 5) }.frame(width: 36, height: 26).padding(.bottom, 8).accessibilityHidden(true) }
            Text(number ?? PaymentTools.masked(raw)).font(.system(.title3, design: .monospaced, weight: .medium)).minimumScaleFactor(0.6).lineLimit(1).privacySensitive()
            HStack(alignment: .lastTextBaseline) {
                Text(name).font(.caption).lineLimit(1); Spacer()
                if record.kind == .card, !record.value("Expires").isEmpty { Text(late ? "Expired" : record.value("Expires")).font(.caption.monospacedDigit().weight(late ? .bold : .regular)) }
                if record.kind == .card, let n = PaymentTools.network(raw) { Text(n).font(.caption.weight(.semibold)).padding(.leading, 8) }
            }.padding(.top, 6)
        }
        .foregroundStyle(.white).shadow(color: .black.opacity(0.25), radius: 1, y: 1).padding(20).frame(maxWidth: .infinity, minHeight: 196, alignment: .topLeading)
        .background { ZStack { FoldedSheet(fold: 34, radius: 20).fill(LinearGradient(colors: [t.back, t.back.mix(with: .black, by: 0.38)], startPoint: .topLeading, endPoint: .bottomTrailing))
            // The crease down the middle, as on every folded sheet in the app.
            LinearGradient(stops: [.init(color: .white.opacity(0.09), location: 0), .init(color: .white.opacity(0.02), location: 0.499), .init(color: .black.opacity(0.10), location: 0.5), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing).clipShape(FoldedSheet(fold: 34, radius: 20))
            FoldFlap(fold: 34).fill(t.front) }.shadow(color: .black.opacity(0.22), radius: 12, y: 7) }
        .accessibilityElement(children: .ignore).accessibilityLabel("\(record.title.isEmpty ? record.kind.title : record.title), \(record.kind == .bank ? "bank account" : "\(record.value("Type")) card") ending in \(raw.count >= 8 ? raw.suffix(4).map(String.init).joined(separator: " ") : "hidden")\(late ? ", expired" : "")")
    }
}

struct CardsView: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var editing: PrivateRecord?
    private func all(_ k: PrivateRecord.Kind) -> [PrivateRecord] { store.index.records.filter { $0.kind == k && $0.archived != true }.sorted { ($0.favorite == true ? 0 : 1, $0.title.lowercased()) < ($1.favorite == true ? 0 : 1, $1.title.lowercased()) } }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                if all(.card).isEmpty, all(.bank).isEmpty {
                    EmptyFold(title: "Cards and accounts", message: "Keep credit cards, debit cards and bank details here. Only the last four digits show until you ask.").padding(.top, 30)
                    VStack(spacing: 12) { Button("Add a card") { editing = .blank(.card) }.buttonStyle(PrimaryButton()); Button("Add a bank account") { editing = .blank(.bank) }.frame(minHeight: 44) }.frame(maxWidth: 420).frame(maxWidth: .infinity)
                }
                section("Cards", all(.card)); section("Bank accounts", all(.bank))
            }.padding()
        }.foregroundStyle(Color.ink).paperBackground().navigationTitle("Cards and banking")
        .toolbar { Menu("Add", systemImage: "plus") { Button("Card", systemImage: "creditcard") { editing = .blank(.card) }; Button("Bank account", systemImage: "building.columns") { editing = .blank(.bank) } } }
        .sheet(item: $editing) { RecordEditor(record: $0) }
    }
    @ViewBuilder private func section(_ title: String, _ list: [PrivateRecord]) -> some View {
        if !list.isEmpty {
            Text(title).font(.display(.title2))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 290, maximum: 420), spacing: 18)], spacing: 18) {
                ForEach(list) { r in NavigationLink { RecordView(id: r.id) } label: { MoneyCard(record: r) }.buttonStyle(Lift())
                    .scrollTransition(.interactive, axis: .vertical) { [still] v, p in v.scaleEffect(still ? 1 : 1 - abs(p.value) * 0.06).rotation3DEffect(.degrees(still ? 0 : p.value * -10), axis: (1, 0, 0)).opacity(1 - abs(p.value) * 0.25) } }
            }
        }
    }
    private struct Lift: ButtonStyle { func makeBody(configuration c: Configuration) -> some View { c.label.scaleEffect(c.isPressed ? 0.97 : 1).animation(.spring(duration: 0.3), value: c.isPressed) } }
}
/// The way in from Records: the first two cards peeking out of a sheet.
struct CardsEntry: View {
    @Environment(VaultStore.self) private var store
    var body: some View {
        let list = store.index.records.filter { $0.isMoney && $0.archived != true }
        NavigationLink(value: RecordsView.Page.cards) { SheetCard { HStack(spacing: 16) {
            ZStack { ForEach(Array((list.isEmpty ? [4, 0] : list.prefix(3).map { $0.tint ?? ($0.kind == .card ? 4 : 3) }).enumerated()), id: \.offset) { n, t in FoldedSheet(fold: 9, radius: 5).fill(Color.tint(t).back).overlay { FoldFlap(fold: 9).fill(Color.tint(t).front) }.frame(width: 44, height: 29).rotationEffect(.degrees(Double(n) * 9 - 9)).offset(y: Double(n) * 3 - 3) } }.frame(width: 54, height: 46).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) { Text("Cards and banking").font(.headline); Text(list.isEmpty ? "Credit, debit and accounts" : .inflect("^[\(list.count) saved](inflect: true)")).font(.subheadline).foregroundStyle(Color.inkSoft) }; Spacer(); Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.inkSoft).accessibilityHidden(true)
        } } }.buttonStyle(.plain)
    }
}
/// The live preview, kind, colour and camera at the top of the editor.
struct MoneyEditorHeader: View {
    @Binding var record: PrivateRecord
    @State private var scanning = false
    var body: some View {
        Section {
            MoneyCard(record: record).listRowInsets(.init(top: 8, leading: 8, bottom: 8, trailing: 8))
            if record.kind == .card {
                Picker("Type", selection: .init(get: { record.value("Type") }, set: { record.set("Type", $0) })) { ForEach(["Credit", "Debit", "Prepaid"], id: \.self) { Text($0).tag($0) } }.pickerStyle(.segmented)
                if DataScannerViewController.isSupported { Button("Scan the card", systemImage: "camera.viewfinder") { scanning = true } }
            }
            HStack(spacing: 14) { ForEach(Array(Color.tints.enumerated()), id: \.offset) { n, t in Button { record.tint = n; Haptic.select() } label: { Circle().fill(t.back).frame(width: 30, height: 30).overlay { Circle().stroke(Color.ink, lineWidth: record.tint == n ? 2.5 : 0).padding(-4) }.frame(width: 44, height: 44) }.buttonStyle(.plain).accessibilityLabel(t.name).accessibilityAddTraits(record.tint == n ? .isSelected : []) } }
        }
        .fullScreenCover(isPresented: $scanning) { ScanSheet(hint: "Hold the card flat in view", text: true) { t in
            let r = PaymentTools.read(t); if let e = r.expiry { record.set("Expires", e) }; guard let n = r.number else { return false }; record.set("Number", PaymentTools.grouped(n)); return true
        } }
    }
}
