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
    /// `gone`: a face was accepted, but its secret no longer exists, because the enrolled face changed. No PIN opens the main vault then.
    /// Everything else that isn't the secret, being cancelled included, is `refused`.
    enum Answer { case secret(Data), gone, refused
        var data: Data? { if case .secret(let d) = self { d } else { nil } }
        var isGone: Bool { if case .gone = self { true } else { false } }
        init(_ s: OSStatus, _ out: Data?) { self = s == errSecSuccess && out != nil ? .secret(out!) : s == errSecItemNotFound ? .gone : .refused }
    }
    /// Asked for with every PIN, right or wrong. Asking only for some would show which PIN is the decoy's.
    /// The words say nothing of a vault, because the calculator cover can bring this up too.
    static func ask() async -> Answer {
        let c = LAContextFactory.make("Confirm it’s you")
        guard (try? await c.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: "Confirm it’s you")) == true else { return .refused }
        return await Task.detached {
            var out: CFTypeRef?
            let q: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: Keychain.service, kSecAttrAccount: account, kSecReturnData: true, kSecUseAuthenticationContext: c]
            let s = SecItemCopyMatching(q as CFDictionary, &out); return Answer(s, out as? Data)
        }.value
    }
}
