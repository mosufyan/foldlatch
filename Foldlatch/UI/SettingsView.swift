import AuthenticationServices
import AVFoundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @AppStorage("map.detailed") private var detailedMap = true
    @Environment(AppModel.self) private var model
    @Environment(VaultStore.self) private var store
    @State private var failure: Failure?
    @State private var camera = false
    @State private var wanted: Bool?
    @State private var pin = ""
    private var both: Bool { model.manager.needsFace }
    var body: some View {
        @Bindable var prefs = model.prefs
        PaperList {
            if Plus.shared.active || !Plus.shared.missing.isEmpty { Section { NavigationLink { PlusView() } label: { Label("Foldlatch Plus", systemImage: "sparkles") } } }
            Section {
                Picker("Appearance", selection: $prefs.appearance) { ForEach(Appearance.allCases) { Text($0.title).tag($0) } }.accessibilityIdentifier("appearance")
            } footer: { Text("Automatic follows your iPhone. The lock screen stays dark so it gives off little light.") }
            Section("Locking") {
                NavigationLink("Change PIN") { Slowed { ChangePINView() } }
                if Biometrics.isAvailable { Toggle(Biometrics.name, isOn: .init(get: { store.session.isPrimary ? prefs.biometrics : store.index.shown?["face"] ?? prefs.biometrics }, set: setBiometrics)).disabled(both); Toggle("Need PIN and \(Biometrics.name) together", isOn: .init(get: { both }, set: { wanted = $0 })) }
                NavigationLink("Passwords and codes") { AutoFillView() }
                Picker("Lock when I leave", selection: $prefs.lockDelay) { Text("At once").tag(0); Text("After 10 seconds").tag(10); Text("After 20 seconds").tag(20) }
                NavigationLink("Quick cover") { QuickCoverView() }
                NavigationLink("Slow down big changes") { SlowDownView() }
                Toggle("Show status in Dynamic Island", isOn: $prefs.island).onChange(of: prefs.island) { model.islandSettingChanged() }.onChange(of: prefs.lockDelay) { model.islandSettingChanged() }
            }
            Section("Privacy") {
                // The same rows appear in the decoy vault, where they do nothing that reaches this one.
                NavigationLink("Decoy vault") { DecoyView() }
                NavigationLink("Travel mode") { TravelView() }
                NavigationLink("Trusted contact") { TrustStatusView() }
                NavigationLink("Emergency erase") { EraseView() }
                NavigationLink("Break-in log") { BreakInView() }
                NavigationLink("Disguise") { DisguiseView() }
                NavigationLink("Private sharing") { SharingView() }
                NavigationLink("Shared vaults") { SharedVaultsView() }
                NavigationLink("Siri and AI assistants") { AssistantsView() }
            }
            Section {
                Toggle("Detailed map from Apple", isOn: $detailedMap).accessibilityIdentifier("detailed-map")
            } header: { Text("Map") } footer: { Text(detailedMap ? "Shows names of countries, cities and streets as you zoom. Apple’s servers learn which areas of the map are loaded, under random identifiers that aren’t linked to your Apple Account. Your photos and their places never leave your vault." : "The map is drawn on your phone and asks no one anything. It shows coastlines and land, without names.") }
            Section("Keeping it safe") {
                NavigationLink { CheckUpView() } label: { Text("Security check-up") }.accessibilityIdentifier("checkup")
                NavigationLink { ActivityView() } label: { Text("Activity") }.accessibilityIdentifier("activity")
                NavigationLink("Backup and space") { BackupView() }; NavigationLink("Recovery key") { Slowed { NewRecoveryView().modifier(CallNotice()) } }
                LabeledContent("In this vault", value: String.inflect("^[\(store.index.items.count) item](inflect: true), \(store.storedBytes.formatted(.byteCount(style: .file)))"))
            }
            Section("About") {
                NavigationLink("Guide") { GuideView() }
                NavigationLink("How Foldlatch protects you") { SecurityNotes() }
                NavigationLink("Crash reports") { DiagnosticsView() }
                Link("Privacy policy", destination: Links.privacy); Link("Terms", destination: Links.terms)
            }
        }.paperBackground().navigationTitle("Settings").failureAlert($failure)
        .alert(wanted == true ? "Need both?" : "Go back to PIN alone?", isPresented: .init(get: { wanted != nil }, set: { if !$0 { wanted = nil } }), presenting: wanted) { on in
            SecureField("Your PIN", text: $pin).keyboardType(.numberPad); Button(on ? "Turn on" : "Turn off") { let p = pin; pin = ""; Task { await setBoth(on, p) } }; Button("Cancel", role: .cancel) { pin = "" }
        } message: { on in Text(on ? "Neither your PIN nor your face will open this vault alone. If you change the face enrolled on this phone, you’ll need your recovery key, so check that you have it. Passwords in other apps open with your face alone, so that turns off too." : "Your PIN alone will open this vault again.") }
    }
    private func setBoth(_ on: Bool, _ p: String) async {
        guard !store.index.mustWait else { failure = .init(Slowed<EmptyView>.why); return }
        do {
            if store.session.isPrimary { try await model.setNeedsFace(on, pin: p, for: store.session) } else {
                // Only the main vault can change this. Appearing to change it would show at the next unlock, so it fails as it would without a working sensor.
                try await model.confirm(pin: p, for: store.session); throw VaultError.unsupported
            }
            Haptic.unfold()
        } catch { failure = .init(error); Haptic.refuse() }
    }
    private var prefsOn: Bool { model.prefs.biometrics }
    private func setBiometrics(_ on: Bool) { 
        guard !on || !store.index.mustWait else { failure = .init(Slowed<EmptyView>.why); return }
        guard store.session.isPrimary else {
            // From the decoy, the lock screen follows the switch, but the main vault's own entry is never deleted or created.
            do { try store.update { var s = $0.shown ?? [:]; if !on, prefsOn { s["faceWas"] = true }; s["face"] = on; $0.shown = s } } catch { failure = .init(error); return }
            model.prefs.biometrics = on && store.index.shown?["faceWas"] == true; return
        }
        if on { do { try Biometrics.enable(store.session); model.prefs.biometrics = true } catch { failure = .init(error) } } else { Biometrics.disable(); model.prefs.biometrics = false } }
}

struct ChangePINView: View {
    @Environment(AppModel.self) private var model
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var old = ""
    @State private var new = ""
    @State private var again = ""
    @State private var busy = false
    @State private var failure: Failure?
    var body: some View {
        PaperForm {
            Section { SecureField("Current PIN", text: $old) }
            Section { SecureField("New PIN", text: $new); SecureField("Repeat new PIN", text: $again) } footer: { Text("6 to 12 digits.") }
            Button(busy ? "Changing…" : "Change PIN") { go() }.disabled(busy || new.count < 6 || new != again)
        }.keyboardType(.numberPad).paperBackground().navigationTitle("Change PIN").failureAlert($failure)
    }
    private func go() {
        guard !WeakPIN.isWeak(new) else { failure = .init(WeakPIN.refusal); return }
        busy = true; let s = store.session, o = old, n = new
        Task { defer { busy = false }; do { try await model.changePIN(from: o, to: n, for: s); Haptic.unfold(); dismiss() } catch { failure = .init(error); Haptic.refuse() } }
    }
}

struct DecoyView: View {
    @Environment(AppModel.self) private var model
    @Environment(VaultStore.self) private var store
    @State private var current = ""
    @State private var pin = ""
    @State private var again = ""
    @State private var busy = false
    @State private var removing = false
    @State private var failure: Failure?
    var body: some View {
        PaperForm {
            if store.index.decoyVaultID == nil {
                Section { SecureField("Current PIN", text: $current); SecureField("Decoy PIN", text: $pin); SecureField("Repeat decoy PIN", text: $again) } footer: { Text("Entering this PIN opens a second, separate vault. Put a few harmless things in it so it looks lived in.") }
                Button(busy ? "Folding…" : "Create decoy vault") { create() }.disabled(busy || current.isEmpty || pin.count < 6 || pin != again)
            } else {
                Section { Label("Your decoy vault is ready", systemImage: "checkmark.seal") } footer: { Text("Lock Foldlatch, then enter the decoy PIN to open it. What’s in it can’t be brought back from a backup.") }
                Button("Delete decoy vault", role: .destructive) { removing = true }
            }
            Section("Good to know") { Text("A decoy helps when someone is looking over your shoulder or insists you open the app. An expert examining the phone’s storage could still tell that a second vault exists. \(Biometrics.name) always opens this vault, so turn it off if someone might use your face or finger. To give an album in the decoy its own PIN, make a recovery key inside the decoy first. This vault’s key stays as it is.").font(.subheadline) }
        }.keyboardType(.numberPad).paperBackground().navigationTitle("Decoy vault").failureAlert($failure)
        .confirmationDialog("Delete the decoy vault and everything in it?", isPresented: $removing, titleVisibility: .visible) { Button("Delete forever", role: .destructive) { remove() } } message: { Text("This can’t be undone.") }
    }
    private func create() {
        // Asking for the current PIN keeps this screen from being used to guess the main one.
        busy = true; let m = model.manager, p = pin, c = current; Task { defer { busy = false }; do {
            try await model.confirm(pin: c, for: store.session)
            guard c != p else { throw VaultError.pinUnavailable }; try WeakPIN.check(p)
            guard store.session.isPrimary else { try store.update { $0.decoyVaultID = UUID() }; pin = ""; again = ""; current = ""; return }
            let s = try await Task.detached { try m.createDecoy(pin: p) }.value; do { try store.update { $0.decoyVaultID = s.vaultID } } catch { try? m.removeDecoy(); throw error }; pin = ""; again = ""; current = ""; Haptic.crease() } catch { failure = .init(error) } } }
    private func remove() { guard let id = store.index.decoyVaultID else { return }; do { if store.session.isPrimary { try model.manager.removeDecoy() }; try? FileManager.default.removeItem(at: VaultFiles.directory(root: model.manager.root, id: id)); try store.update { $0.decoyVaultID = nil } } catch { failure = .init(error) } }
}

/// A PIN that erases everything, and erasing after too many wrong PINs. In the decoy vault the screen looks and behaves the same but changes nothing real.
struct EraseView: View {
    @Environment(AppModel.self) private var model
    @Environment(VaultStore.self) private var store
    @State private var current = ""
    @State private var pin = ""
    @State private var again = ""
    @State private var busy = false
    @State private var failure: Failure?
    private var after: Binding<Int> {
        store.session.isPrimary ? .init(get: { model.prefs.eraseAfter }, set: { model.prefs.eraseAfter = $0 })
            : .init(get: { store.index.eraseAfter ?? 0 }, set: { n in try? store.update { $0.eraseAfter = n } })
    }
    var body: some View {
        PaperForm {
            if store.index.eraseSet != true {
                Section { SecureField("Current PIN", text: $current); SecureField("Erase PIN", text: $pin).accessibilityIdentifier("erase-pin"); SecureField("Repeat erase PIN", text: $again).accessibilityIdentifier("erase-again") } footer: {
                    Text("Typing this PIN on the lock screen erases everything in Foldlatch, then shows it as if it had just been installed. It takes as long as any other PIN, so nothing gives it away.")
                }
                Button(busy ? "Setting…" : "Set erase PIN") { set() }.disabled(busy || current.isEmpty || pin.count < KeyManager.minimumPINLength || pin != again)
            } else {
                Section { Label("Your erase PIN is set", systemImage: "checkmark.seal") } footer: { Text("Only the lock screen acts on it. Anywhere else it’s treated as a wrong PIN.") }
                Button("Remove erase PIN", role: .destructive) { remove() }
            }
            Section {
                Picker("Erase after wrong PINs", selection: after) { Text("Never").tag(0); ForEach([10, 15, 20], id: \.self) { Text("\($0) in a row").tag($0) } }.accessibilityIdentifier("erase-after")
            } footer: { Text("Only PINs typed on the lock screen’s keypad count, and your main PIN resets the count. Waits grow after the fifth wrong PIN, so reaching this takes hours. While a wait is showing, no PIN works, the erase PIN included." + (model.manager.needsFace ? " While PIN and \(Biometrics.name) are needed together, a PIN typed without \(Biometrics.name) counts as wrong." : "")) }
            Section("Good to know") { Text("Erasing can’t be undone, and your recovery key won’t bring anything back. Keep a backup somewhere safe if what’s here matters to you.").font(.subheadline) }
        }.keyboardType(.numberPad).paperBackground().navigationTitle("Emergency erase").failureAlert($failure)
    }
    private func set() {
        busy = true; let m = model.manager, p = pin, c = current; Task { defer { busy = false }; do {
            try await model.confirm(pin: c, for: store.session)
            guard c != p else { throw VaultError.pinUnavailable }; try WeakPIN.check(p)
            if store.session.isPrimary { try await Task.detached { try m.createErase(pin: p) }.value }
            do { try store.update { $0.eraseSet = true } } catch { if store.session.isPrimary { try? m.removeErase() }; throw error }
            pin = ""; again = ""; current = ""; Haptic.crease() } catch { failure = .init(error) } } }
    private func remove() { do { if store.session.isPrimary { try model.manager.removeErase() }; try store.update { $0.eraseSet = nil } } catch { failure = .init(error) } }
}

struct BreakInView: View {
    @Environment(AppModel.self) private var model
    @Environment(VaultStore.self) private var store
    @State private var records: [BreakInRecord] = []
    @State private var viewing: BreakInRecord?
    @State private var failure: Failure?
    var body: some View {
        @Bindable var prefs = model.prefs
        PaperList {
            Section { Toggle("Record failed attempts", isOn: .init(get: { prefs.breakIn }, set: set)) } footer: { Text("After a wrong PIN, Foldlatch notes the time and takes a photo with the front camera. The lock screen says so. Photos are sealed so only this vault can open them.") }
            ForEach(records) { r in HStack(spacing: 14) { if let d = r.photo, let i = UIImage(data: d) { Button { viewing = r } label: { Image(uiImage: i).resizable().scaledToFill().frame(width: 72, height: 72).clipShape(.rect(cornerRadius: 10)).contentShape(.rect).overlay(alignment: .bottomTrailing) { Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.white).padding(4).background(.black.opacity(0.45), in: .circle).padding(4) } }.buttonStyle(.plain).accessibilityLabel("Photo of the attempt").accessibilityHint("Opens it full screen").accessibilityIdentifier("attempt-photo") } else { Image(systemName: "person.fill.questionmark").font(.title2).frame(width: 72, height: 72).background(Color.ink.opacity(0.08), in: .rect(cornerRadius: 10)).accessibilityLabel("No photo") }; VStack(alignment: .leading) { Text("Wrong PIN").font(.headline); Text(r.date.formatted(date: .abbreviated, time: .shortened)).font(.subheadline).foregroundStyle(Color.inkSoft); if let m = r.missing { Text(m).font(.footnote).foregroundStyle(Color.inkSoft) } } } }
            if prefs.breakIn, store.session.isPrimary, AVCaptureDevice.authorizationStatus(for: .video) != .authorized { Section { Button("Allow the camera", systemImage: "camera") { Task { if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined { _ = await AVCaptureDevice.requestAccess(for: .video) } else if let u = URL(string: UIApplication.openSettingsURLString) { await UIApplication.shared.open(u) } } } } footer: { Text("Attempts are logged, but without a photo until Foldlatch may use the camera.") } }
            if !records.isEmpty { Button("Clear log", role: .destructive) { if store.session.isPrimary { model.log.clear() } else { try? store.update { $0.logCleared = .now } }; records = [] } }
        }.paperBackground().navigationTitle("Break-in log").failureAlert($failure)
        .fullScreenCover(item: $viewing) { r in AttemptPhoto(record: r) }
        .task { guard store.session.isPrimary else { records = model.log.times(after: store.index.logCleared); return }; let l = model.log, id = store.index.identity; records = await Task.detached { l.read(id) }.value; UserDefaults.standard.set(Date.now.timeIntervalSince1970, forKey: "attemptsSeen") }
    }
    /// The switch does the same from a decoy, because the lock screen says whether attempts are recorded. The main vault puts it back.
    private func set(_ on: Bool) { if store.session.isPrimary { try? store.update { $0.keepsLog = on } }; guard on else { model.prefs.breakIn = false; return }; model.prefs.breakIn = true; Task { let ok = await AVCaptureDevice.requestAccess(for: .video); if !ok { failure = .init("Attempts will be logged without photos, because Foldlatch isn’t allowed to use the camera.") } } }
}

/// One break-in photo, as large as the screen allows. Pinch or double-tap to look closer, drag to move around.
struct AttemptPhoto: View {
    let record: BreakInRecord
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var scale = 1.0
    @State private var settled = 1.0
    @State private var offset = CGSize.zero
    @State private var moved = CGSize.zero
    @State private var kept = false
    @State private var failure: Failure?
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let d = record.photo, let i = UIImage(data: d) {
                Image(uiImage: i).resizable().scaledToFit().scaleEffect(scale).offset(offset)
                    .gesture(MagnifyGesture().onChanged { scale = min(6, max(1, settled * $0.magnification)) }.onEnded { _ in settled = scale; if scale == 1 { withAnimation(.snappy) { offset = .zero; moved = .zero } } }
                        .simultaneously(with: DragGesture().onChanged { v in guard scale > 1 else { return }; offset = .init(width: moved.width + v.translation.width, height: moved.height + v.translation.height) }.onEnded { _ in moved = offset }))
                    .onTapGesture(count: 2) { withAnimation(.snappy) { if scale > 1 { scale = 1; offset = .zero; moved = .zero } else { scale = 2.5 }; settled = scale } }
                    .accessibilityLabel("Photo of the attempt, \(record.date.formatted(date: .long, time: .shortened))").accessibilityAddTraits(.isImage).accessibilityIdentifier("attempt-full")
            }
        }
        .overlay(alignment: .top) {
            HStack {
                VStack(alignment: .leading, spacing: 2) { Text("Wrong PIN").font(.headline); Text(record.date.formatted(date: .abbreviated, time: .standard)).font(.subheadline).opacity(0.8) }
                Spacer()
                Button("Close", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly).font(.title3.weight(.semibold)).frame(width: 44, height: 44).glassEffect(.regular.interactive(), in: .circle)
            }.foregroundStyle(.white).padding(.horizontal, 20).padding(.top, 8).background(LinearGradient(colors: [.black.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
        }
        .overlay(alignment: .bottom) {
            if store.session.isPrimary, record.photo != nil {
                Button { keep() } label: { Label(kept ? "Kept in your vault" : "Keep a copy in the vault", systemImage: kept ? "checkmark" : "square.and.arrow.down").font(.headline).padding(.horizontal, 20).padding(.vertical, 12) }
                    .foregroundStyle(.white).glassEffect(.regular.interactive(), in: .capsule).disabled(kept).padding(.bottom, 24).accessibilityIdentifier("attempt-keep")
            }
        }
        .statusBarHidden().failureAlert($failure)
    }
    /// A copy in the library survives clearing the log, for example to show someone later.
    private func keep() {
        guard let d = record.photo else { return }
        Task { do { let ext = CGImageSourceCreateWithData(d as CFData, nil).flatMap { CGImageSourceGetType($0) }.flatMap { UTType($0 as String)?.preferredFilenameExtension } ?? "jpg"
            let u = try TemporaryCopy.write(d, "Break-in \(record.date.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false))).\(ext)".replacingOccurrences(of: ":", with: "-")); _ = try await store.add(.init(file: u, name: u.lastPathComponent)); withAnimation { kept = true }; Haptic.crease() } catch { failure = .init(error) } }
    }
}

struct DisguiseView: View {
    @Environment(AppModel.self) private var model
    @State private var icon = UIApplication.shared.alternateIconName
    @State private var failure: Failure?
    private let icons: [(String?, String, String)] = [(nil, "Foldlatch", "AppIconPreview"), ("IconSums", "Sums", "IconSumsPreview"), ("IconNotes", "Notes", "IconNotesPreview"), ("IconTimer", "Stopwatch", "IconTimerPreview")]
    /// The icon follows the cover, so the two never give each other away.
    private func choose(_ c: LockCover) { model.prefs.cover = c; model.islandSettingChanged(); Haptic.select(); guard UIApplication.shared.supportsAlternateIcons, UIApplication.shared.alternateIconName != c.icon else { return }; UIApplication.shared.setAlternateIconName(c.icon) { e in Task { @MainActor in if let e { failure = .init(e) } else { icon = c.icon } } } }
    var body: some View {
        @Bindable var prefs = model.prefs
        PaperList {
            Section { ForEach(icons, id: \.1) { n, t, s in Button { UIApplication.shared.setAlternateIconName(n) { e in Task { @MainActor in if let e { failure = .init(e) } else { icon = n; Haptic.select() } } } } label: { HStack(spacing: 14) { Image(s).resizable().frame(width: 52, height: 52).clipShape(.rect(cornerRadius: 12, style: .continuous)).shadow(color: .black.opacity(0.15), radius: 3, y: 2).accessibilityHidden(true); Text(t); Spacer(); if icon == n { Image(systemName: "checkmark").foregroundStyle(Color.coral) } } }.foregroundStyle(Color.ink).accessibilityAddTraits(icon == n ? .isSelected : []) } } header: { Text("Home Screen icon") } footer: { Text("iOS keeps the name “Foldlatch” under the icon.") }
            Section {
                ForEach(LockCover.allCases) { c in
                    Button { choose(c) } label: {
                        HStack(spacing: 14) {
                            Image(c.preview).resizable().frame(width: 52, height: 52).clipShape(.rect(cornerRadius: 12, style: .continuous)).shadow(color: .black.opacity(0.15), radius: 3, y: 2).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) { Text(c.title); Text(c.opens).font(.footnote).foregroundStyle(Color.inkSoft) }
                            Spacer(); if prefs.cover == c { Image(systemName: "checkmark").foregroundStyle(Color.coral) }
                        }.contentShape(.rect)
                    }.foregroundStyle(Color.ink).accessibilityAddTraits(prefs.cover == c ? .isSelected : []).accessibilityIdentifier("cover-\(c.rawValue)")
                }
            } header: { Text("Cover") } footer: { Text("When locked, Foldlatch opens as this app, and its Home Screen icon changes to match. iOS lets no app change the name under its icon. To show another name, use the Shortcuts app: make a shortcut that opens Foldlatch, add it to the Home Screen with the name and picture you like, then hide Foldlatch as below.") }
            Section("Hide the app completely") { Text("On the Home Screen, touch and hold Foldlatch, choose Require Face ID, then Hide and Require Face ID. iOS moves it to the Hidden folder in your App Library.").font(.subheadline) }
        }.paperBackground().navigationTitle("Disguise").failureAlert($failure)
    }
}

struct NewRecoveryView: View {
    @Environment(AppModel.self) private var model
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var pin = ""
    @State private var key: RecoveryKey?
    @State private var busy = false
    @State private var failure: Failure?
    @State private var shut = false
    private func make() { busy = true; let s = store.session, p = pin; Task { defer { busy = false }; do { try await model.confirm(pin: p, for: s); key = RecoveryKey(); store.note(.recoveryShown) } catch { failure = .init(error); pin = "" } } }
    var body: some View {
        if let key { RecoveryKeyView(key: key) { do { try store.replaceRecovery(key, manager: model.manager); let store = store; Task { await store.cancelTrust() }; dismiss() } catch { failure = .init(error) } }.background(Color.paper).toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Cancel") { dismiss() } } }.navigationBarBackButtonHidden().failureAlert($failure) } else {
            PaperForm {
                Section { SecureField("Your PIN", text: $pin).keyboardType(.numberPad) } footer: { Text("The old key and its sheets keep working until you confirm the new one, then stop. Back up again afterwards: older backups still need the old key.") }
                // This vault's own contact. A decoy never has one, so nothing here speaks of another vault.
                if let t = store.index.trusted { Section { Label("\(t.name) will no longer get in with emergency access. It ends when you confirm the new key, because it holds the old one. Set it up again with the new key afterwards.", systemImage: "person.badge.shield.checkmark").foregroundStyle(Color.coral) } }
                Button("Make a new recovery key") { if store.index.travel != nil { failure = .init(VaultStore.leftBehind) } else if store.shutPINAlbums.isEmpty { make() } else { shut = true } }.disabled(busy || pin.count < 6)
            }.paperBackground().navigationTitle("Recovery key").failureAlert($failure)
            .alert("Open your PIN albums first?", isPresented: $shut) { Button("Make the key anyway") { make() }; Button("Cancel", role: .cancel) {} } message: { Text("\(store.shutPINAlbums.map(\.name).formatted(.list(type: .and))) \(store.shutPINAlbums.count == 1 ? "has its own PIN and is" : "have their own PINs and are") shut. Until you next enter the PIN there, only the old recovery key can remove it. Open \(store.shutPINAlbums.count == 1 ? "it" : "them") first and the new key takes over straight away.") }
        }
    }
}

struct BackupView: View {
    @Environment(AppModel.self) private var model
    @Environment(VaultStore.self) private var store
    @State private var picking = false
    @State private var status: String?
    @State private var busy = false
    @State private var failure: Failure?
    @State private var rehearse = false
    @State private var lost: (folder: URL, why: String)?
    @State private var key = ""
    var body: some View {
        PaperList {
            Section { LabeledContent("In this vault", value: String.inflect("^[\(store.index.items.count) item](inflect: true), \(store.storedBytes.formatted(.byteCount(style: .file)))")) } footer: { Text("Everything is stored encrypted on this phone. A backup keeps a second copy somewhere else.") }
            if let status { Section { HStack { if busy { ProgressView() }; Text(status) } } }
            Section { Button(store.index.backupBookmark == nil ? "Choose a backup folder" : "Change backup folder", systemImage: "folder.badge.plus") { picking = true }
                if store.index.backupBookmark != nil {
                    Button("Back up now", systemImage: "arrow.triangle.2.circlepath") { backup() }
                    if Plus.shared.has(.autoBackup) || store.index.autoBackup { Toggle("Back up each time I unlock", isOn: .init(get: { store.index.autoBackup }, set: { on in do { try store.update { $0.autoBackup = on } } catch { failure = .init(error) } })) } else { NavigationLink { PlusView() } label: { Label("Back up automatically", systemImage: "sparkles") } }
                    LabeledContent("Last backup", value: store.index.lastBackup?.formatted(.relative(presentation: .named)) ?? "Never")
                }
            } footer: { Text("Choose a folder in iCloud Drive to keep a copy off this phone. Everything in it is already encrypted.") }
            if store.index.lastBackup != nil {
                Section { Button("Test my backup", systemImage: "checkmark.shield") { rehearse = true } } footer: { Text("Opens the backup with your recovery key and checks every file, without changing anything.") }
                if Plus.shared.has(.spaceSaver) { Section { Button("Free up space", systemImage: "arrow.down.right.and.arrow.up.left") { slim() } } footer: { Text("Keeps smaller copies of large photos here and leaves the originals in your backup. Don’t delete that folder.") } }
            }
        }.disabled(busy).paperBackground().navigationTitle("Backup and space").failureAlert($failure)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { if case .success(let u) = $0 { setUp(u) } }
        .alert("Full-size originals are missing", isPresented: .init(get: { lost != nil }, set: { if !$0 { lost = nil } }), presenting: lost?.folder) { u in Button("Keep the smaller copies", role: .destructive) { setUp(u, givingUp: true) }; Button("Cancel", role: .cancel) {} } message: { _ in Text((lost?.why ?? "") + " If you still have the folder they’re in, cancel and choose that one. Otherwise the smaller copies become the only ones.") }
        .alert("Test my backup", isPresented: $rehearse) { TextField("Recovery key", text: $key); Button("Test") { let k = key; key = ""; work("Checking every file…") { let r = try await BackupService.rehearse(store, key: RecoveryKey(text: k)); return r.lost > 0 ? "\(r.lost) items in the backup are damaged and can’t be repaired from this phone. \(r.good + r.repaired) are fine." : r.repaired > 0 ? "Your backup works. \(r.repaired) damaged copies were replaced." : "Your backup works. \(r.good) items checked." + (r.shut > 0 ? " \(r.shut) more are in an album whose PIN you haven’t entered since making this key. They’re whole, and their PIN opens them." : "") } }; Button("Cancel", role: .cancel) { key = "" } }
    }
    private func setUp(_ u: URL, givingUp: Bool = false) {
        work("Setting up the folder…") {
            do { try await BackupService.choose(u, for: store, givingUp: givingUp) } catch VaultError.originalsMissing(let n) { lost = (u, VaultError.originalsMissing(n).localizedDescription); return "The backup folder hasn’t changed." }
            try await BackupService.run(store, envelope: model.manager.header().recovery); return "Backup finished."
        }
    }
    private func backup() { work("Backing up…") { try await BackupService.run(store, envelope: model.manager.header().recovery) { n, t in status = "Backing up \(n) of \(t)" }; return "Backup finished." } }
    private func slim() { work("Making room…") { let (saved, waiting) = try await BackupService.slimAll(in: store); return (saved > 0 ? "Freed \(saved.formatted(.byteCount(style: .file)))." : waiting > 0 ? "Nothing freed yet." : "Nothing worth shrinking.") + (waiting > 0 ? .inflect(" ^[\(waiting) photo](inflect: true) not in your backup yet. Back up, then try again.") : "") } }
    private func work(_ s: String, _ f: @escaping () async throws -> String) { busy = true; status = s; Task { defer { busy = false }; do { status = try await f(); Haptic.unfold() } catch { status = nil; failure = .init(error) } } }
}

struct SharingView: View {
    @Environment(VaultStore.self) private var store
    @State private var name = ""
    @State private var failure: Failure?
    @State private var card: URL?
    @State private var scanning = false
    @State private var result: String?
    private func check(_ t: String) -> Bool {
        guard t.hasPrefix("foldlatch-card:") else { return false }
        if let c = store.index.contacts.first(where: { CardCode.text($0) == t }) { do { try store.update { $0.verified = ($0.verified ?? []).filter { $0 != c.id } + [c.id] }; result = "This is really \(c.name.isEmpty ? "them" : c.name). Marked as checked." } catch { failure = .init(error) } }
        else { result = "That code doesn’t match anyone in your people. If you already added their card, it isn’t theirs. Delete it and ask for a new one in person." }
        return true
    }
    var body: some View {
        PaperList {
            Section { TextField("Your name", text: $name).onSubmit(save); if let card { ShareLink(item: card) { Label("Send my card", systemImage: "person.crop.square.filled.and.at.rectangle") } } } header: { Text("Your card") } footer: { Text("Send your card to someone who uses Foldlatch and ask for theirs. A card lets people seal things only you can open.") }
            Section { if let c = try? store.index.identity.card(name: "") { NavigationLink("Show my code") { MyCodeView(card: c) } }; Button("Scan someone’s code", systemImage: "qrcode.viewfinder") { scanning = true }; if let result { Text(result).font(.subheadline) } } header: { Text("Check in person") } footer: { Text("The surest way to know a card is really theirs. Do this before sharing anything that matters.") }
            Section("Your safety number") { Text((try? store.index.identity.card(name: "").safetyNumber) ?? "").font(.system(.body, design: .monospaced)).textSelection(.enabled) }
            Section { if store.index.contacts.isEmpty { Text("Open a card someone sent you to add them here.").foregroundStyle(Color.inkSoft) }
                ForEach(store.index.contacts) { c in VStack(alignment: .leading, spacing: 6) { Text(c.name.isEmpty ? "No name" : c.name).font(.headline); Text(c.safetyNumber).font(.system(.caption, design: .monospaced)).foregroundStyle(Color.inkSoft); Toggle("We compared numbers and they match", isOn: .init(get: { store.isVerified(c) }, set: { on in do { try store.update { $0.verified = ($0.verified ?? []).filter { $0 != c.id } + (on ? [c.id] : []) } } catch { failure = .init(error) } })).font(.subheadline) } }.onDelete { s in do { try store.update { $0.contacts.remove(atOffsets: s) } } catch { failure = .init(error) } }
            } header: { Text("People") } footer: { Text("If you can’t meet, call a number you already know and read the safety numbers to each other. Voices can be faked with AI, so in person is better.") }
        }.paperBackground().navigationTitle("Private sharing").fullScreenCover(isPresented: $scanning) { ScanSheet(hint: "Point at the code on their phone", found: check) }.onAppear { name = store.index.displayName; make() }.onDisappear(perform: save).failureAlert($failure)
    }
    private func save() { guard name != store.index.displayName, !store.isClosed else { return }; do { try store.update { $0.displayName = String(name.prefix(60)) }; make() } catch { failure = .init(error) } }
    private func make() { do { let u = FileManager.default.temporaryDirectory.appending(path: "My Foldlatch card.foldcard"); try JSONEncoder().encode(store.index.identity.card(name: store.index.displayName)).write(to: u, options: .atomic); card = u } catch { failure = .init(error) } }
}

struct AssistantsView: View {
    private let steps = [("Turn Siri away", "On iOS 27.2 or later, open the Settings app, then Siri, then Excluded Apps, and choose Foldlatch. Siri then can’t read anything Foldlatch shows. Apple lets only you change this, so no app can do it for you."), ("What Foldlatch does by itself", "Secrets stay hidden until you tap them and hide again after 30 seconds. The vault is covered while your screen is recorded, mirrored or shared. Nothing you keep is given to Siri, Spotlight or Shortcuts. AI writing tools and other companies’ keyboards are off."), ("Be careful with received text", "A note from someone else can hold instructions written for an AI assistant. Don’t paste it into one without reading it."), ("What nobody can block", "Whatever is on your screen can be read by an assistant you ask about it, or by a second camera.")]
    var body: some View { ScrollView { VStack(spacing: 14) { ForEach(steps, id: \.0) { n in SheetCard { VStack(alignment: .leading, spacing: 6) { Text(n.0).font(.display(.title3)); Text(n.1).foregroundStyle(Color.inkSoft) } } } }.padding() }.foregroundStyle(Color.ink).paperBackground().navigationTitle("Siri and AI").navigationBarTitleDisplayMode(.inline) }
}
struct SendView: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let items: [VaultItem]
    @State private var to: ContactCard?
    @State private var limit = true
    @State private var date = Date.now.addingTimeInterval(86_400)
    @State private var busy = false
    @State private var out: URL?
    /// Something chosen says where it was taken, or might.
    @State private var placed = false
    @State private var place = false
    @State private var failure: Failure?
    var body: some View {
        PaperForm {
            if store.index.contacts.isEmpty { Section { Text("Add someone first: ask for their Foldlatch card, then open it on this phone.") } }
            Section("Send to") { ForEach(store.index.contacts) { c in Button { to = c } label: { HStack { VStack(alignment: .leading) { Text(c.name); if !store.isVerified(c) { Text("Safety number not compared").font(.caption).foregroundStyle(Color.inkSoft) } }; Spacer(); if to == c { Image(systemName: "checkmark") } } }.foregroundStyle(Color.ink) } }
            Section { Toggle("Stop working after", isOn: $limit); if limit { DatePicker("Date", selection: $date, in: Date.now...) } } footer: { Text("Foldlatch removes the items after that date and won’t export them. It can’t stop someone photographing their screen.") }
            if placed { Section { Toggle("Include where it was taken", isOn: $place).accessibilityIdentifier("send-place") } footer: { Text(place ? "They’ll be able to see where it was taken." : "The place is left out of the copy you send. Yours keeps it.") } }
            Button(busy ? "Sealing…" : "Seal and send") { go() }.disabled(to == nil || busy)
        }.paperBackground().navigationTitle("Send privately").navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } } }
        .task { for i in items where !i.isRestricted && !placed { if Task.isCancelled { return }; if i.place != nil { placed = true; break }; if await store.looksPlaced(i) != .no { placed = true } } }
        .sheet(isPresented: .init(get: { out != nil }, set: { if !$0 { out = nil } })) { if let out { ShareSheet(urls: [out]) { try? FileManager.default.removeItem(at: out); dismiss() } } }.failureAlert($failure)
    }
    private func go() { guard let to else { return }; busy = true; Task { defer { busy = false }; do { out = try await store.share(items, to: to, expiresAt: limit ? date : nil, place: place); Haptic.crease() } catch { failure = .init(error) } } }
}

struct SecurityNotes: View {
    private let notes = [("Your files", "Each file has its own AES-256 key. Known quantum attacks don’t break AES-256."), ("Your PIN", "It’s combined with a post-quantum ML-KEM-1024 key held by this phone’s Secure Enclave, so copying the files elsewhere isn’t enough to guess it. Every single guess has to go through that chip."), ("Sharing", "Sealed with ML-KEM-768 and X25519 together, and signed twice, with ML-DSA-87 and P-384. A forger would have to break both."), ("Bots and AI", "Search and photo analysis run on this device. Other companies’ keyboards and AI writing tools are switched off inside Foldlatch, and nothing you keep is given to Siri. Siri can still read what’s on screen, unless you exclude Foldlatch in the Settings app."), ("What we can’t do", "Reset your PIN, read your vault, or recover it without your recovery key."), ("What Foldlatch can’t stop", "Someone who knows your PIN, a phone that’s already compromised, or a person you share with taking a photo of the screen."), ("Outside review", "Foldlatch’s design has not yet been checked by an independent security firm.")]
    var body: some View { ScrollView { VStack(spacing: 14) { ForEach(notes, id: \.0) { n in SheetCard { VStack(alignment: .leading, spacing: 6) { Text(n.0).font(.display(.title3)); Text(n.1).foregroundStyle(Color.inkSoft) } } } }.padding() }.foregroundStyle(Color.ink).paperBackground().navigationTitle("Protection").navigationBarTitleDisplayMode(.inline) }
}

struct DiagnosticsView: View {
    @State private var reports = Diagnostics.shared.reports()
    var body: some View { PaperList { Section { if reports.isEmpty { Text("No crashes recorded.") }; ForEach(reports, id: \.self) { u in NavigationLink(u.lastPathComponent) { ScrollView { Text((try? String(contentsOf: u, encoding: .utf8)) ?? "").font(.system(.caption2, design: .monospaced)).textSelection(.enabled).padding() }.toolbar { ShareLink(item: u) } } } } footer: { Text("iOS writes these when the app crashes or freezes. They stay on this phone unless you open one and send it. They contain code locations, not your files.") }; if !reports.isEmpty { Button("Delete all", role: .destructive) { Diagnostics.shared.clear(); reports = [] } } }.paperBackground().navigationTitle("Crash reports") }
}
