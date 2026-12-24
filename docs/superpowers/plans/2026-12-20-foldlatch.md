<img src="../../logo.png" width="64" alt="Foldlatch logo">

# Foldlatch implementation plan
**Spec:** ../specs/2026-12-20-foldlatch-design.md. **Stack:** SwiftUI, CryptoKit, iOS 26+, no third-party packages.

1. **Crypto/** BlobCipher, KeyDerivation, DeviceBinding, RecoveryKey, KeyManager, SecureShare. Tests: round trip,
   tampering, truncation, reordering, wrong PIN, decoy, recovery, PIN change.
2. **Vault/** models, encrypted index, VaultStore, import, trash. Tests: reload, rollback, trash expiry, album rules.
3. **Services/** backup/restore, space saver, duplicates, search analysis, lockout, break-in, motion, StoreKit.
4. **UI/** onboarding, lock, library, album, viewer, search, privacy, settings.
5. **Intents/ + FoldlatchWidgets/** Siri, widgets, Live Activity.
6. Simulator walkthrough, then a security review.

**Review focus:** damaged index must never open as an empty vault; interrupted import must not delete originals;
lock during import must not lose saved items; backup must be verified before local originals are removed;
opening a share while locked must wait for unlock.
