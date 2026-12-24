<p align="center">
  <img src="docs/logo.png" width="120" alt="Foldlatch logo">
</p>

<h1 align="center">Foldlatch</h1>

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
%%{init: {"theme": "base", "themeVariables": {"edgeLabelBackground": "#ffffff", "lineColor": "#bf3e36", "primaryTextColor": "#1b1d3a"}}}%%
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
    classDef phone fill:#ffe1d8,stroke:#bf3e36,stroke-width:2px,color:#1b1d3a
    classDef safe fill:#e7e0ff,stroke:#6b4fd8,stroke-width:2px,color:#1b1d3a
    classDef cloud fill:#d6f3ee,stroke:#1f8a7a,stroke-width:2px,color:#1b1d3a
    classDef outside fill:#fff1c7,stroke:#c98a00,stroke-width:2px,color:#1b1d3a
    classDef good fill:#ddf5de,stroke:#2e7d32,stroke-width:2px,color:#1b1d3a
    classDef warn fill:#ffe3c2,stroke:#d9730d,stroke-width:2px,color:#1b1d3a
    classDef stop fill:#ffd6d6,stroke:#c62828,stroke-width:2px,color:#1b1d3a
    classDef start fill:#1b1d3a,stroke:#ff9b80,stroke-width:2px,color:#ffffff
    class App,AF,W phone
    class Vault,Chip safe
    class Worker,DO,R2,Site cloud
    class Resend,Friend outside
    style Phone fill:#fff6f2,stroke:#bf3e36,stroke-width:2px,color:#1b1d3a
    style CF fill:#effaf8,stroke:#1f8a7a,stroke-width:2px,color:#1b1d3a
```

Keys never leave the phones. The server stores only sealed data and can't open it.

### Opening the vault

```mermaid
%%{init: {"theme": "base", "themeVariables": {"edgeLabelBackground": "#ffffff", "lineColor": "#bf3e36", "primaryTextColor": "#1b1d3a"}}}%%
flowchart TD
    Start(["Open Foldlatch"]) --> F{"Face ID or PIN"}
    F -- "main PIN" --> Main["Your vault"]
    F -- "decoy PIN" --> Decoy["Decoy vault, its own key"]
    F -- "wrong PIN" --> Wait["Growing wait, optional break-in photo"]
    F -- "forgot PIN" --> Key["Recovery key"] --> Main
    Main --> Lock["Locks when you leave, turn the phone over, or time runs out"]
    classDef phone fill:#ffe1d8,stroke:#bf3e36,stroke-width:2px,color:#1b1d3a
    classDef safe fill:#e7e0ff,stroke:#6b4fd8,stroke-width:2px,color:#1b1d3a
    classDef cloud fill:#d6f3ee,stroke:#1f8a7a,stroke-width:2px,color:#1b1d3a
    classDef outside fill:#fff1c7,stroke:#c98a00,stroke-width:2px,color:#1b1d3a
    classDef good fill:#ddf5de,stroke:#2e7d32,stroke-width:2px,color:#1b1d3a
    classDef warn fill:#ffe3c2,stroke:#d9730d,stroke-width:2px,color:#1b1d3a
    classDef stop fill:#ffd6d6,stroke:#c62828,stroke-width:2px,color:#1b1d3a
    classDef start fill:#1b1d3a,stroke:#ff9b80,stroke-width:2px,color:#ffffff
    class Start start
    class F safe
    class Main,Lock good
    class Decoy outside
    class Wait stop
    class Key warn
```

### Sharing by link

```mermaid
%%{init: {"theme": "base", "themeVariables": {"edgeLabelBackground": "#ffffff", "actorBkg": "#1b1d3a", "actorTextColor": "#ffffff", "actorBorder": "#ff9b80", "actorLineColor": "#ff9b80", "signalColor": "#bf3e36", "signalTextColor": "#1b1d3a", "noteBkgColor": "#fff1c7", "noteBorderColor": "#c98a00", "noteTextColor": "#1b1d3a", "sequenceNumberColor": "#ffffff"}}}%%
sequenceDiagram
    autonumber
    box rgb(255,225,216) On your phone
    participant A as Your phone
    end
    box rgb(214,243,238) Cloudflare and email
    participant S as Server
    participant R as Resend
    end
    box rgb(255,241,199) Their side
    participant B as Their browser
    end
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
%%{init: {"theme": "base", "themeVariables": {"edgeLabelBackground": "#ffffff", "actorBkg": "#1b1d3a", "actorTextColor": "#ffffff", "actorBorder": "#ff9b80", "actorLineColor": "#ff9b80", "signalColor": "#bf3e36", "signalTextColor": "#1b1d3a", "noteBkgColor": "#fff1c7", "noteBorderColor": "#c98a00", "noteTextColor": "#1b1d3a", "sequenceNumberColor": "#ffffff"}}}%%
sequenceDiagram
    autonumber
    box rgb(255,225,216) Ana
    participant A as Ana's phone
    end
    box rgb(214,243,238) Server, can't read anything
    participant S as Server mailbox
    end
    box rgb(231,224,255) Ben
    participant B as Ben's phone
    end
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
%%{init: {"theme": "base", "themeVariables": {"edgeLabelBackground": "#ffffff", "lineColor": "#bf3e36", "primaryTextColor": "#1b1d3a"}}}%%
flowchart LR
    Up["Upload or download"] --> Count["Counted for the month"]
    Daily(["Every day 06:17 UTC"]) --> Sum["Add up what is stored"]
    Count --> Check{"Share of free allowance"}
    Sum --> Check
    Check -- "under 80%" --> OK["Carry on"]
    Check -- "80%" --> Mail["Email the owner once"]
    Check -- "95%" --> Stop["Refuse new uploads until next month"]
    classDef phone fill:#ffe1d8,stroke:#bf3e36,stroke-width:2px,color:#1b1d3a
    classDef safe fill:#e7e0ff,stroke:#6b4fd8,stroke-width:2px,color:#1b1d3a
    classDef cloud fill:#d6f3ee,stroke:#1f8a7a,stroke-width:2px,color:#1b1d3a
    classDef outside fill:#fff1c7,stroke:#c98a00,stroke-width:2px,color:#1b1d3a
    classDef good fill:#ddf5de,stroke:#2e7d32,stroke-width:2px,color:#1b1d3a
    classDef warn fill:#ffe3c2,stroke:#d9730d,stroke-width:2px,color:#1b1d3a
    classDef stop fill:#ffd6d6,stroke:#c62828,stroke-width:2px,color:#1b1d3a
    classDef start fill:#1b1d3a,stroke:#ff9b80,stroke-width:2px,color:#ffffff
    class Up,Count phone
    class Daily start
    class Sum cloud
    class Check safe
    class OK good
    class Mail warn
    class Stop stop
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
