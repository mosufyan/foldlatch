#!/bin/zsh
# Records every film of the real app on a fresh iPhone 18 Pro simulator: light into website/media, dark into website/media/dark,
# then puts them inside the app for the Guide. Needs a built app (scripts/t.sh), ffmpeg, and node server/dev/local.js for the chat.
# Usage: scripts/films-all.sh            (both)      scripts/films-all.sh light testRealKeep   (one pass, chosen scripts)
cd "$(dirname "$0")/.." || exit 1
MODES=(light dark); [ -n "$1" ] && { MODES=($1); shift; }
TESTS=(testChat testStudio testCollage testEdit testClip testGuideCamera testRealKeep testRealRecords testRealAdd testRealEdits testRealFiles testRealSafety testRealPlayer testRealShare testRealLink testRealGuard testRealLock); [ $# -gt 0 ] && TESTS=("$@")
U=$(xcrun simctl create "Foldlatch Film" "iPhone 18 Pro") || exit 1; echo "$U" > build/film-sim; xcrun simctl boot "$U"; sleep 60
# A new simulator shows a "slide to type" tip over the keyboard once; it must not land in a film.
xcrun simctl spawn "$U" defaults write com.apple.keyboard.preferences DidShowContinuousPathIntroduction -bool true
for m in $MODES; do
  # The simulator itself is switched, so the app, the keyboard and every system sheet match.
  xcrun simctl ui "$U" appearance "$m"; sleep 3
  for t in $TESTS; do
  echo "== $m $t"
  if [ "$m" = dark ]; then TEST_RUNNER_FILM_DARK=1 OUT=website/media/dark DEVICE="Foldlatch Film" scripts/film.sh "$t" </dev/null 2>&1 | grep -v "^$\|Recording completed\|Wrote video" | cut -c1-400
  else DEVICE="Foldlatch Film" scripts/film.sh "$t" </dev/null 2>&1 | grep -v "^$\|Recording completed\|Wrote video" | cut -c1-400; fi
  grep -a "STUCK-ON" "build/film-$t/test.log" | cut -c1-900
done; done
xcrun simctl shutdown "$U"; xcrun simctl delete "$U"; rm -f build/film-sim
scripts/guide-films.sh
# A dark film that came out light is worse than none: say so loudly.
python3 -I - <<'P'
import glob, os
from PIL import Image
def lum(f): im = Image.open(f).convert("L").resize((20, 40)); return sum(im.tobytes()) / 800
bad = [os.path.basename(f) for f in sorted(glob.glob("website/media/dark/*-dark.jpg")) if os.path.exists(f.replace("/dark/", "/").replace("-dark.jpg", ".jpg")) and lum(f) > lum(f.replace("/dark/", "/").replace("-dark.jpg", ".jpg")) - 25]
print("dark films that are not darker than their light ones:", ", ".join(bad) or "none")
P
