import SwiftUI
import UniformTypeIdentifiers
import VisionKit

/// Records, Expiring. Every saved end date in one place, dates found in documents already in the vault, and reminders before each.
struct ExpiringView: View {
    @Environment(VaultStore.self) private var store
    @State private var scanning = false
    @State private var busy: String?
    @State private var notice: String?
    @State private var failure: Failure?
    @State private var found: [(VaultItem, ExpiryReader.Found)] = []
    @State private var looked = false

    var body: some View {
        let dated = Self.coming(store.records)
        PaperForm {
            Section {
                Toggle(isOn: .init(get: { store.index.remind == true }, set: { on in switchReminders(on) })) {
                    VStack(alignment: .leading, spacing: 2) { Text("Remind me"); Text("90, 30 and 7 days before, and on the day").font(.subheadline).foregroundStyle(Color.inkSoft) }
                }.accessibilityIdentifier("expiry-remind")
            } footer: { Text("Reminders are made on this phone. They say only that a date you saved is coming up, never what it is.") }

            Section {
                if dated.isEmpty { Text("Nothing has an end date yet. Scan a passport, licence or card, or turn on Remind me before a date on any record.").foregroundStyle(Color.inkSoft) }
                ForEach(dated) { r in NavigationLink { RecordView(id: r.id) } label: { row(r) } }
            } header: { Text("Coming up") }

            if !found.isEmpty {
                Section {
                    ForEach(found, id: \.0.id) { item, f in
                        HStack(spacing: 12) {
                            Thumb(item: item).frame(width: 44, height: 44).clipShape(.rect(cornerRadius: 8))
                            VStack(alignment: .leading, spacing: 2) { Text(f.kind.title).font(.headline); Text("Ends \(f.date.formatted(date: .long, time: .omitted))").font(.subheadline).foregroundStyle(Color.inkSoft) }
                            Spacer()
                            Button("Remind me") { remember(f, from: item) }.buttonStyle(.bordered).tint(Color.coral)
                        }
                    }
                } header: { Text("Found in your documents") } footer: { Text("Read on this phone from the writing in your photos and files.") }
            }

            Section {
                if ScannerView.isAvailable { Button("Scan a document", systemImage: "doc.viewfinder") { scanning = true } }
                if !looked { Button("Look through my documents", systemImage: "text.magnifyingglass") { look() } }
            } footer: { Text("A passport’s or ID card’s machine-readable lines are read and checked, so the date is right. A scan is saved in your vault too.") }
        }
        .paperBackground().navigationTitle("Expiring")
        .disabled(busy != nil).overlay { if let busy { ProgressView(busy).padding(24).background(.regularMaterial, in: .rect(cornerRadius: 16)) } }
        .fullScreenCover(isPresented: $scanning) { PageScanner { scanned($0) }.ignoresSafeArea() }
        .alert("Foldlatch", isPresented: .init(get: { notice != nil }, set: { if !$0 { notice = nil } })) { Button("OK") {} } message: { Text(notice ?? "") }
        .failureAlert($failure)
    }

    /// Live end dates, soonest first.
    static func coming(_ records: [PrivateRecord]) -> [PrivateRecord] {
        records.filter { $0.archived != true && $0.expires != nil }.sorted { $0.expires! < $1.expires! }
    }
    private func row(_ r: PrivateRecord) -> some View {
        let e = r.expires!, days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: .now), to: Calendar.current.startOfDay(for: e)).day ?? 0
        let tint: Color = days < 0 ? .red : days <= 30 ? .orange : Color.inkSoft
        return HStack(spacing: 12) {
            Image(systemName: days < 0 ? "exclamationmark.circle.fill" : "calendar").font(.title3).foregroundStyle(days <= 30 ? tint : Color.coral).frame(width: 30).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(r.title.isEmpty ? "Untitled" : r.title).font(.headline)
                Text(days < 0 ? "Ended \(e.formatted(date: .long, time: .omitted))" : days == 0 ? "Ends today" : days > 120 ? "Ends \(e.formatted(date: .abbreviated, time: .omitted))" : String.inflect("Ends in ^[\(days) day](inflect: true), \(e.formatted(date: .abbreviated, time: .omitted))")).font(.subheadline).foregroundStyle(tint)
            }
        }.accessibilityElement(children: .combine)
    }

    private func switchReminders(_ on: Bool) {
        Task {
            if on, !(await ExpiryReminders.ask()) { notice = "Notifications are off for this app. Turn them on in the Settings app, then try again."; return }
            do { try store.update { $0.remind = on ? true : nil } } catch { failure = .init(error) }
        }
    }
    private func look() {
        busy = "Reading your documents…"; let items = store.index.items.filter { $0.trashedAt == nil && ($0.text?.isEmpty == false) }
        let have = Set(store.records.compactMap(\.expires).map(ExpiryReader.here.startOfDay))
        Task {
            let hits = await MediaTools.work { items.compactMap { i in ExpiryReader.find(i.text ?? "").map { (i, $0) } } }
            let shown = Set(store.visible.map(\.id)); found = hits.filter { !have.contains(ExpiryReader.here.startOfDay(for: $0.1.date)) && shown.contains($0.0.id) }
            looked = true; busy = nil
            if found.isEmpty { notice = "No end dates were found in your documents." }
        }
    }
    private func remember(_ f: ExpiryReader.Found, from item: VaultItem?) {
        var r = PrivateRecord.blank(.identity); r.title = f.kind.title; r.expires = f.date
        r.set("Expires", f.date.formatted(date: .numeric, time: .omitted)); if let item { r.set("Where the original is", "In Foldlatch: \(item.filename)") }
        do { try store.save(r); found.removeAll { $0.1 == f && $0.0.id == item?.id }; Haptic.unfold() } catch { failure = .init(error) }
    }
    private func scanned(_ image: UIImage) {
        busy = "Reading…"
        Task {
            defer { busy = nil }
            guard let cg = image.cgImage, let jpeg = image.jpegData(compressionQuality: 0.9) else { return }
            let text = await MediaTools.work { ExpiryReader.read(cg) }
            do {
                let f = ExpiryReader.find(text), name = (f?.kind.title ?? "Scan") + ".jpg"
                let item = try await store.add(picture: jpeg, name: name, type: .jpeg)
                if let f { remember(f, from: item); notice = "\(f.kind.title) saved. It ends \(f.date.formatted(date: .long, time: .omitted))." + (store.index.remind == true ? " You’ll be reminded before then." : " Turn on Remind me to be told before then.") }
                else { notice = "The scan is saved in your vault, but no end date could be read. Open a record and turn on Remind me before a date to add one." }
            } catch { failure = .init(error) }
        }
    }
}

/// The system document camera, returning the first page as a picture. It runs on the phone.
struct PageScanner: UIViewControllerRepresentable {
    let done: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss
    func makeUIViewController(context: Context) -> VNDocumentCameraViewController { let c = VNDocumentCameraViewController(); c.delegate = context.coordinator; return c }
    func updateUIViewController(_ c: VNDocumentCameraViewController, context: Context) {}
    func makeCoordinator() -> C { C(self) }
    final class C: NSObject, VNDocumentCameraViewControllerDelegate {
        let p: PageScanner; init(_ p: PageScanner) { self.p = p }
        func documentCameraViewController(_ c: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) { if scan.pageCount > 0 { p.done(scan.imageOfPage(at: 0)) }; p.dismiss() }
        func documentCameraViewControllerDidCancel(_ c: VNDocumentCameraViewController) { p.dismiss() }
        func documentCameraViewController(_ c: VNDocumentCameraViewController, didFailWithError e: Error) { p.dismiss() }
    }
}

struct ExpiryEntry: View {
    @Environment(VaultStore.self) private var store
    var body: some View {
        let soon = ExpiringView.coming(store.records), next = soon.first { ($0.expires ?? .distantPast) >= Calendar.current.startOfDay(for: .now) }
        NavigationLink(value: RecordsView.Page.expiring) { SheetCard { HStack(spacing: 16) {
            Image(systemName: "calendar.badge.clock").font(.title2).foregroundStyle(Color.coral).frame(width: 54, height: 46).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) { Text("Expiring").font(.headline); Text(next.map { "Next: \($0.title.isEmpty ? "Untitled" : $0.title), \($0.expires!.formatted(.relative(presentation: .named)))" } ?? "Passports, licences and cards").font(.subheadline).foregroundStyle(Color.inkSoft).lineLimit(2) }
            Spacer(); Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.inkSoft).accessibilityHidden(true)
        } } }.buttonStyle(.plain)
    }
}
