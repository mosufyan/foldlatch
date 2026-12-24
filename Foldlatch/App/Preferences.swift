import Foundation
import SwiftUI
import Observation

/// Light, dark, or whatever the phone is set to.
enum Appearance: String, CaseIterable, Identifiable {
    case auto, light, dark
    var id: Self { self }
    var title: String { switch self { case .auto: "Automatic"; case .light: "Light"; case .dark: "Dark" } }
    var scheme: ColorScheme? { switch self { case .auto: nil; case .light: .light; case .dark: .dark } }
}

/// Settings readable while locked. Nothing here reveals what a vault holds or that a decoy exists.
@MainActor @Observable final class Preferences {
    private let d: UserDefaults
    init(_ d: UserDefaults = .standard) {
        self.d = d
        lockDelay = 0; faceDown = false; breakIn = false; biometrics = false; cover = .none; island = true; appearance = .auto; eraseAfter = 0; reload()
    }
    /// Reads every setting again, after they were all cleared.
    func reload() {
        lockDelay = d.integer(forKey: "lockDelay"); faceDown = d.bool(forKey: "faceDown"); breakIn = d.bool(forKey: "breakIn")
        biometrics = d.bool(forKey: "biometrics"); cover = LockCover(rawValue: d.string(forKey: "cover") ?? "") ?? (d.bool(forKey: "calculator") ? .calculator : .none); island = d.object(forKey: "island") as? Bool ?? true
        appearance = Appearance(rawValue: d.string(forKey: "appearance") ?? "") ?? .auto; eraseAfter = d.integer(forKey: "eraseAfter")
    }
    /// After this many wrong PINs in a row on the lock screen, everything is erased. 0 is off.
    var eraseAfter: Int { didSet { d.set(eraseAfter, forKey: "eraseAfter") } }
    /// Seconds. iOS suspends apps after about 30, and the vault must really lock before then.
    var lockDelay: Int { didSet { d.set(lockDelay, forKey: "lockDelay") } }
    var faceDown: Bool { didSet { d.set(faceDown, forKey: "faceDown") } }
    var breakIn: Bool { didSet { d.set(breakIn, forKey: "breakIn") } }
    var biometrics: Bool { didSet { d.set(biometrics, forKey: "biometrics") } }
    var cover: LockCover { didSet { d.set(cover.rawValue, forKey: "cover"); d.removeObject(forKey: "calculator") } }
    var island: Bool { didSet { d.set(island, forKey: "island") } }
    var appearance: Appearance { didSet { d.set(appearance.rawValue, forKey: "appearance") } }
}
