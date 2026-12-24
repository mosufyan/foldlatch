#!/bin/zsh
# Incremental simulator build; prints only problems.
cd "$(dirname "$0")/.." && mkdir -p build
xcodebuild build -project Foldlatch.xcodeproj -scheme Foldlatch -destination "platform=iOS Simulator,name=${1:-iPhone 18 Pro}" -derivedDataPath build/app COMPILER_INDEX_STORE_ENABLE=NO > build/app.log 2>&1
grep -E "^/.*error:|^error:|\*\* " build/app.log | sort -u | cut -c1-260 | head -${2:-40}
