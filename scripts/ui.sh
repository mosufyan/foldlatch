#!/bin/zsh
# Runs named walkthroughs on an already built app and saves their screenshots in build/shots/<device>.
# Usage: DEVICE="iPhone 17" scripts/ui.sh testPhotoStudio testCollageAndFileTools
cd "$(dirname "$0")/.." || exit 1; N="${DEVICE:-iPhone 17}"; K="${N// /-}"; rm -rf "build/$K.xcresult" "build/shots/$K"; mkdir -p "build/shots/$K"
ONLY=(); for t in "$@"; do ONLY+=(-only-testing:FoldlatchUITests/FlowTests/$t); done
RUN="$(/bin/ls -t build/${APP:-app}/Build/Products/*.xctestrun | head -1)"
# Pictures are enough. Xcode otherwise records the whole screen, which once filled the disk.
sed -i "" "s/<string>screenRecording<\/string>/<string>screenshots<\/string>/" "$RUN"
xcodebuild test-without-building -xctestrun "$RUN" -destination "platform=iOS Simulator,name=$N" -parallel-testing-enabled NO -collect-test-diagnostics never $ONLY -resultBundlePath "build/$K.xcresult" > "build/$K.log" 2>&1
grep -hE "error:|Test Case.*(passed|failed)" "build/$K.log" | cut -c1-330 | sort -u
xcrun xcresulttool export attachments --path "build/$K.xcresult" --output-path "build/shots/$K" > /dev/null 2>&1
python3 - "build/shots/$K" <<'P'
import json,os,sys
d=sys.argv[1]
for t in json.load(open(d+"/manifest.json")):
    for a in t["attachments"]:
        s=os.path.join(d,a["exportedFileName"]); n=a["suggestedHumanReadableName"].split("_")[0]
        if s.endswith(".png"): os.replace(s,f"{d}/{n}.png")
        elif os.path.exists(s): os.remove(s)
P
rm -rf "build/$K.xcresult"
