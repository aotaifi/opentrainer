#!/bin/sh
# Runs the acceptance scenarios in the simulator against the local Sheets stand-in.
cd "$(dirname "$0")/.." || exit 1
xcodegen generate -q || exit 1
swift build --package-path Core --product fake-sheets >/dev/null || exit 1
server="$(swift build --package-path Core --show-bin-path)/fake-sheets"
pids=""
for port in 8101 8102 8103 8104 8105 8106; do "$server" $port >/dev/null & pids="$pids $!"; done
trap 'kill $pids 2>/dev/null' EXIT
rm -rf build/ui.xcresult
xcodebuild test -project OpenTraining.xcodeproj -scheme OpenTraining -destination "${DESTINATION:-platform=iOS Simulator,name=iPhone 18 Pro}" \
  -derivedDataPath build -resultBundlePath build/ui.xcresult -parallel-testing-enabled YES -maximum-parallel-testing-workers "${WORKERS:-3}" "$@" > build/ui.log 2>&1
code=$?
grep -v nw_proxy build/ui.log | grep -E "\.swift:[0-9]+(:[0-9]+)?: error|Test [Cc]ase.*(passed|failed)|TEST (SUCCEEDED|FAILED)|BUILD FAILED" | cut -c1-400 | sort -u
exit $code
