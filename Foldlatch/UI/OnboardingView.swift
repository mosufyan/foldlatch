import SwiftUI
import UniformTypeIdentifiers

struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var still
    enum Step { case welcome, choose, confirm, recovery, face }
    @State private var step = Step.welcome
    @State private var open = 0.85
    @State private var pin = ""
    @State private var again = ""
    @State private var message: String?
    @State private var busy = false
    @State private var made: (VaultSession, RecoveryKey, Identity)?
    @State private var restoring = false
    @State private var failure: Failure?
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(light: 0x2A2C56, dark: 0x1D1F42), .night], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            switch step {
            case .welcome: welcome
            case .choose, .confirm: choose
            case .face: face
            case .recovery: if let made { RecoveryKeyView(key: made.1) { confirmed() }.background(Color.paper.ignoresSafeArea()).environment(\.colorScheme, .light).modifier(ShowsKey()) }
            }
        }
        .environment(\.colorScheme, step == .recovery ? .light : .dark)
        .sheet(isPresented: $restoring) { RestoreView().modifier(ShowsKey()) }.failureAlert($failure)
    }
    private var welcome: some View {
        ScrollView {
            VStack(spacing: 30) {
                FoldMark(size: 150).scaleEffect(open).padding(.top, 60).onAppear { withAnimation(still ? nil : .spring(duration: 1.6, bounce: 0.25).delay(0.3)) { open = 1 } }
                VStack(spacing: 10) {
                    Text("Some things are\njust for you.").font(.display(.largeTitle)).multilineTextAlignment(.center)
                    Text("Foldlatch folds your photos, videos and papers away where only you can open them.").multilineTextAlignment(.center).foregroundStyle(.white.opacity(0.8))
                }
                VStack(alignment: .leading, spacing: 18) {
                    point("lock.shield", "Encrypted on this phone", "Each file gets its own key, and nothing is sent to us.")
                    point("atom", "Ready for quantum computers", "Your keys and shares use post-quantum protection.")
                    point("eye.slash", "No ads, no account", "We can’t see what you keep, and we can’t reset your PIN.")
                }
                VStack(spacing: 8) {
                    Button("Make my vault") { withAnimation { step = .choose } }.buttonStyle(PrimaryButton())
                    Button("Restore from a backup") { restoring = true }.frame(minHeight: 44).foregroundStyle(.white.opacity(0.85))
                }
            }.foregroundStyle(.white).padding(24).frame(maxWidth: 520).frame(maxWidth: .infinity)
        }.scrollBounceBehavior(.basedOnSize)
    }
    private func point(_ s: String, _ t: String, _ d: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: s).font(.title3).foregroundStyle(Color.tint(1).front).frame(width: 30)
            VStack(alignment: .leading, spacing: 2) { Text(t).font(.headline); Text(d).font(.subheadline).foregroundStyle(.white.opacity(0.75)) }
        }.accessibilityElement(children: .combine)
    }
    private var choose: some View {
        VStack(spacing: 24) {
            FoldMark(size: 80)
            VStack(spacing: 6) {
                Text(step == .choose ? "Choose a PIN" : "Once more").font(.display(.title)).foregroundStyle(.white)
                Text(message ?? (step == .choose ? "6 to 12 digits. Avoid birthdays and your phone’s passcode." : "Enter the same PIN again.")).font(.subheadline).foregroundStyle(.white.opacity(0.8)).multilineTextAlignment(.center)
            }
            PINPad(pin: step == .choose ? $pin : $again, busy: busy, submit: next)
            Button("Back") { again = ""; pin = ""; message = nil; withAnimation { step = step == .confirm ? .choose : .welcome } }.foregroundStyle(.white.opacity(0.8)).frame(minHeight: 44)
        }.padding()
    }
    private func next() {
        if step == .choose {
            guard pin.count >= KeyManager.minimumPINLength else { message = VaultError.pinTooShort.localizedDescription; Haptic.refuse(); return }
            guard !WeakPIN.isWeak(pin) else { message = "That one is easy to guess. Try something less regular."; pin = ""; Haptic.refuse(); return }
            message = nil; withAnimation { step = .confirm }; return
        }
        guard again == pin else { again = ""; message = "Those didn’t match. Try again."; Haptic.refuse(); return }
        busy = true; let m = model.manager, p = pin
        Task {
            defer { busy = false }
            do {
                made = try await Task.detached { let id = try Identity(); let (s, k) = try m.create(pin: p, inboxPublicKey: id.agreement().publicKey.rawRepresentation); _ = try VaultStoreSeed.write(m.root, s, id); VaultStore.forgetAutoFill(); return (s, k, id) }.value
                pin = ""; again = ""; Haptic.unfold(); withAnimation { step = .recovery }
            } catch { failure = .init(error) }
        }
    }
    private var face: some View {
        VStack(spacing: 24) {
            Spacer()
            Image(systemName: Biometrics.symbol).font(.system(size: 76, weight: .light)).foregroundStyle(Color.tint(1).front).accessibilityHidden(true)
            VStack(spacing: 10) {
                Text("Open with \(Biometrics.name)?").font(.display(.largeTitle)).multilineTextAlignment(.center)
                Text("It’s quicker, and nobody can watch you type. Your PIN still works, and you’ll need it if the \(Biometrics.name) set up on this device changes.").multilineTextAlignment(.center).foregroundStyle(.white.opacity(0.8))
            }
            Spacer()
            Button("Use \(Biometrics.name)") {
                guard let made else { return }
                busy = true
                Task {
                    defer { busy = false }
                    // Asks for the face once now, so permission and any problem are settled before it's relied on.
                    do { try await Biometrics.confirm(); try Biometrics.enable(made.0); model.prefs.biometrics = true; finish() } catch { failure = .init("\(Biometrics.name) wasn’t turned on. Try again, or choose Not now and turn it on later in Settings.") }
                }
            }.buttonStyle(PrimaryButton()).disabled(busy)
            Button("Not now") { finish() }.frame(minHeight: 44).foregroundStyle(.white.opacity(0.85)).disabled(busy)
        }.foregroundStyle(.white).padding(24).frame(maxWidth: 520)
    }
    /// The key is saved. Recorded at once, so quitting on the next screen doesn't bring the reminder back.
    private func confirmed() {
        guard let made else { return }
        do { try VaultStoreSeed.confirm(model.manager.root, made.0) } catch { failure = .init(error); return }
        if Biometrics.isAvailable { withAnimation { step = .face } } else { finish() }
    }
    private func finish() { guard let made else { return }; do { try model.enter(made.0, identity: made.2) } catch { failure = .init(error) } }
}

/// Writes the first index at once, so quitting during onboarding can't leave a vault without its identity.
enum VaultStoreSeed { static func write(_ root: URL, _ s: VaultSession, _ id: Identity) throws { let f = try VaultFiles(root: root, session: s); var i = VaultIndex(identity: id); i.recoveryUnconfirmed = true; try f.save(i) }
    static func confirm(_ root: URL, _ s: VaultSession) throws { let f = try VaultFiles(root: root, session: s); guard var i = try f.load()?.0 else { throw VaultError.damaged }; i.recoveryUnconfirmed = nil; try f.save(i) }
}

enum WeakPIN {
    static let refusal = "That one is easy to guess. Try something less regular."
    static func check(_ p: String) throws { if isWeak(p) { throw Failure.Problem(refusal) } }
    static func isWeak(_ p: String) -> Bool {
        let d = p.compactMap(\.wholeNumberValue), n = d.count; guard n > 1 else { return true }
        let steps = zip(d, d.dropFirst()).map { ($1 - $0 + 10) % 10 }
        if Set(steps).count == 1 { return true } // 111111, 123456, 987654, 246802
        if Set(d).count <= 2 { return true } // 121212, 777000
        if (1...(n / 2)).contains(where: { k in n % k == 0 && d.indices.allSatisfy { d[$0] == d[$0 % k] } }) { return true } // 123123
        if n % 2 == 0, stride(from: 0, to: n, by: 2).allSatisfy({ d[$0] == d[$0 + 1] }) { return true } // 112233
        func run(_ s: ArraySlice<Int>) -> Bool { Set(s).count == 1 && [0, 1, 9].contains(s.first ?? 5) }
        if n == 6, run(steps[0..<2]), run(steps[3..<5]) { return true } // 123321, 777123
        if n >= 5, (0...(n - 5)).contains(where: { run(steps[$0..<($0 + 4)]) }) { return true } // five in a row, such as 123450
        return keypad(d) || date(d)
    }
    /// Straight lines on the keypad: 147258, 159357, and the whole middle column, as in 258046.
    private static func keypad(_ d: [Int]) -> Bool {
        let n = d.count, s = d.map(String.init).joined()
        if s.contains("2580") || s.contains("0852") { return true }
        return n % 3 == 0 && stride(from: 0, to: n, by: 3).allSatisfy { lines.contains(d[$0] * 100 + d[$0 + 1] * 10 + d[$0 + 2]) }
    }
    private static let lines: Set<Int> = [123, 456, 789, 147, 258, 369, 159, 357, 321, 654, 987, 741, 852, 963, 951, 753]
    /// Birthdays and other dates, day or month or year first, and a year with a month or another year.
    private static func date(_ d: [Int]) -> Bool {
        func at(_ i: Int, _ n: Int) -> Int { d[i..<(i + n)].reduce(0) { $0 * 10 + $1 } }
        func day(_ day: Int, _ month: Int) -> Bool { (1...12).contains(month) && (1...[31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][month - 1]).contains(day) }
        func either(_ i: Int) -> Bool { day(at(i, 2), at(i + 2, 2)) || day(at(i + 2, 2), at(i, 2)) }
        func year(_ i: Int) -> Bool { (1900...2099).contains(at(i, 4)) }
        switch d.count {
        case 6:
            // Two figures stand for 1940 to 2030. Taking every year would refuse too many ordinary PINs.
            func short(_ y: Int) -> Bool { y >= 40 || y <= 30 }
            return short(at(4, 2)) && either(0) || short(at(0, 2)) && day(at(4, 2), at(2, 2)) || (1940...2030).contains(at(0, 4)) && (1...12).contains(at(4, 2)) || (1940...2030).contains(at(2, 4)) && (1...12).contains(at(0, 2))
        case 8: return year(4) && (either(0) || year(0)) || year(0) && either(4)
        default: return false
        }
    }
}

struct RecoveryKeyView: View {
    let key: RecoveryKey
    let done: () -> Void
    @State private var typed = ""
    @State private var copied = false
    @State private var sheets: [String]?
    @State private var asking = false
    @State private var kit: URL?
    /// Absent while setting up, before there is a vault to send from.
    @Environment(VaultStore.self) private var store: VaultStore?
    @State private var sealed: URL?
    @State private var failure: Failure?
    private var last: String { String(key.text.suffix(4)) }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Your recovery key").font(.display(.largeTitle)).foregroundStyle(Color.ink)
                Text("If you forget your PIN or lose this phone, this is the only way back in. We don’t have a copy.").foregroundStyle(Color.inkSoft)
                SheetCard {
                    if let sheets {
                        VStack(alignment: .leading, spacing: 16) {
                            Text("Any two of these three rebuild the key. Give them to people or places you trust, one each.").font(.subheadline).foregroundStyle(Color.inkSoft)
                            ForEach(Array(sheets.enumerated()), id: \.offset) { n, s in
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack { Text("Sheet \(["A", "B", "C"][n])").font(.headline); Spacer(); ShareLink(item: "Foldlatch recovery sheet \(["A", "B", "C"][n]) of 3. Any two sheets open the vault.\n\n\(s)") { Label("Send", systemImage: "square.and.arrow.up") } }
                                    if let store, !store.index.contacts.isEmpty { Menu("Seal it for someone you trust", systemImage: "person.badge.shield.checkmark") { ForEach(store.index.contacts) { c in Button(store.isVerified(c) ? c.name : "\(c.name) (not checked in person)") { Task { do { sealed = try await store.share(text: "Recovery sheet \(["A", "B", "C"][n]) of 3, kept for \(store.index.displayName.isEmpty ? "a friend" : store.index.displayName).\nThis sheet alone opens nothing. Give it back only in person, or after you have checked it is really them.\n\n\(s)", name: "Recovery sheet \(["A", "B", "C"][n]).txt", to: c) } catch { failure = .init(error) } } } } }.font(.subheadline) }
                                    Text(s).font(.system(.footnote, design: .monospaced))
                                }
                            }
                        }
                    } else { Text(key.text).font(.system(.title3, design: .monospaced, weight: .medium)).lineSpacing(8).frame(maxWidth: .infinity, alignment: .leading).accessibilityLabel(key.text.map(String.init).joined(separator: " ")) }
                }
                HStack {
                    Button { UIPasteboard.general.setSecret(key.text); copied = true; Haptic.tap() } label: { Label(copied ? "Copied for 1 minute" : "Copy", systemImage: "doc.on.doc") }
                    Spacer()
                    Button { withAnimation { sheets = sheets == nil ? RecoverySheets.split(key) : nil } } label: { Label(sheets == nil ? "Split into 3 sheets" : "Show whole key", systemImage: "square.on.square.dashed") }
                }.font(.subheadline.weight(.medium)).frame(minHeight: 44)
                if sheets == nil { Button { asking = true } label: { Label("Save as PDF", systemImage: "arrow.down.doc") }.font(.subheadline.weight(.medium)).frame(minHeight: 44).accessibilityIdentifier("save-key") }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Write it down, then type the last 4 characters of the whole key.").font(.subheadline).foregroundStyle(Color.inkSoft)
                    TextField("Last 4 characters", text: $typed).font(.system(.title3, design: .monospaced)).textInputAutocapitalization(.characters).autocorrectionDisabled().padding(14).background(Color.sheet, in: .rect(cornerRadius: 12)).accessibilityIdentifier("recovery-check")
                }
                Button("I’ve saved it", action: done).buttonStyle(PrimaryButton()).disabled(typed.uppercased().trimmingCharacters(in: .whitespaces) != last)
            }.padding(24).frame(maxWidth: 560).frame(maxWidth: .infinity)
        }.scrollDismissesKeyboard(.interactively).foregroundStyle(Color.ink).failureAlert($failure)
        .sheet(isPresented: .init(get: { sealed != nil }, set: { if !$0 { sealed = nil } })) { if let u = sealed { ShareSheet(urls: [u]) { try? FileManager.default.removeItem(at: u); sealed = nil } } }
        .confirmationDialog("Save your key as a file?", isPresented: $asking, titleVisibility: .visible) {
            Button("Save or print") { do { kit = try RecoveryKit.file(key) } catch { failure = .init(error) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Anyone who has this file can use it to get into your vault. Print it, or keep it on a drive only you hold. Don’t email it or keep it in cloud storage.") }
        .sheet(isPresented: .init(get: { kit != nil }, set: { if !$0, let u = kit { RecoveryKit.remove(u); kit = nil } })) { if let u = kit { ShareSheet(urls: [u]) { RecoveryKit.remove(u); kit = nil } } }
    }
}

struct RestoreView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var folder: URL?
    @State private var picking = false
    @State private var key = ""
    @State private var pin = ""
    @State private var again = ""
    @State private var busy = false
    @State private var failure: Failure?
    @State private var lost: String?
    var body: some View {
        NavigationStack {
            PaperForm {
                Section { Button { picking = true } label: { Label(folder?.lastPathComponent ?? "Choose the backup folder", systemImage: "folder") } } footer: { Text("Pick the folder that holds “Foldlatch Backup”.") }
                Section("Recovery key") { TextField("XXXX-XXXX-…", text: $key, axis: .vertical).font(.system(.body, design: .monospaced)).textInputAutocapitalization(.characters).autocorrectionDisabled() }
                Section("New PIN for this device") { SecureField("PIN, 6 to 12 digits", text: $pin).keyboardType(.numberPad); SecureField("Repeat PIN", text: $again).keyboardType(.numberPad) }
                Section { Button(busy ? "Checking every file…" : "Restore") { go() }.disabled(busy || folder == nil || key.isEmpty || pin.count < 6 || pin != again) }
            }.paperBackground().navigationTitle("Restore").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() }.disabled(busy) } }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { if case .success(let u) = $0 { folder = u } }
            .interactiveDismissDisabled(busy).failureAlert($failure)
            .alert("Some items can’t be restored", isPresented: .init(get: { lost != nil }, set: { if !$0 { lost = nil } })) { Button("Restore the rest") { go(allowMissing: true) }; Button("Cancel", role: .cancel) {} } message: { Text((lost ?? "") + " If the folder is still syncing, cancel and try again later. Keep the backup either way.") }
        }
    }
    private func go(allowMissing: Bool = false) {
        guard let folder else { return }; guard !WeakPIN.isWeak(pin) else { failure = .init(WeakPIN.refusal); Haptic.refuse(); return }; busy = true; let m = model.manager, k = key, p = pin
        Task { defer { busy = false }; do { let r = try await Task.detached { try BackupService.restore(from: folder, key: RecoveryKey(text: k), pin: p, manager: m, allowMissing: allowMissing) }.value; dismiss(); try model.enter(r.session) } catch let e as VaultError { if case .restoreIncomplete = e { lost = e.localizedDescription } else { failure = .init(e) }; Haptic.refuse() } catch { failure = .init(error); Haptic.refuse() } }
    }
}
