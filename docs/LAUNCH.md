<img src="logo.png" width="64" alt="Foldlatch logo">

# Launching and running Foldlatch

## Before you can submit
- [ ] Paid Apple Developer Program membership. Set the team in Xcode for all targets.
- [ ] Buy `foldlatch.app` and `foldlatch.com`. Both were unregistered on 20 December 2026, and no app of that name was found in the US, UK, German, Indian or UAE stores. Have trademark registers searched before you announce it.
- [ ] Bundle ID `com.foldlatch.app`: change it in `scripts/make_project.py` if you own a different domain.
- [ ] Fill every yellow placeholder in `website/` (contact, legal name, dates, prices). Have a lawyer read Privacy and Terms.
- [ ] Host the website. Privacy and Support addresses must work before review.
- [ ] Test on a real iPhone: Face ID, Secure Enclave, camera, break-in photo, face-down lock, Siri, Dynamic Island, large videos.
- [ ] An independent cryptography review and penetration test before advertising the security strongly.
- [ ] AutoFill needs the paid account: add the AutoFill Credential Provider capability and the app group `group.com.foldlatch.app` to the app and the extension.
- [ ] Ask a domestic-abuse technology specialist to review the decoy, break-in log, quick cover, access check and threat help. Some features can help an abuser or alert one.
- [ ] Age rating. Answer Apple's questions truthfully: the private browser is unrestricted web access, which [gives 16+](https://developer.apple.com/help/app-store-connect/reference/age-ratings), and chat has to be declared. Answer the questions about shared location and dating too.
- [ ] Age-check laws (Texas since June 2026, California from January 2027, [Apple's page](https://developer.apple.com/support/age-assurance)). Ask the lawyer whether Foldlatch has to use Apple's age range request.
- [ ] Chat safety, [guideline 1.2](https://developer.apple.com/app-store/review/guidelines/). Blocking, reporting and rules are built. Apple also expects a published contact and, since October 2026, active steps against intimate pictures shared without consent. Decide on Apple's Sensitive Content Analysis, which needs an entitlement.
- [ ] Fill in the accessibility labels in App Store Connect from the last largest-text, VoiceOver and contrast check.
- [ ] EU sales: complete Apple's trader details. The address and phone number become public.

## App Review notes to paste
Foldlatch has optional features reviewers should know about. Settings, Privacy contains: a decoy vault (a second PIN opens a
separate vault), a disguise (alternate icons and a working calculator shown before the PIN screen; hold the display to reach
the PIN pad), and a break-in log (off by default; states on the lock screen that failed attempts are photographed). No account
is needed. Create a vault with any PIN of 6 to 12 digits.

Settings, Privacy also has an erase PIN: typing it deletes everything in the vault, after a warning when it is set up. Private chat is
one to one, by invitation only, with blocking, reporting and take-back in the person's details. The owner can move some optional tools
from the free plan to Foldlatch Plus with at least 30 days' notice, never a security feature and never for people who already have them.

**Risk:** Apple requires alternate icons to resemble the main one (2.3.8) and bars undocumented features (2.5.19). The calculator
cover and disguise icons may be rejected. Both can be removed without affecting anything else.

Also mention: the quick cover (Settings, Quick cover) shows a web page the owner picked after the phone is turned over, with the vault
locked behind it. It is documented on the settings screen and doesn't imitate another app. CallKit is used only to notice that a call is on, and is off in mainland China.

## Link-sharing server
`server/` runs on Cloudflare Workers. It stores only sealed data. Until it is deployed, the app says links aren't available yet.
1. Create a Cloudflare account and an email-sending account (Resend) with your domain.
2. `npx wrangler secret put SECRET` (32 random bytes, base64) and `npx wrangler secret put MAIL_KEY`. Never commit them.
3. `npx wrangler deploy` (it serves `vault.mohammedsufyan.com` for testing; change the address in `wrangler.jsonc` when the Foldlatch domain is bought), then set `FoldlatchLinkServer` in `Config/App-Info.plist` to its https address.
4. Before launch add App Attest to the create call, so only real copies of the app can make links. Daily limits per network, per address and overall are already in `src/meter.js`; set them to suit your plan.
   Also add an R2 lifecycle rule that deletes anything older than 31 days. If `SECRET` ever changes, old records can't be read and their files would otherwise stay.
5. Try it on your computer first: `npm test` and `npm run dev` in `server/`.

## Encryption paperwork
All cryptography comes from Apple's own frameworks, so the build declares `ITSAppUsesNonExemptEncryption = NO`. Confirm this with
an export adviser, and ask whether the yearly US self-classification report (due 1 February) applies.

## Plans and prices

**Recommendation, for you to decide:** $2.99 a month, $19.99 a year with the first month free, or $49.99 once. The free plan holds 250 items.

| Feature | Start | Later |
|---|---|---|
| Every security feature, private chat, viewing, exporting, deleting | Free | Free for good. The console refuses to change it |
| More than 250 items, automatic backup, space saver | Plus | Plus |
| Links, starting a shared vault, collage, clip, PDF, video, smaller copies | Free for about 6 months | Plus, for new people only. Anyone who joined before keeps them |

Why:
- Apple lets an app add a subscription, but not take away the main features people already paid for ([guideline 3.1.2](https://developer.apple.com/app-store/review/guidelines/)). Notability tried and [had to reverse it](https://9to5mac.com/2021/11/03/notability-subscription-broke-app-store-rules/). Hence "early users keep it".
- Apps that ask for money at the door convert more visitors than free ones, but keep about the same share a year later ([RevenueCat, 2026](https://revenuecat.com/state-of-subscription-apps-2026-business)). A vault has to be trusted before it's paid for, so it starts free. Trials of 17 to 32 days convert best, hence one month.
- [Keepsafe](https://apps.apple.com/US/app/id510873505) lists $23.99 a year and [charges for safety features](https://support.getkeepsafe.com/hc/en-us/articles/209134106-What-does-Keepsafe-Premium-include) that are free here. Bitwarden is about $20 a year and 1Password about $48 (checked December 2026).

**In App Store Connect:** one subscription group with `com.foldlatch.plus.monthly` and `com.foldlatch.plus.yearly`, and a non-consumable `com.foldlatch.plus.lifetime`. Turn on Billing Grace Period, and decide on Family Sharing (it can't be turned off again). Apply to the Small Business Program for 15% commission.

## Owner's console
A private website where you choose which features are free, free until a date, or in Plus, and see each day's sales totals. It's separate from the link and chat server and holds nothing about any person.
1. `node server/dev/keys.js` makes the secrets. Put them in with `npx wrangler secret put OWNER_SETUP --config wrangler.owner.jsonc`, and the same for `PLAN_KEY`. Keep a copy of `PLAN_KEY` offline: without it you can't publish a plan that existing apps accept.
2. Put the public key it prints into `FoldlatchPlanKey` in `Config/App-Info.plist`. While that is empty, everything in the app is free and nothing is downloaded.
3. Deploy with `npx wrangler deploy --config wrangler.owner.jsonc`, open it, and register your passkey with the setup code. There's no password.
4. For sales totals, make an App Store Connect API key with the Sales role only, and add `ASC_KEY`, `ASC_KEY_ID`, `ASC_ISSUER` and `ASC_VENDOR` as secrets.

Moving something from free to Plus needs a date at least 30 days ahead. The plan is signed, so nobody who breaks into the web host can change what the app does.
Try it on your computer with `node server/dev/owner.js`.

Purchases are checked on the device with StoreKit 2. No server is needed.

## Private chat
It runs on the same server as links. Before you advertise it:
- [ ] Have the encryption reviewed independently. It follows the published double ratchet with X-Wing, but this code is new.
- [ ] Have an abuse specialist review it. Chats with view-once photos attract sextortion.
- [ ] Set `FoldlatchReportEmail` in `Config/App-Info.plist` to an address you answer within a day. Apple requires it (guideline 1.2).
- [ ] Notifications while the app is closed need the paid Apple account and a push key. Until then the app says that messages arrive when it's open.

## What you can see as the owner
| Question | Where |
|---|---|
| How many people pay, trials, renewals, cancellations, refunds | App Store Connect, Analytics, Subscriptions |
| Revenue by country and product | App Store Connect, Sales and Trends |
| Individual subscriber history, by anonymous ID | App Store Connect, Subscriber Report |
| Crashes, hangs, battery, launch time | Xcode, Organizer |
| A particular person's crash | They send it from Settings, Crash reports |

**You can't see who someone is.** Apple doesn't provide names or emails. If you outgrow this, RevenueCat adds live charts; it is free
below $2,500 a month of tracked revenue (checked December 2026) and must be declared on the privacy label.

## Never collect
File or album names, thumbnails, searches, item counts, PIN failures, break-in photos, location, and anything showing that a decoy
vault exists.

## Each release
Run `scripts/unittest.sh 300` and `scripts/uitest.sh`, test a backup and restore from the previous version, then archive in Xcode.
