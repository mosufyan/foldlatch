# Emails

Every email Foldlatch sends, photographed from the real templates in `server/src/mail.js`. All names, codes and numbers are made up.

After changing an email, take the pictures again with `node scripts/emails.mjs`. It sends nothing.

| Email | Who gets it | When | Subject |
|---|---|---|---|
| [Share code](#share-code) | The person a link was shared with | They ask for their code | Your Foldlatch code |
| [Emergency access](#emergency-access) | The vault's owner | Their trusted contact asks for the recovery key | Someone asked for emergency access |
| [Storage warning](#storage-warning) | Whoever runs the server | Use passes 80% of a free limit | Foldlatch: file storage is near the free limit |
| [Storage paused](#storage-paused) | Whoever runs the server | Use passes 95% and uploads stop | Foldlatch: new uploads are paused |

All of them come from `codes@contact.mohammedsufyan.com`. The two storage emails go out with the daily check.

## What every email has

- The night-blue band with the logo, "What's yours stays folded" and the folded corner, in light and dark.
- Links to Security, Privacy and Support, and to How it works where there is something to explain. They go only to our own website.
- "Is this really us?", with the real sending address and what we never ask for.
- A plain version with the same facts and links, for mail apps that show no design.

## Rules

- **Nothing private in the subject or preview.** They show on a locked phone, so the code is never there.
- **No button** in the code and emergency emails. People go back to their page or the app, so a fake copy of the email has nothing familiar to imitate.
- **Nothing is fetched or tracked.** The logo travels inside the email.
- **Under 100 KB,** because Gmail cuts off longer emails.

## Share code

Preview: "Someone shared something with you privately. Your code works for 10 minutes."

![The share code email in light and dark, at iPhone and computer size](emails/share-code.png)

## Emergency access

Preview: "Open Foldlatch to check. Nothing is released for 7 days." The number of days is the one the owner chose.

![The emergency access email in light and dark, at iPhone and computer size](emails/emergency-access.png)

## Storage warning

Preview: "Nothing has stopped yet. Have a look when you can." Sent once a month for each limit that is passed.

![The storage warning email in light and dark, at iPhone and computer size](emails/storage-warning.png)

## Storage paused

Preview: "Storage use has passed 95% of the free limit. See when uploads start again." Sent even if the warning already was, and again if uploads start and stop once more. The line about when uploads start again depends on what is full.

![The storage paused email in light and dark, at iPhone and computer size](emails/storage-paused.png)

## Not yet checked

The pictures are taken in Chrome. Mail apps draw emails their own way, and Gmail may choose its own dark colours. Real emails still need a look in Apple Mail, Gmail and Outlook.
