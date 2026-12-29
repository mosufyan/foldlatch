<img src="../../logo.png" width="64" alt="Foldlatch logo">

# Foldlatch: design

**Intent.** A private vault for photos, videos and documents on iPhone and iPad. It covers the feature set people
expect from a photo vault (Keepsafe is the reference for *features only*). Name, artwork, wording, layout and code
are original. Intended for public App Store release.

**Anti-goals.** No ads or tracking. No vault content in widgets, Siri, notifications or the Dynamic Island.
No unproven security claims. Never lose a file silently.

## Approaches
| Approach | Trade-off |
|---|---|
| **Local-first vault, encrypted backup to a folder the user picks (chosen)** | Works with iCloud Drive or any Files provider, no server and no account; not live multi-device sync |
| CloudKit sync | Live sync and shared albums, but needs a paid developer account and container to build or test |
| Own server | Android sync, but we would run and secure a service. Used only for optional links, which it can't read |

## Security
- **Data:** AES-256-GCM with 32-byte key commitment, a fresh key per file, 1 MiB chunks, padded sizes. Every key comes through HKDF-SHA512 with a versioned label.
- **PIN:** PBKDF2-SHA512 (600k) → chained Secure Enclave operations (a guess can't be moved off the phone or sped up) + an ML-KEM-1024 enclave secret + a Keychain pepper. Weakened settings in the header are refused. Optionally the face is needed too.
- **Sharing:** HPKE with X-Wing (ML-KEM-768 + X25519); signatures need both ML-DSA-87 and P-384.
- **Shared vaults:** folder-based, no server. Member lists are signed by the owner and chained; membership changes make a new key; rollback, forged owners and viewers' edits are refused.
- **Links:** the key is in the URL fragment. The server holds sealed parts, a hash of an access proof, and keyed hashes of addresses, all inside its own encrypted record.
- **AutoFill:** the extension sees a separate sealed copy of allowed logins, never the vault. Its key needs the enrolled face each time. Hosts must match exactly; no host or plain http matches nothing. New logins are sealed to the vault's public key and never overwrite one without a choice.
- **Recovery:** a random 256-bit key, or sheets that can be sealed for trusted people. Losing both PIN and recovery means the data is gone.
- **Decoy:** a separate vault with its own key. It defeats casual inspection, **not** forensic examination, and doesn't hide AutoFill logins from someone who can use the owner's face.
- **Slow changes (optional):** a new PIN or recovery key, Face ID and AutoFill wait an hour on a clock that ignores date changes. It is a screen-level gate, not encryption.
- **Quick cover:** turning the phone over closes the vault first, then shows a page. Keys are already gone.
- **What can give a decoy away in use:** it refuses to turn “Need PIN and Face ID together” on or off, because only the main vault can. A recovery key made in it passes its own test but doesn’t open anything on the lock screen. Its break-in log shows times without photos. Turning the log off there really turns it off, and the main vault turns it on again and says so.
- **Known limits:** someone who can put an older copy of the app's files back on the same phone could use the PIN from that time. From the decoy, each new decoy PIN counts as a try at the main one. A decoy's backup can be made but not restored.
- Album PINs (since 28 December 2026) encrypt the album's photos, videos and files, and the recovery key can remove a forgotten one. Names, dates and notes stay in the vault's own encrypted list; a PIN from an older version is upgraded the next time it is entered; originals Space saver moved to the backup folder before the PIN was set stay under the vault's key there. Expiring shares can't stop a determined recipient. Videos play from memory.

## Safety tools
Link, QR and message checks run on the phone. They report warning signs and never say "safe". Following a short link is a separate tap,
without cookies or scripts, and refuses private addresses at every hop. No reputation service is used: the good ones forbid commercial
use, need the full address, or have unclear terms. Cloudflare's malware-blocking DNS is the best candidate if they agree in writing.

## Considered and left out
Wiping after wrong PINs or by a special PIN (an abuser or child could destroy the only copy), silent alarms, stalkerware scanning (Apple
forbids the claim), jailbreak blocking (brittle), timed emergency access (needs a trusted server), parent access to a teenager's vault.
**Next:** passkeys with Credential Exchange, security keys as an extra factor, Apple's Enhanced Security capability, travel mode.

## Bots and AI
- Guessing: PIN keys need this phone's Secure Enclave, so stolen files can't be attacked by a cluster. On the phone, growing delays apply.
- Reading: photo analysis and search run on the device. No vault content is offered to Siri, Spotlight, widgets or intents.
- Typing: third-party keyboards are refused and AI writing tools are off throughout the app.
- Watching: the vault is covered during screen recording, mirroring and in the app switcher.
- Limit: an attacker controlling the unlocked phone itself can see what its owner sees.

## Signing in
Face ID or Touch ID is offered during setup, with the PIN as fallback. There is no Google or Apple sign-in: without accounts it has nothing to
sign in to, and a vault that such a login could open would be only as safe as that login. If live sync is added later, a sign-in may identify
the person but must never be able to decrypt.

## Lasting ten years
- Every file, share and header starts with a version, and every key is derived with a versioned label, so algorithms can be replaced.
- Sharing uses a hybrid (ML-KEM and X25519): it holds if either survives. AES-256 and SHA-512 keep wide margins.
- No design can promise a decade. Plan a yearly review of these choices and an independent audit.

## Features
Vault, albums (covers, PIN), import (Photos, Files, camera, scanner), viewer with zoom, slideshow, export, 30-day trash,
favourites, on-device search, duplicates, swipe-select, decoy vault, break-in log, face-down lock, recovery key,
post-quantum sharing, recovery sheets, private records, private browser, self-delete dates, backup/restore and rehearsal, space saver, Premium scaffolding (limits off until App Store products exist),
Siri shortcuts, widgets, Live Activity. All intents require an unlocked iPhone, then the vault's own lock.

## Private studio
Photo editor, collages, PDF, video and smaller copies, all on the device. Edits are numbers until saved, and a save goes from memory into the vault.
- **Covering is erasing.** Solid boxes only, because blurred and pixelated text can be recovered. The box is painted before anything that sharpens or blurs, and again last. PDF pages with a box become pictures.
- Saved copies are encoded from pixels alone, so no metadata can carry over. Videos keep only their picture and sound tracks.
- Things received with an end date can't be edited, since a copy would outlive the date.
- Limits: edited copies are standard range (HDR brightness is flattened), and an edited copy of a Live Photo is a still, because its moving half could show what the edit hid. Video editing needs a readable temporary copy, in the protected folder, deleted straight after.

## Private browser
WebKit's Lockdown restrictions by default, HTTPS only, third-party cookies and a short list of known trackers blocked, tracking labels removed, look-alike addresses stopped, sensors refused,
other sites kept away from the home network. Memory only. Not an anonymity tool: the address and the sites visited are visible to others.

## Visual idea: folded paper
Ink, paper, coral, honey. The logo is an open folded sheet with a latch across the crease. The vault unfolds on unlock, albums are folded sheets, locked albums stay creased shut.
Serif display type, haptics tied to physical moments, Reduce Motion and Dynamic Type respected.

## Not included
Live multi-device sync (CloudKit account), Android. Private chat is designed in 2026-12-21-private-chat-design.md and not built.
