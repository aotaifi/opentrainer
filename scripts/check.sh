#!/bin/sh
# Everything that has to pass before a push: core tests, app build for the iPhone, simulator scenarios.
cd "$(dirname "$0")/.." || exit 1
mkdir -p build
version=$(git rev-parse HEAD)
clean() { [ -z "$(git status --porcelain)" ] && [ "$(git rev-parse HEAD)" = "$version" ]; }
clean && committed=1
swift test --package-path Core > build/core.log 2>&1 & core=$!
scripts/test-ui.sh & ui=$!
wait $core; a=$?; grep -E "Test run|✘|error:" build/core.log
wait $ui; b=$?
xcodebuild build -project OpenTraining.xcodeproj -scheme OpenTraining -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath build/device CODE_SIGNING_ALLOWED=NO -quiet; c=$?
[ $a = 0 ] && [ $b = 0 ] && [ $c = 0 ] && {
  echo "ALL GREEN"
  # Only a committed version that passed as a whole may go to the iPhone.
  [ "$committed" ] && clean && git tag -f checked >/dev/null && echo "Cleared for the iPhone: $(git rev-parse --short HEAD)"
  exit 0
}
echo "FAILED: core=$a ui=$b release=$c"; exit 1
