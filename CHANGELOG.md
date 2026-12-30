# What changed

Each entry is a release of Foldlatch's website and sharing server. When a new entry reaches `main` and the deploy
succeeds, CI publishes it under [Releases](https://github.com/mosufyan/foldlatch/releases). The newest goes first.

Numbers: the last one goes up for fixes, the middle one for something new. 1.0.0 is kept for the App Store launch.

## 0.9.3 (29 December 2026)

### New
- An address on the Security page for reporting a security problem

## 0.9.2 (29 December 2026)

### Fixed
- The Privacy page says how long we keep messages to support: at most 30 days after the conversation ends

## 0.9.1 (29 December 2026)

### New
- An address to write to for help, on the Support and Privacy pages

### Fixed
- The Support page says how to tell our answers from a stranger's
- Our emails say which address emails like them come from, so a real answer from support doesn't look fake

## 0.9.0 (29 December 2026)

The first numbered release. The iPhone app isn't on the App Store yet.

### New
- Emails in Foldlatch's own design, with links and a way to tell they're really from us
- New films of the real app on the website, in light and dark
- A health page, so an outside monitor can tell when sharing or chat stops working

### Fixed
- Storage emails say when uploads have stopped and when they start again, and are tried again if they can't be sent
- The check after each deploy confirms with Cloudflare that the new version is live
