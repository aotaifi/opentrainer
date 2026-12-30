#!/bin/sh
# Builds the app for the simulator and prints only what matters.
cd "$(dirname "$0")/.." || exit 1
xcodegen generate -q || exit 1
xcodebuild -project OpenTraining.xcodeproj -scheme OpenTraining -destination "${1:-platform=iOS Simulator,name=iPhone 18 Pro}" \
  -derivedDataPath build build 2>&1 | grep -E "error:|warning: [^M]|BUILD" | sort -u
