"""Keeps Foldlatch's promises checkable: no tracking code, no outside packages, no servers but ours,
and no claims the app can't stand behind. Run from anywhere: python3 scripts/ci/privacy_check.py"""
import pathlib, re, sys

root = pathlib.Path(__file__).resolve().parents[2]
code = [p for d in ("Foldlatch", "FoldlatchAutoFill", "Core", "FoldlatchWidgets") if (root / d).exists() for p in (root / d).rglob("*.swift")]
words = [p for p in (root / "website").glob("*.html")] + [p for p in (root / "server/public").glob("*.html")] + code
problems = []

# Every web address the app can reach. Anything new must be added here on purpose, in review.
ALLOWED = {
    "foldlatch.app", "owner.foldlatch.app", "vault.mohammedsufyan.com",  # our own servers
    "api.pwnedpasswords.com",  # checked by the first 5 characters of a hash only
    "haveibeenpwned.com",  # the public list of breached sites, downloaded whole; nothing is sent
    "duckduckgo.com", "www.google.com", "www.bing.com",  # search choices in the private browser
    "takeitdown.ncmec.org", "stopncii.org",  # help pages opened only when tapped
    "localhost", "www.example.com",
}
# A counted sentence ("^[3 item](inflect: true)") only reads as "3 items" inside Text(...) or String.inflect(...).
# Anywhere else, such as an alert title or a button label, people would see the raw markup.
for p in code:
    for m in re.finditer(r'(\w+\()?"[^"\n]*\^\[[^"\n]*inflect: true', p.read_text()):
        t = p.read_text(); start = t.rfind("\n", 0, m.start()) + 1
        if m.group(1) not in ("Text(", "inflect(") and not t[start:m.start()].lstrip().startswith("//"):
            line = t.count("\n", 0, m.start()) + 1
            problems.append(f"{p.relative_to(root)}:{line}: a counted sentence outside Text or String.inflect shows its markup")
for p in code:
    for host in re.findall(r'https?://([A-Za-z0-9.-]+)', p.read_text()):
        if host.lower() not in ALLOWED: problems.append(f"{p.relative_to(root)}: reaches {host}, which isn't on the allowed list")

# Tracking, advertising and crash-reporting kits. Foldlatch collects nothing about what people keep.
TRACKERS = r"Firebase|Crashlytics|Mixpanel|Amplitude|Segment|Sentry|Bugsnag|AppsFlyer|Adjust|Branch|FBSDK|FacebookCore|GoogleMobileAds|GoogleAnalytics|OneSignal|Datadog|NewRelic|Heap|PostHog|TelemetryDeck"
for p in code:
    for m in re.finditer(rf"^\s*import\s+({TRACKERS})\w*", p.read_text(), re.M): problems.append(f"{p.relative_to(root)}: imports {m[1]}")
if list(root.glob("**/Package.resolved")) or "XCRemoteSwiftPackageReference" in (root / "Foldlatch.xcodeproj/project.pbxproj").read_text():
    problems.append("the app uses an outside package; every line of the app is our own")

# Claims nobody can promise. "Safe" is never a verdict on a link, file or person.
CLAIMS = r"\b(unhackable|uncrackable|hack-?proof|military[- ]grade|bank[- ]grade|100% (secure|safe|private)|bulletproof|impossible to (hack|break|crack))\b"
for p in words:
    for m in re.finditer(CLAIMS, p.read_text(), re.I): problems.append(f"{p.relative_to(root)}: says \"{m[0]}\"")
for p in code:
    for m in re.finditer(r'(Verdict|verdict|title)\s*[:=]\s*"(Safe|Safe to open|It.s safe)"', p.read_text()): problems.append(f"{p.relative_to(root)}: calls something \"{m[2]}\"")

# The website and share pages load nothing from other sites.
for p in [*(root / "website").glob("*.html"), *(root / "server/public").glob("*.html")]:
    for m in re.finditer(r'<(script|link|img|video|source|iframe)[^>]+(src|href)="(https?:)?//', p.read_text()): problems.append(f"{p.relative_to(root)}: loads a {m[1]} from another site")

print(f"{len(code)} Swift files and {len(words) - len(code)} pages checked")
if problems: print("\n".join(problems), file=sys.stderr); sys.exit(1)
