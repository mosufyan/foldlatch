#!/bin/zsh
# Films the app for the website. Walks through FilmTests on a built app, records the simulator, and cuts one film and poster per mark.
# Usage: DEVICE="iPhone 17" scripts/film.sh testGuideOne   (needs ffmpeg, and node server/dev/local.js for the chat)
cd "$(dirname "$0")/.." || exit 1; N="${DEVICE:-iPhone 17}"; T="$1"; W="build/film-$T"; M="${OUT:-website/media}"; mkdir -p "$W" "$M"
U=$(xcrun simctl list devices available | grep -F "    $N (" | head -1 | grep -oE '[0-9A-F-]{36}')
xcrun simctl status_bar "$U" override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3 --cellularBars 4
rm -rf "$W/r.xcresult" "$W/raw.mov"
xcrun simctl io "$U" recordVideo --codec h264 --force "$W/raw.mov" 2> "$W/rec.log" & R=$!
for i in {1..60}; do grep -q "Recording started" "$W/rec.log" && break; sleep 0.1; done; python3 -c 'import time;print(time.time())' > "$W/start"
RUN="$(/bin/ls -t build/${APP:-app}/Build/Products/*.xctestrun | head -1)"
# Pictures are enough. Xcode otherwise records the whole screen, which once filled the disk.
sed -i "" "s/<string>screenRecording<\/string>/<string>screenshots<\/string>/" "$RUN"
xcodebuild test-without-building -xctestrun "$RUN" -destination "platform=iOS Simulator,id=$U" -parallel-testing-enabled NO -collect-test-diagnostics never -only-testing:"FoldlatchUITests/FilmTests/$T" -resultBundlePath "$W/r.xcresult" > "$W/test.log" 2>&1
kill -INT $R; wait $R; rm -rf "$W/r.xcresult"; grep -hE "error:|Test Case.*(passed|failed)" "$W/test.log" | cut -c1-300 | sort -u
python3 - "$W" "$T" "$M" <<'P'
import json, os, re, subprocess, sys
from concurrent.futures import ThreadPoolExecutor
w = sys.argv[1]; t0 = float(open(w + "/start").read()); marks = re.findall(r"FILM (\S+) ([\d.]+) ([\d.]+)(?: M([\d.,]*))?", open(w + "/test.log").read())
trim = "scale=600:-2"  # the whole screen, so every film fits the same phone on the website
def cut(m):
    n, a, b = m[0], float(m[1]) - t0, float(m[2]) - float(m[1]) - 1.5; # the picture runs up to a second behind the clock, and the next thing must not show
    o = sys.argv[3] + "/" + n
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-ss", f"{a:.2f}", "-i", w + "/raw.mov", "-t", f"{b:.2f}", "-vf", "fps=30," + trim, "-an", "-c:v", "libx264", "-preset", "slow", "-crf", "29", "-pix_fmt", "yuv420p", "-movflags", "+faststart", o + ".mp4"], check=True)
    # A still ending is recorded shorter than it lasted, so the poster is taken from the film's real length. Three films only settle on their screen near the end.
    d = float(subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", o + ".mp4"], capture_output=True, text=True, check=True).stdout)
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-ss", f"{min(b * (.9 if n.split('-')[0] in ('cover', 'passkeys', 'people') else .72), d - .3):.2f}", "-i", o + ".mp4", "-frames:v", "1", "-q:v", "4", o + ".jpg"], check=True); return f"{n} {b:.1f}s"
print("\n".join(ThreadPoolExecutor(3).map(cut, marks)))
# Where each Guide step begins, as a part of the film's length, so the app's caption can follow the film.
f = sys.argv[3] + "/steps.json"; steps = json.load(open(f)) if os.path.exists(f) else {}
for m in marks:
    b = float(m[2]) - float(m[1]) - 1.5; steps[m[0]] = [round(min(1, max(0, (float(x) - float(m[1])) / b)), 3) for x in m[3].split(",") if x]
json.dump(steps, open(f, "w"), indent=0, sort_keys=True)
P
[ -n "$KEEP" ] || rm -f "$W/raw.mov"
