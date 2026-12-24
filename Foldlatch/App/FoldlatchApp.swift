import AuthenticationServices
import SwiftUI

/// Third-party keyboards can send what is typed to their makers, including AI services, so the vault refuses them.
final class AppDelegate: NSObject, UIApplicationDelegate {
    /// If the app was stopped in the middle of a job, whatever it was working on goes before anything else happens.
    func application(_ application: UIApplication, willFinishLaunchingWithOptions o: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool { Self.sweep(); return true }
    static func sweep(_ dir: URL = FileManager.default.temporaryDirectory) { let fm = FileManager.default; for u in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] where !u.lastPathComponent.hasPrefix("incoming-") { try? fm.removeItem(at: u) } } // shares still sealed and waiting for the PIN may stay a day
    func application(_ application: UIApplication, shouldAllowExtensionPointIdentifier id: UIApplication.ExtensionPointIdentifier) -> Bool { id != .keyboard }
}

@main struct FoldlatchApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel.shared
    /// Alerts show their safe choice in ink, so only a destructive choice is red.
    init() { UIView.appearance(whenContainedInInstancesOf: [UIAlertController.self]).tintColor = UIColor(Color.ink) }
    var body: some Scene { WindowGroup { RootView().environment(model).tint(.coral).preferredColorScheme(model.prefs.appearance.scheme).task { if let n = UIApplication.shared.alternateIconName, let new = ["IconPages": "IconNotes", "IconPlain": "IconTimer", "IconSky": "IconTimer"][n] { try? await UIApplication.shared.setAlternateIconName(new) } }.writingToolsBehavior(.disabled).onOpenURL { model.open($0) }.onContinueUserActivity(ASCredentialExchangeActivity) { a in if let t = a.userInfo?[ASCredentialImportToken] as? UUID { model.pendingArrival = .init(id: t) } }.task { Diagnostics.shared.start(); Plus.shared.start()
        #if DEBUG
        TestSupport.plan()
        #endif
        } } }
}

@MainActor enum UIHostingControllerFactory {
    static func shield() -> UIViewController { UIHostingController(rootView: ZStack { Color.night.ignoresSafeArea(); if AppModel.shared.prefs.cover == .none { FoldMark(size: 110) } }) }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scene
    @Environment(\.isSceneCaptured) private var captured
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var doors = 1.0 // 1 shut, 0 open
    var body: some View {
        ZStack {
            Color.paper.ignoresSafeArea()
            switch model.phase {
            case .onboarding: OnboardingView().transition(.opacity)
            case .locked where model.cover != nil: CoverPage(url: model.cover!).transition(.identity)
            case .locked: LockScreen().transition(.identity)
            case .unlocked(let store): MainView().environment(store).id(ObjectIdentifier(store)).transition(.identity)
            }
            if model.store != nil, doors > 0 { FoldingDoors(closed: doors).allowsHitTesting(false) }
        }
        .alert("Couldn’t open that file", isPresented: .init(get: { model.openError != nil }, set: { if !$0 { model.openError = nil } })) { Button("OK") {} } message: { Text(model.openError ?? "") }
        .onChange(of: model.store == nil, initial: true) { _, locked in
            shield() // a recording that began on the lock screen changes nothing else
            if locked { doors = 1 } else { withAnimation(still ? .easeOut(duration: 0.25) : .spring(duration: 0.85, bounce: 0.08)) { doors = 0 } }
        }
        .onChange(of: scene) { _, p in model.scene(p); shield() }
        .onChange(of: captured) { shield() }.onChange(of: model.keysShown) { shield() }
    }
    private func shield() { PrivacyShield.shared.set((scene != .active || captured) && (model.store != nil || model.keysShown > 0)) }
}

/// Two sheets that swing apart as the vault opens.
struct FoldingDoors: View, Animatable {
    var closed: Double
    var animatableData: Double { get { closed } set { closed = newValue } }
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        if still { Color.night.opacity(closed).ignoresSafeArea() } else {
            HStack(spacing: 0) {
                LinearGradient(colors: [.night, Color(light: 0x2B2D57, dark: 0x1D1F42)], startPoint: .leading, endPoint: .trailing).rotation3DEffect(.degrees(-92 * (1 - closed)), axis: (0, 1, 0), anchor: .leading, perspective: 0.6)
                LinearGradient(colors: [Color(light: 0x23254A, dark: 0x171937), .night], startPoint: .leading, endPoint: .trailing).rotation3DEffect(.degrees(92 * (1 - closed)), axis: (0, 1, 0), anchor: .trailing, perspective: 0.6)
            }.ignoresSafeArea().opacity(min(1, closed * 4))
        }
    }
}
