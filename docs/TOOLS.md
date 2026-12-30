<img src="logo.png" width="64" alt="Foldlatch logo">

# Outside services and what they cost

Every service Foldlatch uses outside the phone, what it does, what is free and what it costs past that.
Prices were checked on 21 December 2026. They change, so check the linked page before relying on them.

None of these services can read anyone's vault. The server only ever holds sealed data whose keys stay on phones.

## In use now

| Service | What it does for Foldlatch | Plan now | Card on file |
|---|---|---|---|
| Cloudflare Workers | Runs the server for chat and links, and serves the website | Workers Free | Yes (for R2) |
| Cloudflare Durable Objects | Keeps mailboxes, links and daily counters | Included in Workers Free | Same |
| Cloudflare R2 | Holds sealed photos and files for chat and links | Free allowance | **Yes: this is the one that can bill** |
| Cloudflare DNS | vault.mohammedsufyan.com | Free website plan | No |
| Resend | Emails the one-time codes for shared links, and storage warnings | Free | No |
| GitHub | Public code repository (all rights reserved) and automatic checks | Free for public repositories | No |
| Apple Developer | Installing on your iPhone | Free account | No |

Live address: https://vault.mohammedsufyan.com (website, share pages and the server's `/api`).

## Free limits and prices past them

### Cloudflare R2 (file storage) — billed past the free allowance
| | Free each month | Past that |
|---|---|---|
| Stored | 10 GB-month | $0.015 per GB-month |
| Uploads and lists (Class A) | 1 million | $4.50 per million |
| Downloads (Class B) | 10 million | $0.36 per million |
| Data sent out | Unlimited | Free |
| Deleting | Unlimited | Free |

Example: 50 GB stored with 2 million uploads and 20 million downloads in a month comes to about
$0.60 + $4.50 + $3.60 = **about $8.70**.

**How Foldlatch stops surprise bills** (`server/src/usage.js`):
- Every upload and download is counted for the month. Once a day at 06:17 UTC the server also adds up what is really stored.
- At **80%** of any free allowance it emails `ALERT_TO` once that month. If the email can't be sent, it tries again the next day.
- At **95%** it refuses new uploads and the next daily check emails `ALERT_TO` again. Upload and download counts start over each month; a full store reopens once files expire or are deleted. Files already stored still open. The app says the service is busy.
- Everything sealed is deleted after 31 days at most (an R2 rule), so storage can't keep growing.
- To pay for more instead, raise the numbers in `FREE` in `server/src/usage.js` and publish again.

These are the server's own counts. Cloudflare's invoice is the final word, so also keep the budget alert below.

### Cloudflare Workers and Durable Objects — never billed on the free plan
On Workers Free, going over a daily limit makes requests fail until 00:00 UTC. Nothing is charged.

| | Free each day | Workers Paid ($5 a month minimum) |
|---|---|---|
| Server requests | 100,000 | 10 million a month, then $0.30 per million |
| CPU time | 10 ms per request | 30 million ms a month, then $0.02 per million ms |
| Durable Object requests | 100,000 | 1 million a month, then $0.15 per million |
| Durable Object time | 13,000 GB-s | 400,000 GB-s a month, then $12.50 per million GB-s |
| Rows written | 100,000 | 50 million a month, then $1.00 per million |
| Stored data | 5 GB in all | 5 GB-month, then $0.20 per GB-month |

The server also has its own daily limits per network and overall (`server/src/meter.js`), well inside these.
Move to Workers Paid only when real use needs it. After moving, set a spending limit under Billing, Spend Management.

### Is it up? (UptimeRobot)
- CI checks each deploy: `scripts/ci/live-check.mjs` asks Cloudflare which version is live, visits the pages, then the newest entry in `CHANGELOG.md` is published under Releases on GitHub (`scripts/ci/release.mjs`). Every change to the website or server needs its own entry there with a new version. A deploy without one, such as a test-tool update, is only tagged `site-…`. If Cloudflare's bot protection turns GitHub away, the job shows a warning and still passes.
- Between deploys, an outside monitor watches two addresses every 5 minutes. Both are **keyword** monitors that alert when the word is **missing**:
  - `https://vault.mohammedsufyan.com/`, word `stays folded`
  - `https://vault.mohammedsufyan.com/health`, word `foldlatch ok`. It checks that the storage behind sharing and chat answers and the secrets are set, and says only `foldlatch ok` or `unavailable`.
- If the monitor gets a 403 while the site opens normally, Cloudflare's bot protection is blocking it. Don't add an allow rule or turn the protection off; use a monitor the server reports to instead.

### Resend (email)
| Plan | Price | Emails |
|---|---|---|
| Free | $0 | 3,000 a month, at most 100 a day |
| Pro | $20 a month | 50,000 a month, then $0.90 per 1,000 |
| Scale | Higher | For larger volumes; see the pricing page |

On the free plan sending simply stops at the limit. Nothing is charged. The server allows each address at most 20 codes a day.

### Others
| Service | Cost |
|---|---|
| mohammedsufyan.com | Already yours. A Foldlatch domain such as foldlatch.com is about $11 a year at Cloudflare |
| Apple Developer Program | $99 a year. Needed for the App Store, AutoFill, purchases and chat notifications. The free account's installs stop after 7 days |
| GitHub Actions | Free for public repositories, including the macOS runners the app checks use |

## Alerts to set up yourself
Cloudflare offers no way for the server's login to create these, so they are done in the dashboard:

1. **Budget alert (recommended):** Cloudflare dashboard → Manage Account → Billing → Billable Usage → Create budget alert.
   Name it "Foldlatch spend", set the threshold to **$1** and add your email. Any charge at all then reaches you.
   It alerts only; it does not stop anything.
2. **Storage warning address:** tell the server where to send its own 80% warning:
   `cd server && npx wrangler secret put ALERT_TO` and type your email address.

## Secrets kept by Cloudflare
Set with `npx wrangler secret put NAME` in `server/`. Never commit them.

| Name | What it is |
|---|---|
| `SECRET` | Random key that hides addresses in the server's records. Changing it makes old links unreadable |
| `MAIL_KEY` | Resend key that can only send |
| `ALERT_TO` | Where storage warnings go |

## Sources
- [Cloudflare R2 pricing](https://developers.cloudflare.com/r2/pricing/)
- [Cloudflare Workers pricing](https://developers.cloudflare.com/workers/platform/pricing/)
- [Durable Objects pricing](https://developers.cloudflare.com/durable-objects/platform/pricing/)
- [Cloudflare budget alerts](https://developers.cloudflare.com/billing/manage/budget-alerts/)
- [Cloudflare spending limits](https://developers.cloudflare.com/billing/manage/spend-management/)
- [Resend pricing](https://resend.com/pricing)
- [GitHub Actions billing](https://docs.github.com/en/billing/concepts/product-billing/github-actions)
