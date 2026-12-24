#!/bin/zsh
# Walks through the real app on two simulators at once (more than two overloads a laptop). Usage: scripts/uitest.sh [test ...]
# Screenshots go to build/shots. Runs one at a time if the Mac is busy, and refuses to start when the disk is nearly full.
cd "$(dirname "$0")/.." || exit 1
FREE=$(df -g /System/Volumes/Data | awk 'NR==2{print $4}')
[ "$FREE" -lt 2 ] && { echo "Only ${FREE} GB free; stopping."; exit 1; }
A=${DEVICE:-iPhone 17} B=${DEVICE2:-iPhone 17e}
rm -rf build/ui build/shots; mkdir -p build/ui build/shots
xcodebuild build-for-testing -project Foldlatch.xcodeproj -scheme Foldlatch -destination "platform=iOS Simulator,name=$A" -derivedDataPath build/app COMPILER_INDEX_STORE_ENABLE=NO > build/ui/build.log 2>&1 || { grep -E "error:" build/ui/build.log | sort -u | head -20; exit 1; }
RUN=$(ls -t build/app/Build/Products/*.xctestrun | head -1)
# Longest first, so that dealing them out alternately gives two groups of similar length.
ALL=(testWrongPINDecoyAndDisguise testLocksWhenLeavingAndLockout testRecordsAlbumPINAndEveryScreen testLibraryViewerSearchAndTrash testHugeTextAndLandscape testWidgetLinksMeetTheLock)
for t in $(grep -oE "func test[A-Za-z]+" FoldlatchUITests/FlowTests.swift | cut -c6-); do (( ${ALL[(Ie)$t]} )) || ALL+=($t); done
[ $# -gt 0 ] && ALL=("$@")
G1=() G2=(); i=0; for t in $ALL; do (( i++ % 2 )) && G2+=("-only-testing:FoldlatchUITests/FlowTests/$t") || G1+=("-only-testing:FoldlatchUITests/FlowTests/$t"); done
go() { local n=$1 d=$2; shift 2; [ $# -eq 0 ] && return
  xcodebuild test-without-building -xctestrun "$RUN" -destination "platform=iOS Simulator,name=$d" -parallel-testing-enabled NO -collect-test-diagnostics never "$@" -resultBundlePath build/ui/$n.xcresult > build/ui/$n.log 2>&1
  xcrun xcresulttool export attachments --path build/ui/$n.xcresult --output-path build/shots/raw$n > /dev/null 2>&1 }
LOAD=$(sysctl -n vm.loadavg | awk '{print int($2)}')
go 1 "$A" $G1 & 
[ "$LOAD" -gt $(( $(sysctl -n hw.ncpu) * 2 )) ] && { echo "Mac is busy (load $LOAD): one simulator at a time."; wait; }
go 2 "$B" $G2 &
wait
grep -hE "error:|Test Case.*(passed|failed)" build/ui/[12].log | cut -c1-330 | sort -u
grep -hE "^\*\* " build/ui/[12].log
python3 - <<'P'
import glob,json,shutil
for m in glob.glob("build/shots/raw*/manifest.json"):
    for t in json.load(open(m)):
        for a in t["attachments"]:
            n=a["suggestedHumanReadableName"]
            if n[:2].isdigit(): shutil.move(m.replace("manifest.json",a["exportedFileName"]),"build/shots/"+n.split("_")[0].replace(" ","-")+".png")
P
ls build/shots
