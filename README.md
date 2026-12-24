# Foldlatch

A private vault for photos, documents, passwords, cards and two-factor codes on iPhone and iPad, with private chat, a photo and video studio, and tools that check links and QR codes.
Everything is encrypted on the device. There is no account, no ads and no tracking. One small server carries sealed links and chat messages it can't read. Foldlatch is an original app; it is not affiliated with any other vault app.

## Run it
Needs Xcode 27 or later and an iOS 26+ simulator or device. There are no third-party packages.

    open Foldlatch.xcodeproj      # or: scripts/build.sh "iPhone 18 Pro"

| Command | What it does |
|---|---|
| `scripts/build.sh` | Incremental simulator build, prints only problems |
| `scripts/unittest.sh [rounds]` | Unit tests on one simulator, repeated if you give a number |
| `scripts/uitest.sh [test ...]` | Walks through the real app like a person and saves screenshots to `build/shots` |
| `scripts/t.sh ChatTests …` | Builds, then runs the named unit test classes |
| `DEVICE="iPhone 17" scripts/ui.sh testGuide …` | Named walkthroughs on an app already built |
| `scripts/film.sh testX …` | Films a walkthrough for the website |
| `python3 scripts/make_project.py` | Regenerates the Xcode project after changing targets or settings |
| `python3 scripts/make_icon.py <folder>` | Redraws the main icon |

New files in `Foldlatch/`, `Shared/`, `FoldlatchWidgets/`, `FoldlatchTests/` and `FoldlatchUITests/` are picked up automatically.

## How it fits together

```mermaid
flowchart LR
    subgraph Phone["Your iPhone"]
        App["Foldlatch app"]
        Vault[("Encrypted vault")]
        Chip["Secure Enclave and Face ID"]
        AF["AutoFill extension"]
        W["Widgets and Dynamic Island"]
        App --- Vault
        App --- Chip
        AF -. "only the logins you allow" .- App
        W -. "no vault data" .- App
    end
    subgraph CF["Cloudflare: vault.mohammedsufyan.com"]
        Worker["Server"]
        DO[("Mailboxes, links, counters")]
        R2[("Sealed files, deleted within 31 days")]
        Site["Website and share pages"]
        Worker --- DO
        Worker --- R2
        Worker --- Site
    end
    Resend["Resend: one-time codes"]
    App -- "sealed messages and files only" --> Worker
    Worker -- "code emails" --> Resend
    Friend["Someone you share with"] -- "browser" --> Site
```

Keys never leave the phones. The server stores only sealed data and can't open it.

### Opening the vault

```mermaid
flowchart TD
    Start(["Open Foldlatch"]) --> F{"Face ID or PIN"}
    F -- "main PIN" --> Main["Your vault"]
    F -- "decoy PIN" --> Decoy["Decoy vault, its own key"]
    F -- "wrong PIN" --> Wait["Growing wait, optional break-in photo"]
    F -- "forgot PIN" --> Key["Recovery key"] --> Main
    Main --> Lock["Locks when you leave, turn the phone over, or time runs out"]
```

### Sharing by link

```mermaid
sequenceDiagram
    participant A as Your phone
    participant S as Server
    participant R as Resend
    participant B as Their browser
    A->>A: Seal the item with a new key
    A->>S: Upload the sealed copy (no key)
    A-->>B: Send the link yourself. The key is in the end of the link, which browsers never send
    B->>S: Ask for a code for their email
    S->>R: Email a one-time code
    R-->>B: Code arrives
    B->>S: Enter the code
    S-->>B: Sealed copy
    B->>B: Open it in the page with the key from the link
    S->>S: Delete it when it ends or is opened its last time
```

### Private chat

```mermaid
sequenceDiagram
    participant A as Ana's phone
    participant S as Server mailbox
    participant B as Ben's phone
    A->>B: Invitation, accepted in person or by a one-time link
    A->>A: Encrypt with a post-quantum ratchet
    A->>S: Sealed message
    S->>B: Sealed message
    B->>B: Decrypt. Viewing rules come from the sender
    B-->>A: Read, recorded or captured notices
    A->>S: Take back
    S->>B: Removed from Ben's phone
```

### Keeping costs at zero

```mermaid
flowchart LR
    Up["Upload or download"] --> Count["Counted for the month"]
    Daily(["Every day 06:17 UTC"]) --> Sum["Add up what is stored"]
    Count --> Check{"Share of free allowance"}
    Sum --> Check
    Check -- "under 80%" --> OK["Carry on"]
    Check -- "80%" --> Mail["Email the owner once"]
    Check -- "95%" --> Stop["Refuse new uploads until next month"]
```

Services, limits and prices are in [docs/TOOLS.md](docs/TOOLS.md).

## Where things are
| Folder | Contents |
|---|---|
| `Foldlatch/Crypto` | File format, PIN and recovery keys, Secure Enclave binding, private sharing |
| `Foldlatch/Vault` | Models, encrypted storage, import, trash, albums |
| `Foldlatch/Services` | Backup, lockout, break-in log, plans, crash reports |
| `Foldlatch/UI`, `Foldlatch/App` | Screens and app state |
| `Foldlatch/Safety` | Link, QR and message checks, slow changes, quick cover |
| `Foldlatch/Chat` | Encryption between two people, view-once media, stickers, status, the chat screens |
| `Foldlatch/Studio` | Photo, collage, clip, PDF and video tools |
| `Core` | Code shared with the AutoFill extension |
| `FoldlatchAutoFill` | Fills in, saves and suggests passwords |
| `server` | Links and the chat relay: `npm test`, `npm run dev`. `public-owner` and `src/owner*` are the owner's console |
| `Shared`, `FoldlatchWidgets` | Siri actions, widgets, Dynamic Island |
| `website` | The public site: no cookies or analytics. `python3 website/build.py` rebuilds the home page from the app's Guide. Yellow marks are still to be filled in |
| `docs` | [Outside services and costs](docs/TOOLS.md), [Launch guide](docs/LAUNCH.md), [everything asked for](docs/TASKS.md), [Design and security](docs/superpowers/specs/2026-12-20-foldlatch-design.md), [plan](docs/superpowers/plans/2026-12-20-foldlatch.md) |

## Rules for changes
- Never write decrypted content anywhere except the protected temporary folder, and remove it afterwards.
- Never log, count or report anything about vault contents or whether a decoy vault exists.
- A damaged index must stay an error. It must never open as an empty vault.
- Do image work through `MediaTools.work`. On Swift's shared workers it can freeze the app.
- The chat tests need the relay: `node server/dev/local.js`.
- Changing the file format needs a new magic number and a migration test.

The security design has not been independently audited.

## Licence and security

The code is public so anyone can check how Foldlatch protects their data. All rights are reserved: see [LICENSE](LICENSE). To report a security problem privately, see [SECURITY.md](SECURITY.md).
