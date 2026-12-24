#!/bin/zsh
# Runs the unit tests on one simulator. Usage: scripts/unittest.sh [rounds]. Stops if the disk is nearly full.
cd "$(dirname "$0")/.." || exit 1
FREE=$(df -g /System/Volumes/Data | awk 'NR==2{print $4}')
[ "$FREE" -lt 2 ] && { echo "Only ${FREE} GB free; stopping."; exit 1; }
DEVICE=${DEVICE:-iPhone 17}; rm -rf build/unit; mkdir -p build/unit
xcodebuild build-for-testing -project Foldlatch.xcodeproj -scheme Foldlatch -destination "platform=iOS Simulator,name=$DEVICE" -derivedDataPath build/app COMPILER_INDEX_STORE_ENABLE=NO > build/unit/build.log 2>&1 || { grep -E "error:" build/unit/build.log | sort -u | cut -c1-260 | head -30; exit 1; }
REP=(); [ "${1:-1}" -gt 1 ] && REP=(-test-iterations $1)
RUN=$(ls -t build/app/Build/Products/*.xctestrun | head -1)
xcodebuild test-without-building -xctestrun "$RUN" -destination "platform=iOS Simulator,name=$DEVICE" -parallel-testing-enabled NO -collect-test-diagnostics never -only-testing:FoldlatchTests $REP -resultBundlePath build/unit/r.xcresult > build/unit/run.log 2>&1
grep -hE "error:|Test Case.*failed" build/unit/run.log | cut -c1-330 | sort | uniq -c | head -40
echo "passed=$(grep -cE 'Test Case.*passed' build/unit/run.log) failed=$(grep -cE 'Test Case.*failed' build/unit/run.log) $(grep -E '^\*\* ' build/unit/run.log | tail -1)"
