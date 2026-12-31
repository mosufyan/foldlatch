import SwiftUI

struct LockScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scene
    @State private var showPad = false
    var body: some View {
        Group {
            switch showPad ? .none : model.prefs.cover {
            case .calculator: CalculatorCover { showPad = true }
            case .notes: NotesCover { showPad = true }
            case .stopwatch: StopwatchCover { showPad = true }
            case .none: LockView()
            }
        }
        // The cover is back the next time anyone looks. Not while a recovery key is being typed, which may mean a trip to another app for it.
        .onChange(of: scene) { _, p in if p == .background, model.keysShown == 0 { showPad = false } }
    }
}

struct LockView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scene
    @State private var pin = ""
    @State private var message: String?
    @State private var shake = 0
    @State private var recovering = false
    @State private var asked = false
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(light: 0x2A2C56, dark: 0x1D1F42), .night], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            ViewThatFits(in: .vertical) { VStack(spacing: 28) { mark; pad }; HStack(spacing: 50) { mark; pad } }.padding()
        }
        .environment(\.colorScheme, .dark)
        .sheet(isPresented: $recovering) { RecoverView().modifier(ShowsKey()) }
        .onChange(of: scene, initial: true) { _, p in if p == .active, !asked, model.prefs.biometrics { asked = true; face() } }
    }
    private var mark: some View {
        VStack(spacing: 14) {
            FoldMark(size: 92)
                .keyframeAnimator(initialValue: 0.0, trigger: shake) { v, x in v.offset(x: x) } keyframes: { _ in KeyframeTrack { CubicKeyframe(-12, duration: 0.07); CubicKeyframe(10, duration: 0.09); CubicKeyframe(-6, duration: 0.08); SpringKeyframe(0, duration: 0.2) } }
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                let wait = model.lockedFor
                Text(wait > 0 ? "Try again in \(Duration.seconds(wait.rounded(.up)).formatted(.time(pattern: wait >= 3600 ? .hourMinuteSecond : .minuteSecond)))" : message ?? "Enter your PIN")
                    .font(.display(.title3)).foregroundStyle(.white).multilineTextAlignment(.center).contentTransition(.numericText())
            }
            if model.prefs.breakIn { Label("Failed attempts are photographed", systemImage: "camera").font(.caption).foregroundStyle(.white.opacity(0.75)) }
        }
    }
    private var pad: some View {
        VStack(spacing: 16) {
            PINPad(pin: $pin, busy: model.isChecking, leading: model.prefs.biometrics ? (Biometrics.symbol, "Use \(Biometrics.name)", face) : nil, submit: go)
            Button("Forgot PIN?") { recovering = true }.font(.subheadline).foregroundStyle(.white.opacity(0.8)).frame(minHeight: 44)
        }
    }
    private func go() {
        let p = pin; guard model.lockedFor <= 0 else { pin = ""; shake += 1; Haptic.refuse(); return }
        Task { do { try await model.unlock(pin: p) } catch { pin = ""; shake += 1; Haptic.refuse(); message = said(error); AccessibilityNotification.Announcement(message!).post() } }
    }
    /// With both needed, the words are the same whichever was wrong, so they say nothing about a guessed PIN.
    private func said(_ e: Error) -> String { e as? VaultError == .wrongPIN && model.manager.needsFace ? "Your PIN or \(Biometrics.name) didn’t match. If you changed the one enrolled on this device, use Forgot PIN." : e.localizedDescription }
    private func face() { Task { do { try await model.unlockWithBiometrics() } catch { message = "Enter your PIN" } } }
}

struct ShowsKey: ViewModifier {
    @Environment(AppModel.self) private var model
    func body(content: Content) -> some View { content.onAppear { model.keysShown += 1 }.onDisappear { model.keysShown -= 1 } }
}

struct RecoverView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var second = ""
    @State private var pin = ""
    @State private var again = ""
    @State private var sheets = false
    @State private var busy = false
    @State private var failure: Failure?
    var body: some View {
        NavigationStack {
            PaperForm {
                Section { Picker("I have", selection: $sheets) { Text("Recovery key").tag(false); Text("Two sheets").tag(true) }.pickerStyle(.segmented) }
                Section(sheets ? "First sheet" : "Recovery key") { keyField($key) }
                if sheets { Section("Second sheet") { keyField($second) } }
                Section { SecureField("New PIN", text: $pin).keyboardType(.numberPad); SecureField("Repeat new PIN", text: $again).keyboardType(.numberPad) } footer: { Text("6 to 12 digits.") }
                Section { Button(busy ? "Opening…" : "Open my vault") { go() }.disabled(busy || key.isEmpty || pin.count < 6 || pin != again) }
            }
            .paperBackground().navigationTitle("Forgot PIN").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } } }.failureAlert($failure)
        }
    }
    private func keyField(_ b: Binding<String>) -> some View { TextField("XXXX-XXXX-…", text: b, axis: .vertical).font(.system(.body, design: .monospaced)).textInputAutocapitalization(.characters).autocorrectionDisabled() }
    private func go() {
        busy = true
        Task { defer { busy = false }; do { try await model.recover(sheets ? RecoverySheets.combine(key, second) : RecoveryKey(text: key), newPIN: pin); dismiss() } catch { failure = .init(error); Haptic.refuse() } }
    }
}

