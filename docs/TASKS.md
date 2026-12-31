<img src="logo.png" width="64" alt="Foldlatch logo">

# Everything asked for

One line per request. Updated as work lands. "Built" means the code exists. "Tested" means its tests have passed on the current code or the last time it changed.

## Still to do
- [ ] **Encrypted chat, what's left** (design: `docs/superpowers/specs/2026-12-21-private-chat-design.md`)
  - [ ] Record and play voice messages on a real iPhone
  - [ ] Notifications while the app is closed (needs the paid Apple account)
  - [x] Internal review on 21 December 2026: 10 serious and several smaller defects, fixed, with tests
  - [x] Second look at those fixes, the same day: 3 more serious defects and about 20 smaller, fixed
  - [ ] A daily total on the relay can be used up by someone with very many networks. App Attest would close this, and needs the paid Apple account
  - [ ] Outside review of the encryption, before it's advertised
- [ ] **Move to and from other password apps** through iOS: built, unit tested, not tried on a real phone
- [ ] **Keep researching** privacy, trust and private tools, and add what is useful to the app and website
- [ ] **Test every screen**: done on iPhone; iPad checked for the library, albums, records, settings, chat, photo editor, tools, Plus, large text and landscape; widgets and Dynamic Island checked by eye. Left: saying the Siri phrases aloud, which needs a real phone
- [ ] Upload to GitHub after each part passes

## Built, needs another look on screen
- [x] Passkeys
- [x] Signs and landmarks that give a place away: Signs and plates, Blur the background (editor Hide)

## Built and tested
- [x] Research round, 21 December 2026 (competitors, iOS 26/27, OWASP MASVS). Already had: CryptoKit X-Wing, clipboard expiry, Face ID bound to enrolled faces, recording shield, Control Center buttons, face-down lock, tracker blocking
- [x] Emergency erase: an erase PIN in a third same-size slot, and erase after 10/15/20 wrong keypad PINs. Code reviewed; fixed: erase PIN dropped on recovery/restore, a break-in photo surviving, covers counting
- [x] Second opinion on messages from Apple's on-device model; can only add warnings, guarded against text inside the message
- [x] Password health score ring
- [x] Security audit against OWASP MASVS v2, 21 December 2026: no critical or high. Fixed: AutoFill suggestions left after erase, album PIN guesses now remembered with growing waits and 6 digits, complete file protection by default, passcode asked when Face ID isn't set up, recovery sheet text no longer selectable, no Live Activity under a cover, download size counted as it arrives, privacy manifest
- [x] Recovery key saved as a PDF to print or keep offline, after a warning (21 December 2026)
- [x] Cards filled in one detail at a time from AutoFill, after Face ID, only if turned on (needs the paid Apple account to try on a phone)
- [x] Tests repeated on the final code, 21 December 2026: 1,872 app test runs, none failed (each chat test 25 times, every other 7 times); 42 server tests
- [x] One logo everywhere: app, widgets, Dynamic Island, share page, website
- [x] Security review of everything outside chat, 21 December 2026: nothing of the highest severity; 11 defects, fixed. A recovery key could show in the app switcher, a waiting share could be lost, a decoy could be noticed, and a collage could leave a locked album
- [x] Photos, videos, files and scans in an encrypted vault; albums with their own PIN; search; trash
- [x] Offer to delete the originals after adding
- [x] Camera straight into the vault
- [x] Post-quantum encryption; Face ID; recovery key and recovery sheets; second factor
- [x] Decoy vault, disguise, break-in log, hide the app
- [x] Turn the phone over to show another page, chosen in the app
- [x] Haptics, animations, Siri, widgets, Dynamic Island (Siri not checked by voice)
- [x] Passwords, usernames, tokens, API keys, notes; suggested passwords; offer to save; two-factor codes
- [x] Credit cards, debit cards, bank details
- [x] Shared vaults for everything; private sharing; share by link with an emailed code
- [x] Encrypted backup in a folder the person chooses
- [x] QR code and link checker; message checker; clean a photo; help with threats
- [x] Professional photo editing; hide private details; collages; clips and GIFs; PDF, video and file tools
- [x] Private browser that keeps nothing (on 21 December 2026 a crash in it, and in the page shown when the phone is turned over, was found and fixed)
- [x] Website: new design, every feature, new screenshots, a film for each of the 32 features (not published)
- [x] Guide with a short demo of every feature
- [x] **Encrypted chat**: invite one person with a code or link that works once; post-quantum end-to-end encryption with a new key for every message; text, photos, videos, voice, passwords; audio and video up to 1 minute
  - [x] The sender chooses: once, a few seconds, until a date, or keep. Saving only if the sender allows it
  - [x] Take back one thing or everything; block and report
  - [x] Screenshots of a chat come out empty (checked in the simulator); attempts are told
  - [x] Screen recording: both are told, media stays covered and isn't used up; "Send anyway" only after a clear warning
  - [x] Profile picture, 24-hour status, reactions, folded-paper stickers, stickers from your own photos
  - [x] Motto shown word for word; demo in the Guide
- [x] Live Photos kept whole; mark an ID copy; "Is it really you?" caller check
- [x] Plans: free, free until a date, or in Plus; early users keep what they had; owner's console with sales totals (not deployed, and sales totals not tried with a real Apple key). Written up with prices in `docs/LAUNCH.md`
- [x] Name and logo (first design); repository renamed to foldlatch; checks on GitHub

- [x] Save the recovery key as a branded, printable page (colours, logo, the motto); fill in cards from AutoFill after Face ID, only when turned on
- [x] **PDF tools, all on the phone**: fill and sign, split, PDF to pictures, take out the text (reads scans too), password lock (long passwords only, with a suggestion), page numbers, watermark, crop, Word/Excel/PowerPoint to PDF with the internet blocked
- [x] **Smaller copies**: under a size (200 KB, 500 KB, 1 MB, 2 MB), a longest side, JPEG, HEIC or PNG
- [x] Private browser: choose photos and videos by picture (videos up to 300 MB); saved to a From the web album or one you choose, remembered; HTTPS pages only
- [x] Break-in log: the notice opens the log; says why a photo is missing; asks for the camera
- [x] Privacy policy and terms open the pages on vault.mohammedsufyan.com
- [x] Covers: a new calculator, plus Notes and Stopwatch; the Home Screen icon switches with the cover; new icons for Sums, Notes and Stopwatch. iOS doesn’t allow changing the app’s name, so Settings explains the Shortcuts way
- [x] Website and films brought up to date with all of the above
- [x] Automatic checks and deploy on GitHub, modelled on the portfolio site. Known: the deploy job shows as failed after each merge because its follow-up live check is blocked by Cloudflare; the site itself updates

## Decided: not in version 1
- Live sync of the whole vault between a person's own devices. A mistake while merging could lose photos, and it can't be tested without real devices signed in to iCloud. A shared vault with one's own iPad covers the need, and the Guide says how.
- Other languages. Security wording needs a native speaker's check first.

## Needs the owner
- [ ] Buy the domain; trademark search
- [x] A contact address in the website's Report a problem section: the support address, until Foldlatch has its own domain
- [ ] Add security.txt with the same address
- [ ] Decide the export-compliance answer (ITSAppUsesNonExemptEncryption is NO, but the app has end-to-end encryption)
- [x] Album items are encrypted under the album PIN, not only hidden by it; a forgotten album PIN is removed with the recovery key (see Album PIN encryption below)
- [x] Move to a fresh public repository (no personal email in its history), so the automatic checks run free
- [x] Checked the whole history for secrets and personal details before going public; added a licence (all rights reserved) and a security policy
- [ ] Paid Apple Developer account; prices; legal name and contact address
- [ ] An email address for reports of abuse in chat, answered within a day (Apple requires it)
- [ ] Hosting and email accounts for the servers and website
- [ ] Try it on a real iPhone: AutoFill, passkeys, camera, voice, turning the phone over
- [ ] Independent security audit; review of the chat by an abuse specialist

## 2026-12-22 — Pro tool upgrades and vault privacy (branch tools-pro)
- [x] PDF: true redaction (typed words, scans, words split over lines, comments), remove hidden data by default
- [x] Photo editor: Level from the horizon, live histogram with clipping marks
- [x] Mark a copy: cover ID numbers but the last 4, cover the face photo, strength, line spacing, reference code
- [x] Security check-up with score; Activity record (screenshots, recordings, shares, exports, deletions, PIN changes); openings not logged so a decoy looks normal
- [x] Independent review findings fixed; 200 unit tests and walkthroughs pass
- [x] Video captions made from speech on the phone (never sent anywhere), editable lines
- [x] Collage soft photo background
- [x] Clip slow zoom aims at what the eye goes to first
- [x] Photo editor: select the subject, or blur and change the background
- [x] Guide pages for Security check-up and Activity; Edit, PDF and Mark pages updated

## Six more (December 2026)
- [x] Travel mode: chosen albums and records leave the phone, sealed so only the recovery key brings them back; backups keep them
- [x] Expiry reminders: passport and ID lines read and checked on the phone; printed dates near their words; reminders that say nothing about what
- [x] Private voice notes: recorded straight into the vault, written out on the phone only
- [x] Breach alerts: the public list of breached sites compared with logins on the phone, once a day, off until chosen
- [x] Trusted contact: recovery key sealed (post-quantum) for one checked chat; waiting time the owner chooses; refuse from the app or the email
- [x] Private photo map, drawn on the phone from bundled land shapes; the detailed Apple map is the default, with the private one a switch in Settings
- [ ] Try on the real iPhone: voice note transcript, scanning a passport, the reminder, emergency access between two phones

## Photos-style Library (December 2026)
- [x] Library like iOS 26 Photos: Years, Months, All, Collections; pinch zoom; sort and filter
- [x] Sorted by date taken; older photos re-dated once
- [x] Collections: Pinned, Albums, Pets, Media Types, Utilities
- [x] Private photo map, drawn on the phone (Natural Earth outline)
- [x] Browser videos play inline, full screen and sideways
- [x] Guide pages and website films for Library and Map; Albums steps updated

## Covers, detailed map, Guide, go-live checks (December 2026)
- [x] Covers for Years, Months and Collections: Colour (default), Automatic photo, Choose a photo, Choose a few photos
- [x] Detailed map from Apple (names down to streets, satellite, globe); Settings switch for the map drawn on the phone
- [x] Guide page: demo fills the screen, live caption, How it works leads to the steps, swipe between features
- [x] Design check in light, dark and largest text; fixes for Library date, editor buttons, Tools cards, pinned titles, bottom bar
- [x] Website Guide films re-recorded full screen, as recordings of the real app in light and dark (the camera page is still a drawn demo: the simulator's camera is black)
- [x] Every walkthrough rerun before go-live (47 of 47 pass); positive and negative tests for each new feature
- [x] Albums wear the painted colour by default, with the same cover choices (touch and hold); a cover picked the old way still shows
- [x] Guide demos redrawn for a phone-tall stage, so website films fill the whole screen
- [x] Emails: dark-mode fix in the trusted-contact email; the owner's storage alert now carries the same branding

## Voice notes, Try it, real-app films (December 2026)
- [x] Voice notes get their own collection and Library filter, apart from Documents
- [x] Voice recorder redesigned: large timer, live waveform, pause and discard
- [x] Voice note player redesigned: the note's own waveform, 15-second skips, speed, "What was said"
- [x] Try it works on every Guide page, from Tools and from Settings (walkthrough presses all 45)
- [x] Siri, Shortcuts, widget and Control Centre actions for voice notes, search and chats

## Films of the real app (December 2026)
- [x] Every film is a recording of the real app being used (44 of 45; the camera page stays drawn, as the simulator has no camera)
- [x] The Guide in the app plays the same recordings, shipped inside the app, with the caption following the film
- [x] Every film recorded in light and in dark; the app and the website each show the one that matches
- [x] Dark screens run to the edges of the film (no light strip), because they are the real screens
- [x] One command re-records everything: scripts/films-all.sh
- [x] Sharing a photo by link from the photo viewer closed its sheet the moment the link was made. Fixed: the viewer is now shown from above the tabs (ViewerHosting), so a redraw of the lists can't rebuild it. Walkthrough testViewerLinkKeepsItsSheet covers it

## Film leftovers (25 December 2026)
- [x] Quick cover film shows a plain bread article, not a search site's page and logo
- [x] Map film starts on a fully loaded map
- [x] Camera page keeps its drawn demo: the simulator's camera records only a black viewfinder
- [x] Collections rows keep a gap between icon and label at the largest text size
- [x] The light, dark and largest-text tours now photograph a Guide page as well

## Album PIN encryption (28 December 2026)
- [x] Encryption core: an album's photos, videos and files encrypted under its PIN; things added while it is shut are locked straight away; a PIN from an older version is upgraded the next time it is entered
- [x] Screens: recovery key first, and Forgot the PIN? (the recovery key removes the PIN and opens the album)
- [x] Unit tests
- [x] Backup and restore with a locked album
- [x] Guide and website wording
- [x] Independent security review and code review of the change; fixed: a restore now brings back things put into a shut album; a restore with a newer recovery key keeps a shut album for its PIN (it used to drop it); a removed album's key is kept while anything is still under it; a backup taken while files are changing key doesn't count them as done; setting a PIN twice at once can't leave two keys; an album counts as open only after an interrupted move is repaired; checking a backup no longer puts album keys where the app reads; shared copies don't carry the album's id; making a new recovery key warns about shut PIN albums; the PIN pad says when tries have run out
- [ ] Album PIN tied to this phone's security chip, so it can't be guessed off the phone by someone who already has the vault's key and files (today: limited tries on the phone only; said plainly on the security page)
- [x] Moving or deleting many items in a PIN album no longer holds up the screen, and shows its progress
- [x] A locked album whose PIN and recovery key are both lost can be deleted for good, without opening it
- [x] Decoy vault: a recovery key can be made on the spot when setting an album PIN, with the same words in every vault
- [x] Space saver originals in the backup folder are locked with their album at the next finished backup
- [ ] Full walkthrough run
- [ ] Install on iPhone

## Browser video player (28 December 2026)
- [x] Private browser video player in portrait and landscape: close, sound, 10-second skips, play and pause, position, speed and rotate
- [x] Audio & Subtitles chosen separately, off until picked: Hindi or English, recognised, translated and spoken on the phone
- [x] Video language heard automatically or picked: Hindi, English, Chinese and Japanese. Pictures while dragging, and a clear message with Try again when translation stops
- [x] Review fixes: nothing is added where a site can see it, a page can't open the player or start sound by itself, a paused video stays paused, sound always stops on close and lock, crafted sizes can't crash it
- [x] The spoken translation replaces only the voice: music and other sounds stay, for video files and for streams
- [x] Picking a voice turns a muted video's sound on, and the original stays until something replaces it
- [x] A language picked after the video has ended waits for a replay instead of showing an error
- [x] Whole sentences are translated, with Apple's better translator, and the Hindi voice is paced from measured speeds so it isn't cut off
- [x] Long subtitles are shown in pieces of about two lines
- [ ] Speech and translation tried on a real iPhone (the simulator has neither)
- [ ] Kannada and Urdu: Apple offers neither for translation. Waiting on a choice of how to add them

## Storage emails (29 December 2026)
- [x] When uploads stop at 95% the owner gets a separate email that says so in its subject, heading and preview, even if already warned at 80%
- [x] It says truly when uploads start again: next month for the counts, once files expire or are deleted for a full store
- [x] An email that fails to send is tried again at the next daily check
- [x] New design for every email: the website's band, folded corner and lettering, footer links, "Is this really us?", and bars for storage
- [x] Every email documented with pictures in `docs/EMAILS.md`; `scripts/emails.mjs` takes them again
- [ ] Look at real emails in Apple Mail, Gmail and Outlook
- [ ] Stricter email rule (DMARC) for the sending address, so mail apps block fakes
- [x] Support page: a real address, `support@contact.mohammedsufyan.com`, until Foldlatch has its own domain
- [x] Privacy page: support messages are deleted within 30 days after the conversation ends
- [ ] Delete old support messages every two weeks, in the inbox and in Resend, to keep that promise
- [ ] Move the support address to Foldlatch's own domain before launch, and add it to the app's report screen (`FoldlatchReportEmail`)

## Deploy check and monitoring (29 December 2026)
- [x] The deploy job asks Cloudflare whether the new version is live, and is no longer failed by Cloudflare's bot protection; releases are tagged again
- [x] `/health` for an outside monitor, which reveals nothing but ok or unavailable
- [x] UptimeRobot watches the website and the health page
- [x] Each deploy publishes a numbered release with notes, taken from `CHANGELOG.md`

## Full audit of the app and website (30 December 2026)
- [x] Every area reviewed: chat, sharing, emergency access, vault, travel, backup, locks, records, AutoFill, studio, PDF, browser, safety checks, website, server
- [x] Links: records always need a password, easy ones are refused, and photos ask before going without one
- [x] Emergency access: ending it, blocking or leaving really ends it, even offline
- [x] Travel and backup: files first backed up while travelling come back, interrupted sealing finishes, no new recovery key while something is left behind
- [x] Locks: album PIN guesses counted per album, the cover returns, a changed face doesn't count toward erasing
- [x] Records: breach alerts last until the password changes, imports keep every detail, dates right in every time zone
- [x] PDF: cropped parts leave the file, form answers stay, words that aren't found are reported
- [x] Voice notes survive locking and calls; each hidden face stays hidden
- [x] Browser: nothing stays in memory after leaving, the address can't be faked, files need a yes; no white flash in dark mode while a page opens
- [x] New: Recently Deleted for records, and Change password on the site
- [x] Where a photo was taken is left out of private sends, links, chats and shared vaults
- [x] Copy the words in a photo or PDF; Word, Excel, PowerPoint and RTF files open in the vault
- [x] A reminder after 30 days without a backup; easy PINs refused; darker coral and Increase Contrast
- [x] Rows of pictures: the one tapped is the one chosen (saving from a web page, looks, clip strip, collage themes, break-in log)
- [ ] Voice note while the phone locks and during a call, on a real iPhone
- [ ] An erase count after the enrolled face is changed, on a real iPhone
- [ ] Warning about sensitive pictures in chat (needs an entitlement from Apple)
- [ ] Attachments on records
