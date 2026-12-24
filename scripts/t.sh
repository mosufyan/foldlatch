#!/bin/zsh
# Builds once, then runs the named unit test classes. Usage: scripts/t.sh StudioTests HardeningTests
cd "$(dirname "$0")/.." || exit 1; D="platform=iOS Simulator,name=${DEVICE:-iPhone 17}"; mkdir -p build
xcodebuild build-for-testing -project Foldlatch.xcodeproj -scheme Foldlatch -destination "$D" -derivedDataPath build/app COMPILER_INDEX_STORE_ENABLE=NO > build/b.log 2>&1 || { grep -hE "^/.*error:" build/b.log | sort -u | cut -c1-260 | head -20; exit 1; }
ONLY=(); for t in "$@"; do ONLY+=(-only-testing:FoldlatchTests/$t); done
xcodebuild test-without-building -xctestrun "$(/bin/ls -t build/app/Build/Products/*.xctestrun | head -1)" -destination "$D" -parallel-testing-enabled NO -collect-test-diagnostics never $ONLY > build/h.log 2>&1
grep -hE ": error:|Test Case.*failed" build/h.log | cut -c1-280 | sort -u | head -40; echo "passed=$(grep -cE 'Test Case.*passed' build/h.log) failed=$(grep -cE 'Test Case.*failed' build/h.log)"
