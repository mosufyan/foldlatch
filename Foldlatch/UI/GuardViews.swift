import SwiftUI

/// Shows its content only when nothing has to wait. Otherwise explains, and lets the owner start the hour.
struct Slowed<C: View>: View {
    static var why: String { VaultError.mustWait.localizedDescription }
    @Environment(VaultStore.self) private var store
    @ViewBuilder var content: C
    var body: some View { if store.index.mustWait { SlowDownView() } else { content } }
}
struct SlowDownView: View {
    @Environment(AppModel.self) private var model
    @Environment(VaultStore.self) private var store
    @State private var pin = ""
    @State private var asking: (() -> Void)?
    @State private var failure: Failure?
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            PaperForm {
                if let s = store.index.slow {
                    switch s.state() {
                    case .idle: Section { Button("Start the one-hour wait") { confirm { save { $0.slow?.ask() } } } } footer: { Text("Changing the PIN, a new recovery key, turning on \(Biometrics.name) or AutoFill, and turning this off all wait an hour first. Locking and stopping a share never wait.") }
                    case .waiting(let t): Section { LabeledContent("Ready in", value: Duration.seconds(t).formatted(.time(pattern: .minuteSecond))); Button("Cancel the wait", role: .destructive) { save { $0.slow?.asked = nil } } } footer: { Text("You can lock Foldlatch and come back. Restarting the phone begins the hour again. If you didn’t ask for this, cancel it and change your PIN afterwards.") }
                    case .open(let t): Section { LabeledContent("Changes allowed for", value: Duration.seconds(t).formatted(.time(pattern: .minuteSecond))); Button("Close now") { save { $0.slow?.asked = nil } } }; Section { Button("Stop slowing down big changes") { confirm { save { $0.slow = nil } } } }
                    }
                } else { Section { Button("Slow down big changes") { save { $0.slow = SlowDown() } } } footer: { Text("For a phone snatched while the vault is open, or someone who saw your PIN. Changes that could shut you out or let them in will need an hour’s wait. Don’t turn this on if you may need to change things in a hurry.") } }
            }
        }.paperBackground().navigationTitle("Slow down big changes").failureAlert($failure)
        .alert("Confirm it’s you", isPresented: .init(get: { asking != nil }, set: { if !$0 { asking = nil } })) { [asking] in SecureField("Your PIN", text: $pin).keyboardType(.numberPad); Button("Continue") { let p = pin; pin = ""; Task { do { try await model.confirm(pin: p, for: store.session); guard await Reauth.ask("Confirm a big change") else { return }; asking?() } catch { failure = .init(error) } } }; Button("Cancel", role: .cancel) { pin = "" } }
    }
    private func confirm(_ go: @escaping () -> Void) { asking = go }
    private func save(_ f: (inout VaultIndex) -> Void) { do { try store.update(f); Haptic.crease() } catch { failure = .init(error) } }
}

/// A reminder while a call is on, where codes and keys are shown. It warns and never blocks, since the call may be a real emergency.
struct CallNotice: ViewModifier {
    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .top) { if CallWatch.shared.onCall { VStack(alignment: .leading, spacing: 4) { Label("Is someone on this call asking for this?", systemImage: "phone.badge.waveform").font(.headline); Text("Hang up. No bank, company or police officer needs your codes, cards or keys. Foldlatch never calls you.").font(.subheadline) }.foregroundStyle(.white).padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Color.coralFill, in: .rect(cornerRadius: 18)).padding(.horizontal).accessibilityElement(children: .combine) } }
    }
}

struct QuickCoverView: View {
    @Environment(AppModel.self) private var model
    @Environment(VaultStore.self) private var store
    @State private var failure: Failure?
    @State private var trying: URL?
    private var cover: Cover { store.index.cover ?? Cover() }
    private func set(_ f: (inout Cover) -> Void) { var c = cover; f(&c); do { try store.update { $0.cover = c } } catch { failure = .init(error) } }
    var body: some View {
        @Bindable var prefs = model.prefs
        PaperForm {
            Section { Toggle("Lock when I turn the phone over", isOn: $prefs.faceDown).onChange(of: prefs.faceDown) { model.motionSettingChanged() } } footer: { Text("Turn the phone onto its face, on a table or against you. The vault locks at once, and any video stops.") }
            if prefs.faceDown {
                Section { Toggle("Then show something ordinary", isOn: .init(get: { store.index.cover != nil }, set: { on in do { try store.update { $0.cover = on ? Cover() : nil } } catch { failure = .init(error) } })) } footer: { Text("Whoever looks sees a web page, as if you’d been reading it.") }
                if store.index.cover != nil {
                    Section("What they see") {
                        Picker("Page", selection: .init(get: { cover.topic }, set: { t in set { $0.topic = t; $0.text = "" } })) { Text("The latest in AI").tag(Cover.Topic.ai); Text("Technology").tag(Cover.Topic.tech); Text("Science").tag(Cover.Topic.science); Text("Recipes").tag(Cover.Topic.recipes); Text("Football").tag(Cover.Topic.football); Text("Travel").tag(Cover.Topic.travel); Text("My own search").tag(Cover.Topic.search); Text("My own web page").tag(Cover.Topic.page) }
                        if cover.topic == .search { TextField("What to search for", text: .init(get: { cover.text }, set: { t in set { $0.text = t } })) }
                        if cover.topic == .page { TextField("https://", text: .init(get: { cover.text }, set: { t in set { $0.text = t } })).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled() }
                        if cover.topic != .page { Picker("Search with", selection: .init(get: { cover.engine }, set: { e in set { $0.engine = e } })) { ForEach(Cover.Engine.allCases, id: \.self) { Text($0.rawValue).tag($0) } } }
                    }
                    Section { Picker("Show it", selection: .init(get: { cover.outside }, set: { o in set { $0.outside = o } })) { Text("Here, at once").tag(false); Text("In your web browser").tag(true) } } footer: { Text(cover.outside ? "iOS shows a small “Foldlatch” button at the top of the screen for a while, which can give you away." : "To come back, press and hold the address at the top, or leave and reopen Foldlatch. Your PIN is needed either way.") }
                    Section { Button("Try it") { model.hide() } } footer: { Text("Try it once now. Some search sites show a cookie question the first time, which looks less natural. The page needs a connection, and the site sees your visit.") }
                }
            }
        }.paperBackground().navigationTitle("Quick cover").failureAlert($failure)
    }
}

/// An ordinary web page over the locked vault. The vault’s keys are already gone when it appears.
struct CoverPage: View {
    @Environment(AppModel.self) private var model
    let url: URL
    @State private var b = Browser(guarded: false)
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) { Image(systemName: "lock.fill").font(.caption); Text(b.web.url?.host() ?? url.host() ?? "").font(.subheadline).lineLimit(1) }
                .foregroundStyle(Color(uiColor: .label)).padding(.horizontal, 18).frame(maxWidth: .infinity, minHeight: 42).background(Color(uiColor: .secondarySystemBackground), in: .capsule).padding(.horizontal, 14).padding(.vertical, 6)
                .contentShape(.rect).onLongPressGesture(minimumDuration: 1) { model.uncover() }.accessibilityElement(children: .combine).accessibilityIdentifier("cover-address").accessibilityAction(named: "Go back") { model.uncover() }
            Web(web: b.web)
            HStack { Button("Back", systemImage: "chevron.left") { b.web.goBack() }.disabled(!b.canBack); Spacer(); Button("Forward", systemImage: "chevron.right") { b.web.goForward() }.disabled(!b.canForward); Spacer(); Button("Reload", systemImage: "arrow.clockwise") { b.web.reload() } }.labelStyle(.iconOnly).font(.title3).tint(Color(uiColor: .systemBlue)).padding(.horizontal, 34).padding(.vertical, 12)
        }.background(Color(uiColor: .systemBackground)).onAppear { b.save = { u, _ in try? FileManager.default.removeItem(at: u.deletingLastPathComponent()) }; b.address = url.absoluteString; b.go() }
    }
}
