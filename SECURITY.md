<img src="docs/logo.png" width="64" alt="Foldlatch logo">

# Security

Foldlatch keeps people's most private things, so security reports get our full attention.

## Reporting a problem

Please report it privately: open the **Security** tab of this repository and choose **Report a vulnerability**. Only the maintainer can read it.

Please don't open a public issue, and don't test against other people's data or links. Testing against your own vault, your own links and a local copy of the server (`server/dev/local.js`) is welcome.

We'll reply within 7 days, keep you updated while it's fixed, and credit you when the fix is out, if you'd like.

## What's in scope

- The iOS app in this repository
- The server and website at vault.mohammedsufyan.com
- The design: how the vault, links, private sharing and chat are encrypted

## What the design relies on

None of Foldlatch's protection depends on this code being secret. Keys never leave the person's devices, and the server only ever holds encrypted data it cannot open. The secrets the server does use (its record key and its email key) are kept by Cloudflare and are never in this repository.
