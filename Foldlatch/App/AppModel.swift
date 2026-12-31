import SwiftUI

@MainActor @Observable final class AppModel {
    enum Phase { case onboarding, locked, unlocked(VaultStore) }
    static let shared: AppModel = {
        #if DEBUG
        if let m = TestSupport.model() { return m }
        #endif
        return AppModel()
    }()

    let manager: KeyManager
    let prefs = Preferences()
    private(set) var phase: Phase
    private(set) var lockout = Lockout()
    /// False until the saved count of wrong PINs has been read. Nothing may be guessed, or saved over it, before that.
    @ObservationIgnored private var lockoutKnown = false
    private(set) var isChecking = false
    /// Waiting until the vault opens.
    var pendingAction: VaultAction?
    var pendingFiles: [URL] = []
    /// A two-factor setup link another app opened. Kept in memory only, until the vault opens.
    var pendingCode: CodeSetup?
    /// Another password app is waiting to hand its records over. Nothing is read until the vault opens.
    var pendingArrival: Arrival?
    /// An invitation to a chat, opened before the vault was.
    var pendingInvite: String?
    struct Arrival: Identifiable { let id: UUID }
    /// The page shown over the locked vault after the phone is turned over.
    private(set) var cover: URL?
    /// Messages wait for their own vault. One about the main vault must never appear in the decoy.
    struct Notice: Equatable { let vault: UUID, text: String }
    var notices: [Notice] = []
    /// Vaults that are locked but still saving one last thing.
    @ObservationIgnored private var draining: [VaultStore] = []
    var openError: String?
    /// Screens showing or asking for a recovery key while no vault is open. They're covered like the vault itself.
    var keysShown = 0
    var newAttempts = 0
    @ObservationIgnored private var background: UIBackgroundTaskIdentifier = .invalid
    @ObservationIgnored private var lockTask: Task<Void, Never>?
    /// When the app left the screen with the vault still open, by the clock that date changes can't move.
    @ObservationIgnored var leftAt: Double?
    #if DEBUG
    /// Stands in for the face check in a test.
    @ObservationIgnored var testFace: SecondFactor.Answer?
    #endif
    @ObservationIgnored private let motion = FaceDownMonitor()

    init(_ manager: KeyManager = KeyManager(root: KeyManager.defaultRoot)) {
        self.manager = manager; phase = manager.exists ? .locked : .onboarding
        readLockout(); Self.clearTemporaryFiles(stale: true); pendingFiles = Self.incomingFiles()
        VaultCommands.handler = { [weak self] in self?.handle($0) }
        if let p = VaultCommands.pending { VaultCommands.pending = nil; handle(p) }
    }
    var store: VaultStore? { if case .unlocked(let s) = phase { s } else { nil } }
    /// True when this isn't the vault on screen, for example because it locked and was opened again as another copy.
    func isOther(_ s: VaultStore) -> Bool { store !== s }
    func tell(_ text: String, about vault: UUID) { notices.append(.init(vault: vault, text: text)) }
    @discardableResult private func readLockout() -> Bool {
        if !lockoutKnown, let l = Lockout.load() { lockout = l; lockout.rebase(); try? lockout.save(); lockoutKnown = true }
        return lockoutKnown
    }
    private func clearLockout() { lockout = Lockout(); try? lockout.save() }
    var lockedFor: Double { var l = lockout; return l.remaining() }
    var log: BreakInLog { BreakInLog(root: manager.root) }

    // MARK: Opening

    /// The failure is saved before the PIN is checked, so force-quitting can't buy free guesses.
    /// `pad`: typed on the lock screen's keypad. A cover's calculator or search also unlocks, but its wrong guesses never count toward erasing.
    func unlock(pin: String, pad: Bool = true) async throws {
        let manager = manager, answer = await askFace(), face = answer.data
        do {
            let s = try await guess { try manager.unlock(pin: pin, face: face, erasing: true) }
            try enter(s)
        } catch VaultError.eraseRequested { eraseEverything() }
        catch VaultError.wrongPIN {
            // Once the enrolled face has changed no PIN opens the main vault, so its owner's right PIN mustn't count toward erasing it.
            // The wait has grown all the same. A face that was only cancelled or refused does count, or cancelling would switch erasing off.
            let pad = pad && !answer.isGone
            if pad { lockout.strikes = (lockout.strikes ?? 0) + 1; try? lockout.save() }
            // No photo is taken first: it would land after the erase and be the one thing left behind.
            if pad, prefs.eraseAfter > 0, (lockout.strikes ?? 0) >= prefs.eraseAfter { eraseEverything(); return }
            recordAttempt(); throw VaultError.wrongPIN
        }
    }
    /// Everything this app keeps is removed, and it opens as if just installed. The keys go first, so what follows can't be stopped half way with anything readable left.
    func eraseEverything() {
        for d in draining { d.close() }; draining = []; endBackground()
        manager.destroy(); Task { await ExpiryReminders.schedule([], on: false) }; Biometrics.disable(); SecondFactor.delete(); VaultStore.forgetAutoFill(); clearLockout(); Keychain.delete(Lockout.albums)
        try? FileManager.default.removeItem(at: URL.cachesDirectory.appending(path: "diagnostics"))
        if let id = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: id) }
        prefs.reload(); Self.clearTemporaryFiles(); cover = nil; openError = nil; keysShown = 0; lockTask?.cancel(); lockTask = nil; pendingAction = nil; pendingFiles = []; pendingCode = nil; pendingArrival = nil; pendingInvite = nil; notices = []; newAttempts = 0
        UIApplication.shared.setAlternateIconName(nil); phase = .onboarding
    }

    private func askFace() async -> SecondFactor.Answer {
        guard manager.needsFace else { return .refused }
        #if DEBUG
        if let testFace { return testFace }
        #endif
        return await SecondFactor.ask()
    }
    /// Every check of a typed PIN goes through here, inside and outside the vault, and shares one count of failures.
    /// Only the main PIN clears it. Otherwise someone given the decoy PIN could use it to reset the wait.
    /// `refund: false` keeps the try counted even when it works, for answers that could tell a stranger something about the main PIN.
    private func guess(refund: Bool = true, _ work: @escaping @Sendable () throws -> VaultSession) async throws -> VaultSession {
        guard !isChecking else { throw VaultError.busy }
        guard readLockout(), lockedFor <= 0 else { throw VaultError.lockedOut }
        isChecking = true; defer { isChecking = false }
        let before = lockout; lockout.fail()
        do { try lockout.save() } catch { lockout = before; throw error } // an uncounted guess isn't allowed
        do {
            let s = try await Task.detached(priority: .userInitiated, operation: work).value
            if s.isPrimary { lockout = Lockout() } else if refund { lockout = before }; try? lockout.save(); return s
        } catch VaultError.wrongPIN { throw VaultError.wrongPIN } catch VaultError.pinUnavailable { throw VaultError.pinUnavailable } catch {
            lockout = before; try? lockout.save(); throw error // not a wrong guess
        }
    }
    func confirm(pin: String, for session: VaultSession) async throws {
        let manager = manager, face = await askFace().data
        _ = try await guess { let s = try manager.unlock(pin: pin, face: face); guard s.vaultID == session.vaultID else { throw VaultError.wrongPIN }; return s }
    }
    func changePIN(from old: String, to new: String, for session: VaultSession) async throws {
        let manager = manager, face = await askFace().data
        if session.isPrimary, manager.needsFace, face == nil { throw VaultError.faceNeeded }
        _ = try await guess { let s = try manager.unlock(pin: old, face: face); guard s.vaultID == session.vaultID else { throw VaultError.wrongPIN }; return s }
        // "Choose a different PIN" would confirm a guess at the main PIN, so from the decoy every new PIN counts as a try.
        _ = try await guess(refund: session.isPrimary) { try manager.changePIN(for: session, to: new, face: face); return session }
        store?.note(.pinChanged)
    }
    /// Turns "PIN and face together" on or off for the main vault.
    func setNeedsFace(_ on: Bool, pin: String, for session: VaultSession) async throws {
        guard session.isPrimary else { throw VaultError.unsupported }
        try await confirm(pin: pin, for: session); let manager = manager, face = on ? try SecondFactor.create() : nil
        do { _ = try await guess { try manager.changePIN(for: session, to: pin, face: face); return session } } catch { if on { SecondFactor.delete() }; throw error }
        // Face alone must no longer be enough.
        if on { Biometrics.disable(); prefs.biometrics = false; try? store?.setAutoFill(false) } else { SecondFactor.delete() }
    }
    func unlockWithBiometrics() async throws { let s = try await Biometrics.unlock(); try enter(s); clearLockout() }

    func enter(_ s: VaultSession, identity: Identity? = nil, rebound: Bool = false) throws {
        if store != nil { return }
        // If this vault is still finishing a save, carry on with that copy. Two copies of one vault must never be open together,
        // and waiting could take long. The other vault opens beside it.
        let v: VaultStore
        if let i = draining.firstIndex(where: { $0.session.vaultID == s.vaultID && !$0.isClosed }) { v = draining.remove(at: i); v.reopen(); if draining.isEmpty { endBackground() } }
        else { v = try VaultStore(root: manager.root, session: s, identity: identity) }
        if rebound, let old = v.index.decoyVaultID {
            try v.update { $0.decoyVaultID = nil }; try? FileManager.default.removeItem(at: VaultFiles.directory(root: manager.root, id: old))
            tell("Your decoy vault couldn’t be carried over to this device. You can make a new one in Settings.", about: s.vaultID)
        }
        if rebound, v.index.eraseSet == true { try? v.update { $0.eraseSet = nil }; tell("Your erase PIN was turned off while moving to this device. Set it again in Settings, Emergency erase.", about: s.vaultID) }
        if s.isPrimary, v.index.keepsLog == true, !prefs.breakIn { prefs.breakIn = true; tell("Recording of failed attempts was turned off from your decoy vault. It’s on again.", about: s.vaultID) }
        newAttempts = s.isPrimary ? log.count(since: UserDefaults.standard.double(forKey: "attemptsSeen")) : 0
        phase = .unlocked(v); Haptic.unfold()
        #if DEBUG
        TestSupport.seed(v)
        #endif
        takeSaved()
        motion.start(when: prefs.faceDown) { [weak self] in self?.hide() }
        if v.index.slow != nil {
            v.rebaseSlow(); if v.index.slow?.state() != .idle { tell("Someone who opened this vault asked to make big changes. If that wasn’t you, cancel it in Settings, Slow down big changes, then change your PIN.", about: s.vaultID) }
        }
        if s.isPrimary, v.index.recoveryUnconfirmed == true { tell("You haven’t confirmed that you saved your recovery key. Make a new one in Settings, Recovery key, so you can’t be locked out.", about: s.vaultID) }
        // The PIN check can finish after the app has left the screen. Don't leave an open vault behind.
        if UIApplication.shared.applicationState == .background { lock(); return }
        if showsStatus { LiveStatus.start(.open) }
        if v.index.needsRescue == true { Task { if let n = try? await v.rescue(), n > 0 { tell("Foldlatch found \(n) file\(n == 1 ? "" : "s") missing from the damaged list and put them back.", about: s.vaultID) } } }
    }
    func recover(_ key: RecoveryKey, newPIN: String) async throws {
        try WeakPIN.check(newPIN)
        let manager = manager
        let (s, rebound) = try await Task.detached { () -> (VaultSession, Bool) in
            let s = try manager.unlock(recovery: key)
            do { try manager.changePIN(for: s, to: newPIN); return (s, false) } catch VaultError.deviceKeyMissing { try manager.rebind(s, pin: newPIN); return (s, true) }
        }.value
        lockoutKnown = true; clearLockout(); try enter(s, rebound: rebound)
    }

    private func takeSaved() {
        guard let v = store, let n = try? v.absorbSaved(), n > 0 else { return }
        tell(n == 1 ? "The login you saved from another app is now in Records." : "\(n) logins you saved from other apps are now in Records.", about: v.session.vaultID)
    }

    // MARK: Locking

    /// Locks without a sound or a buzz, then shows the page the owner chose.
    func hide() {
        guard let s = store else { return }
        let c = s.index.cover, u = c?.url; if c?.outside != true { cover = u }
        lock(quietly: true); if c?.outside == true, let u { UIApplication.shared.open(u) }
    }
    func uncover() { cover = nil }
    func lock(quietly: Bool = false) {
        lockTask?.cancel(); lockTask = nil; leftAt = nil
        guard let s = store else { return }
        motion.stop(); LiveStatus.end(); phase = .locked; if !quietly { Haptic.crease() }
        s.finishAndClose()
        // A capture or import may still be being encrypted. Finish that one item, then drop the keys.
        if !s.isClosed { draining.append(s); holdBackground() }
        Task { while !s.isClosed, draining.contains(where: { $0 === s }) { try? await Task.sleep(for: .milliseconds(50)) }; settle() }
        settle()
    }
    /// Once nothing is being saved, temporary files go and iOS may suspend the app.
    private func settle() {
        draining.removeAll(where: \.isClosed)
        guard draining.isEmpty, store == nil else { return }
        Self.clearTemporaryFiles(); endBackground()
    }
    private func holdBackground() {
        guard background == .invalid else { return }
        background = UIApplication.shared.beginBackgroundTask { [weak self] in MainActor.assumeIsolated { self?.outOfTime() } }
    }
    /// iOS is about to suspend the app. Lock now and drop every key, even if a save is cut short.
    private func outOfTime() {
        lock()
        for d in draining { d.close(); tell("iOS stopped Foldlatch before it finished saving. Check that your last item is there.", about: d.session.vaultID) }
        draining = []; endBackground()
    }
    func scene(_ p: ScenePhase) {
        // iOS may have paused the app before its timer fired, so the time away is checked before anything is shown again.
        if p != .background, let left = leftAt { if store != nil, Lockout.uptime - left >= Double(prefs.lockDelay) { lock() }; if p == .active { leftAt = nil } }
        switch p {
        case .background:
            cover = nil; pendingInvite = nil; pendingCode = nil; pendingArrival = nil; pendingAction = nil // what nobody opened mustn't turn up later, in whichever vault is unlocked next
            guard store != nil else { return }
            guard prefs.lockDelay > 0 else { lock(); return }
            holdBackground(); leftAt = Lockout.uptime
            let delay = prefs.lockDelay
            if showsStatus { LiveStatus.update(.locking(.now.addingTimeInterval(Double(delay)))) }
            lockTask = Task { [weak self] in try? await Task.sleep(for: .seconds(delay)); if !Task.isCancelled { self?.lock() } }
        case .active:
            takeSaved(); readLockout(); lockTask?.cancel(); lockTask = nil; if draining.isEmpty { endBackground() }
            if store != nil, showsStatus { LiveStatus.update(.open) }
        default: break
        }
    }
    private func endBackground() { if background != .invalid { UIApplication.shared.endBackgroundTask(background); background = .invalid } }
    /// Takes effect at once: iOS lets the status begin only while the app is on screen.
    func islandSettingChanged() { if store != nil, showsStatus { LiveStatus.start(.open) } else { LiveStatus.end() } }
    /// Never while a cover disguises the app: a Foldlatch status on the Lock Screen would give it away.
    private var showsStatus: Bool { prefs.island && prefs.lockDelay > 0 && prefs.cover == .none }
    /// Whether a large import shows its progress outside the app, under the same rule.
    func showsImport(of n: Int) -> Bool { prefs.island && prefs.cover == .none && n > 3 }
    func motionSettingChanged() { motion.stop(); motion.start(when: prefs.faceDown && store != nil) { [weak self] in self?.hide() } }

    // MARK: Requests from outside

    func handle(_ a: VaultAction) { if a == .lock { lock() } else if a != .open { pendingAction = a } }
    func open(_ url: URL) {
        if url.absoluteString.hasPrefix(ChatStart.Ticket.start) { pendingInvite = url.absoluteString; return }
        if url.scheme == "foldlatch" { VaultAction(rawValue: url.host() ?? "").map(handle); return }
        if let s = url.scheme?.lowercased(), CodeSetup.schemes.contains(s) { if let c = CodeSetup(url.absoluteString) { pendingCode = c } else { openError = "That two-factor setup link isn’t valid." }; return }
        guard url.isFileURL, ["foldlatch", "foldcard"].contains(url.pathExtension.lowercased()) else { return }
        let ok = url.startAccessingSecurityScopedResource(); defer { if ok { url.stopAccessingSecurityScopedResource() } }
        let copy = FileManager.default.temporaryDirectory.appending(path: "incoming-\(UUID().uuidString).\(url.pathExtension.lowercased())")
        // Dated now: a copy keeps its original's date, and one that looks a day old would be cleared away before it was opened.
        do { try FileManager.default.copyItem(at: url, to: copy); try? FileManager.default.setAttributes([.creationDate: Date.now], ofItemAtPath: copy.path); pendingFiles.append(copy) } catch { openError = error.localizedDescription; return }
        // Files handed over by other apps are copied into our Inbox; remove that copy once ours is safe.
        if url.path.contains("/Documents/Inbox/") { try? FileManager.default.removeItem(at: url) }
    }

    /// The share was opened, or its owner chose to delete it.
    func finished(_ u: URL) { pendingFiles.removeAll { $0 == u }; try? FileManager.default.removeItem(at: u) }
    /// Still sealed. Read from disk at launch, because iOS may have closed the app while they waited for the PIN.
    private static func incomingFiles() -> [URL] {
        let t = FileManager.default.temporaryDirectory
        return ((try? FileManager.default.contentsOfDirectory(atPath: t.path)) ?? []).filter { $0.hasPrefix("incoming-") }.sorted().map { t.appending(path: $0) }
    }

    private func recordAttempt() {
        guard prefs.breakIn, let key = try? manager.header().inboxPublicKey else { return }
        let log = log
        Task { let (photo, why) = await AttemptCamera.capture(); await Task.detached { try? log.record(photo: photo, missing: why, publicKey: key) }.value }
    }
    /// Shares waiting for an unlock are still sealed, so they may stay for up to a day.
    static func clearTemporaryFiles(stale: Bool = false) {
        let t = FileManager.default.temporaryDirectory
        for u in (try? FileManager.default.contentsOfDirectory(at: t, includingPropertiesForKeys: [.creationDateKey])) ?? [] {
            if u.lastPathComponent.hasPrefix("incoming-"), !stale || (try? u.resourceValues(forKeys: [.creationDateKey]).creationDate).flatMap({ $0 }).map({ $0 > .now.addingTimeInterval(-86_400) }) ?? false { continue }
            try? FileManager.default.removeItem(at: u)
        }
    }
}

extension UIPasteboard {
    /// Copied secrets stay on this device and clear themselves after a minute.
    func setSecret(_ s: String) { setItems([[UIPasteboard.typeAutomatic: s]], options: [.localOnly: true, .expirationDate: Date.now.addingTimeInterval(60)]) }
}
