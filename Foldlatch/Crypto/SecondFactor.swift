import Foundation
import LocalAuthentication

/// Optional: the main vault then needs the PIN and the enrolled face together. Neither opens it alone.
/// The face releases a random secret that is mixed into the PIN's key, so this can't be skipped by changing a setting.
enum SecondFactor {
    private static let account = "second-factor"
    static func create() throws -> Data {
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .biometryCurrentSet, nil) else { throw VaultError.unsupported }
        let d = Data.random(32); try Keychain.set(d, account, access: access); return d
    }
    static func delete() { Keychain.delete(account) }
    /// Asked for with every PIN, right or wrong. Asking only for some would show which PIN is the decoy's.
    /// The words say nothing of a vault, because the calculator cover can bring this up too.
    static func ask() async -> Data? {
        let c = LAContextFactory.make("Confirm it’s you")
        guard (try? await c.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: "Confirm it’s you")) == true else { return nil }
        return await Task.detached {
            var out: CFTypeRef?
            let q: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: Keychain.service, kSecAttrAccount: account, kSecReturnData: true, kSecUseAuthenticationContext: c]
            return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
        }.value
    }
}
