<img src="../../logo.png" width="64" alt="Foldlatch logo">

# Private chat: design

**Status:** built on 21 December 2026, not yet reviewed by anyone outside. **Intent:** two people who know each other can talk and share from their vaults, and what one of them
shares stays under that person's control, also after the relationship ends.

## Rules
1. **Invite only.** By scanning a code in person or by a one-time invite. No directory, no search, no phone numbers. Nothing arrives from a stranger.
2. **The sender decides, for each photo or video:** view once, a few seconds, until a date, or keep. Saving is off unless the sender allows it.
3. **What can't be kept is never stored on the other phone.** The sealed file stays on the relay, is opened in memory while it's looked at, and is gone when taken back.
   A flag alone isn't enough: WhatsApp's "view once" has been bypassed that way several times.
4. **Take back** one item or everything, at any time. Blocking someone offers this first.
5. **Screenshots and recording.** The chat and private media are drawn so that captures come out empty. If the screen is recorded or mirrored, media is covered or stays shut (and isn't used up),
   and both people are told. Private media opens only while connected, so that notice can go out first.
6. **The sender has the last word.** If the other person is recording, the sender is warned. "Don't send" is the main choice, "Send anyway" the other, for one item only.
7. **Profile picture and status** are sealed to accepted people only. A status lasts 24 hours and its audience is chosen each time.
8. **Likes, reactions and stickers** on messages, photos and videos, including Foldlatch's own animated paper set and stickers made from the pair's own photos, which stay between them.
   Reactions travel as ordinary sealed messages of ordinary size, so the relay can't tell them apart.
9. **Text, voice, photos and video.** Voice and video are at most 60 seconds: recording stops by itself, and a longer video opens in a trimmer first. The limit is checked again on arrival.
   Voice messages get the same choices as photos (play once, until a date, or keep).
10. **Decoy:** its chats are its own. Nothing in it hints at others.

## Encryption
`Foldlatch/Chat/Ratchet.swift`. Written from published designs, with Apple's CryptoKit doing the cryptography.
- **Start:** the invitation (a code or link, used once) holds a relay address, a 32-byte key and the inviter's card id. The relay holds the sealed invitation. Whoever accepts makes two
  X-Wing secrets, one to the inviter's long-term key and one to a key made for this invitation alone, which is destroyed once used. Both sides sign with ML-DSA-87 and P-384.
- **Afterwards:** a double ratchet (Alwen, Coretti and Dodis, 2019) with X-Wing (ML-KEM-768 and X25519) in place of plain Diffie-Hellman. Each message has its own key. A copied phone can't open
  older messages, and the chat heals after one exchange. This differs from Signal's PQXDH and SPQR, which send the post-quantum part in pieces to save space. Here each message carries about 2.3 KB of it instead.
- **Outside layer:** the ratchet's own details are sealed too, and sizes are padded, so the relay sees equal random blocks for a like and for a long message.
- **Files:** a random key per file, which travels only inside a message. Opening uses up one view on the relay. The key is erased on the phone at once.
- **Checking a person:** four words worked out from the shared secret.
- Chats are never in a backup, because old ratchet keys must not come back to life.

## Order, loss and leaving
- Every packet carries a number that counts up by one. A gap is shown as a missing message, and a late packet is refused unless it is a take-back.
- A take-back says up to which packet number it reaches, so a late or repeated one never touches what was sent after it. The other phone confirms it. Until then it is sent again after a gap and once a day.
- Taking back never waits for the relay. It is saved at once, shown as "Taking this back", and finished as soon as there is a connection.
- Leaving or blocking always works at once, whatever the relay or the other phone does. What they still have to hear is kept, sealed, until it is delivered, for 60 days at most. If everything was taken back, the last words are repeated until the other phone has read them.
- A key from the other phone that can't be used is refused on arrival, so it can't stop this phone from sealing a goodbye.
- Automatic answers are limited to one of each kind in ten minutes.
- Opening something is repeatable for five minutes with the same session, so a lost connection doesn't use up something nobody saw.
- One vault has one chat engine, also when it locks during an upload and is opened again. Two would reuse keys.
- A chat holds at most 5,000 entries and about 10 MB. The oldest go first, but never something the person sent and can still take back.
- Known limit: the relay has a daily total for new mailboxes and files. Someone with very many networks could use it up for everyone. App Attest would close this, and needs the paid Apple account.

An internal review on 21 December 2026 found 10 serious and several smaller defects. A second reader then looked at the fixes and found three more serious ones and some twenty smaller. All were fixed except the known limit above, and those that can be tested without a real phone or a live server have a test.

It needs an outside review before it is advertised.

## What it can't do
A second camera always works. A changed app on a broken-into phone can keep what it is shown. The relay sees that two mailboxes exchange sealed data, when, and roughly how much. The app says the first of these
before the first private photo is sent.

## App Store
Blocking and reporting in every chat, contact details, and terms that forbid sharing intimate pictures without consent (guideline 1.2). A report sends only what the reporter chooses.
