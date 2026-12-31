#!/usr/bin/env python3
"""Builds index.html. The features, their words and their order come from the app's own Guide, so the two can't drift apart.

Usage: python3 website/build.py   (films and posters are in website/media, named after each feature)
"""
import html, pathlib, re

here = pathlib.Path(__file__).parent
guide = (here.parent / "Foldlatch/UI/GuideView.swift").read_text()
STR = r'"((?:[^"\\]|\\.)*)"'
found = {}
for m in re.finditer(r'\.init\(id: "(\w+)", title: ' + STR + r', icon: "[^"]+", tint: \d, why: ' + STR + r', steps: \[' + STR + ", " + STR + ", " + STR + r'\](?:, go: [^,)]+\)?)(?:, note: ' + STR + ")?", guide):
    found[m[1]] = dict(id=m[1], title=m[2], why=m[3], steps=[m[4], m[5], m[6]], note=m[7])

CHAPTERS = [
    ("keep", "night", "Keep", "Everything you’d hate to lose, or have found.", ["add", "camera", "voice", "library", "map", "albums", "search", "passwords", "breach", "codes", "passkeys", "expiring", "cards"]),
    ("talk", "dusk", "Talk", "Highly restricted, highly confidential, highly secure, end-to-end encrypted, and completely private.", ["chat", "seal", "link", "shared"]),
    ("make", "honey", "Make", "Professional tools that never upload a thing.", ["edit", "hide", "place", "collage", "clip", "pdf", "smaller", "mark", "video"]),
    ("check", "sage", "Check", "Look before you tap, scan, answer or pay.", ["qr", "message", "people", "browser", "player", "details"]),
    ("hide", "coral", "Cover", "For the moment someone is standing right there.", ["cover", "decoy", "travel", "erase", "attempts", "disguise", "slow"]),
    ("recover", "paper", "Recover", "Lost phone, forgotten PIN, or a frightening message.", ["checkup", "activity", "recovery", "trusted", "backup", "siri", "help"]),
]
lost = [n for n in re.findall(r", note: " + STR + r"\)", guide) if n not in [x["note"] for x in found.values()]]
assert not lost, f"notes in the Guide that didn’t make it here: {lost}"
missing = [f for c in CHAPTERS for f in c[4] if f not in found]
assert not missing, f"not in the Guide: {missing}"
assert not set(found) - {f for c in CHAPTERS for f in c[4]}, f"no chapter for {set(found) - {f for c in CHAPTERS for f in c[4]}}"
e = html.escape


def night(f):
    """The same film recorded in dark mode, when there is one."""
    return f' data-dark="media/dark/{f}-dark"' if all((here / f"media/dark/{f}-dark.{x}").exists() for x in ("mp4", "jpg")) else ""


def film(f):
    return f'<video muted loop playsinline preload="none" poster="media/{f}.jpg" data-src="media/{f}.mp4"{night(f)} aria-label="{e(found[f]["title"])}, shown in the app"></video>'


def chapter(c):
    key, paper, name, line, fs = c
    tabs = "".join(f'<button role="tab" id="t-{f}" aria-controls="p-{key}" aria-selected="{"true" if k == 0 else "false"}" tabindex="{0 if k == 0 else -1}" data-f="{f}">{e(found[f]["title"])}</button>' for k, f in enumerate(fs))
    pages = "".join(
        f'<div class="page" data-p="{f}"{"" if k == 0 else " hidden"}><div class="words"><h3>{e(found[f]["title"])}</h3><p class="why">{e(found[f]["why"])}</p><ol>{"".join(f"<li>{e(s)}</li>" for s in found[f]["steps"])}</ol>'
        + (f'<p class="note">{e(found[f]["note"])}</p>' if found[f]["note"] else "") + f'</div><div class="phone">{film(f)}</div></div>' for k, f in enumerate(fs))
    return f'''<section class="chapter {paper}" id="{key}"><div class="wrap"><header><h2>{name}</h2><p>{e(line)}</p></header>
<div class="tabs" role="tablist" aria-label="{name}">{tabs}</div><div class="pages" id="p-{key}" role="tabpanel" aria-labelledby="t-{fs[0]}">{pages}</div></div></section>'''


out = (here / "index.template.html").read_text().replace("{{first}}", "\n".join(map(chapter, CHAPTERS[:2]))).replace("{{rest}}", "\n".join(map(chapter, CHAPTERS[2:]))).replace("{{count}}", str(len(found))).replace('data-src="media/hero.mp4"', 'data-src="media/hero.mp4"' + night("hero"))
(here / "index.html").write_text(out)
need = [f"media/{f}.{x}" for f in found for x in ("mp4", "jpg")]
gone = [n for n in need if not (here / n).exists()]
print(f"{len(found)} features written" + (f", but {len(gone)} films or posters are missing: {', '.join(gone[:6])}" if gone else ""))
