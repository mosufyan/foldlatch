import CryptoKit
import Foundation
import LocalAuthentication

enum LAContextFactory {
    static func make(_ reason: String) -> LAContext {
        let c = LAContext(); c.localizedReason = reason; c.localizedFallbackTitle = ""; return c
    }
}

/// Keeps the main vault's key in the Keychain behind the currently enrolled face or fingerprint.
/// Enrolling a new face invalidates the entry, and the PIN is needed again.
enum Biometrics {
    private static let account = "biometric-session"
    static var name: String {
        let c = LAContext(); _ = c.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch c.biometryType { case .touchID: return "Touch ID"; case .opticID: return "Optic ID"; default: return "Face ID" }
    }
    static var symbol: String { name == "Touch ID" ? "touchid" : name == "Optic ID" ? "opticid" : "faceid" }
    static var isAvailable: Bool { LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) }

    static func enable(_ session: VaultSession) throws {
        guard session.isPrimary else { throw VaultError.unsupported }
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .biometryCurrentSet, nil) else { throw VaultError.unsupported }
        try Keychain.set(session.payload, account, access: access)
    }
    static func disable() { Keychain.delete(account) }

    static func confirm() async throws {
        guard try await LAContextFactory.make("Turn on \(name) for Foldlatch").evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: "Turn on \(name) for Foldlatch") else { throw VaultError.unsupported }
    }

    static func unlock() async throws -> VaultSession {
        let context = LAContextFactory.make("Open your vault")
        // Evaluated explicitly as well, so the prompt also appears where the Keychain does not enforce it (the simulator).
        guard try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: "Open your vault") else { throw VaultError.wrongPIN }
        return try await Task.detached {
            var out: CFTypeRef?
            let q: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: Keychain.service, kSecAttrAccount: account,
                                      kSecReturnData: true, kSecUseAuthenticationContext: context]
            let s = SecItemCopyMatching(q as CFDictionary, &out)
            guard s == errSecSuccess, let d = out as? Data else { throw VaultError.keychain(s) }
            return try VaultSession(payload: d)
        }.value
    }
}
