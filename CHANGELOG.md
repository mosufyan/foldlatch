# What changed

Each entry is a release of Foldlatch's website and sharing server. When a new entry reaches `main` and the deploy
succeeds, CI publishes it under [Releases](https://github.com/mosufyan/foldlatch/releases). The newest goes first.

Numbers: the last one goes up for fixes, the middle one for something new. 1.0.0 is kept for the App Store launch.

## 0.10.0 (30 December 2026)

### New
- A page for wrong addresses, and a pause button on every film
- Help for getting back a deleted record and for changing a weak or leaked password
- Help for copying the words in a photo, opening Word, Excel and PowerPoint files, and what we've checked for accessibility
- The Security and Privacy pages say that where a photo was taken is left out when you share it

### Fixed
- A link sent to several people opens once for each of them, so one can't use it up for the others
- A reply lost on the way no longer uses up a link that opens once
- The waiting time for emergency access starts only when the warning email is on its way
- Links count toward the daily limit by size as well as by number
- Notes from the app's Guide that were missing from the website, such as the warning that a link's reader can still photograph their screen
- The Privacy page says exactly what the link server keeps, and for how long
- Links on the pages that open a shared link, and red text everywhere, are easier to read
- The website fits the narrowest phones, shows where the keyboard is, and shows everything with scripts off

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
