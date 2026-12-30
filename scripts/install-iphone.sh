#!/bin/sh
# Puts the last checked version (tag "checked", set by scripts/check.sh) on the iPhone, by cable or Wi-Fi.
# Installs over the old version, so all data stays. With a free Apple ID an installation lasts 7 days.
#   install-iphone.sh          now, with messages
#   install-iphone.sh --build-only   tries everything except the installation
#   install-iphone.sh --auto   only when due; run every hour by the job from scripts/auto-renew.sh
export LANG=en_US.UTF-8 PATH=/usr/bin:/bin:/usr/sbin:/sbin
repo=${OT_REPO:-$(cd "$(dirname "$0")/.." && pwd)}
state="$repo/.renew"; mkdir -p "$state"; cd "$state" || exit 1
auto=; [ "$1" = --auto ] && auto=1
build_only=; [ "$1" = --build-only ] && build_only=1
now=$(date +%s); day=86400
expires=$(cat expires 2>/dev/null || echo 0); left=$((expires - now))
wanted=$(git -C "$repo" rev-parse -q --verify 'checked^{commit}') || { echo "No checked version yet. Commit, then run scripts/check.sh."; exit 1; }

say() { echo "$(date '+%Y-%m-%d %H:%M') $*" | tee -a renew.log; }
fail() {
  say "$1"
  # Tell in time, at most twice a day, and only when it gets close.
  if [ $auto ] && [ $left -lt $((2 * day)) ] && [ $((now - $(cat warned 2>/dev/null || echo 0))) -gt $((day / 2)) ]; then
    echo "$now" > warned
    osascript -e "display notification \"$1\" with title \"OpenTraining will stop opening soon\" sound name \"default\"" 2>/dev/null
  fi
  exit 1
}

# Due: a newer checked version, or less than 4 of the 7 days left.
if [ $auto ] && [ "$wanted" = "$(cat installed 2>/dev/null)" ] && [ $left -gt $((4 * day)) ]; then exit 0; fi
find lock -maxdepth 0 -mmin +60 -exec rmdir {} \; 2>/dev/null
mkdir lock 2>/dev/null || { [ $auto ] || echo "An installation is already running."; exit 0; }
trap 'rmdir "$state/lock" 2>/dev/null' EXIT

# Personal values live outside git, so they are read from the working folder.
setting() { cat "$repo/Config/App.xcconfig" "$repo/Config/Local.xcconfig" 2>/dev/null | sed -n "s/^$1 *= *//p" | tail -1; }
bundle=$(setting APP_BUNDLE_ID)
[ -n "$bundle" ] && [ "$bundle" != org.opentraining.app ] || fail "Set your own APP_BUNDLE_ID in Config/Local.xcconfig first."

xcrun devicectl list devices --json-output devices.json >/dev/null 2>&1
set -- $(python3 - "$IPHONE" <<'PY'
import json, plistlib, subprocess, sys
devices = json.load(open("devices.json"))["result"]["devices"]
phones = [d for d in devices if d["hardwareProperties"].get("reality") == "physical" and d["hardwareProperties"].get("deviceType") == "iPhone"]
if sys.argv[1]: phones = [d for d in phones if d["hardwareProperties"]["udid"] == sys.argv[1]]
prefs = plistlib.loads(subprocess.run(["defaults", "export", "com.apple.dt.Xcode", "-"], capture_output=True).stdout or b"<plist><dict/></plist>")
teams = [t["teamID"] for group in prefs.get("IDEProvisioningTeamByIdentifier", {}).values() for t in group]
print(len(phones), phones[0]["hardwareProperties"]["udid"] if phones else "-", teams[0] if teams else "-",
      phones[0].get("connectionProperties", {}).get("transportType", "-") if phones else "-")
PY
)
count=${1:-0} phone=$2 team=$(setting DEVELOPMENT_TEAM); team=${team:-$3} way=$4
[ "$count" -gt 1 ] && fail "Several iPhones found. Run: IPHONE=<UDID> scripts/install-iphone.sh"
[ "$count" = 1 ] && apps=$(xcrun devicectl device info processes --device "$phone" --timeout 40 2>/dev/null) \
  || fail "iPhone not reachable. Unlock it and connect it by cable or the same Wi-Fi."
[ "$team" = - ] && fail "No Apple ID in Xcode. Sign in under Settings > Accounts."
# Installing closes the app. Do not do that during a workout unless time is running out.
open=; case "$apps" in *OpenTraining.app/*) open=1 ;; esac
if [ $auto ] && [ $open ] && [ $left -gt $((2 * day)) ]; then say "The app is open, trying again later."; exit 0; fi

say "Building $(git -C "$repo" rev-parse --short "$wanted") …"
rm -rf src && mkdir src && git -C "$repo" archive "$wanted" | tar -x -C src || fail "Cannot read the source."
cp "$repo/Config/Local.xcconfig" src/Config/ || fail "Config/Local.xcconfig is missing."
# Xcode reuses a profile until it expires, and with it the old end date. Set ours aside so that a new one is made.
profiles="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"; mkdir -p old
value() { security cms -D -i "$1" 2>/dev/null | plutil -extract "$2" raw - 2>/dev/null; }
for file in "$profiles"/*.mobileprovision; do
  [ "$(value "$file" Entitlements.application-identifier)" = "$team.$bundle" ] && mv "$file" old/
done
app=derived/Build/Products/Release-iphoneos/OpenTraining.app
if ! xcodebuild build -project src/OpenTraining.xcodeproj -scheme OpenTraining -configuration Release -destination generic/platform=iOS \
  -derivedDataPath derived -allowProvisioningUpdates DEVELOPMENT_TEAM="$team" > build.log 2>&1; then
  mv old/*.mobileprovision "$profiles"/ 2>/dev/null
  fail "Build failed: $(grep -m1 'error:' build.log | tr -d '"\\' | cut -c1-160)"
fi
rm -f old/*.mobileprovision
end=$(value "$app/embedded.mobileprovision" ExpirationDate)
end=$(date -j -u -f %Y-%m-%dT%H:%M:%SZ "$end" +%s) || fail "Cannot read the end date."
[ $build_only ] && { say "Built only, would last until $(date -r "$end" '+%Y-%m-%d %H:%M')."; exit 0; }
xcrun devicectl device install app --device "$phone" "$app" > install.log 2>&1 || fail "Not installed. Unlock the iPhone and try again."
echo "$end" > expires; echo "$wanted" > installed; rm -f warned
say "Installed ($way), lasts until $(date -r "$end" '+%Y-%m-%d %H:%M')."
