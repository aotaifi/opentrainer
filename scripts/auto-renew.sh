#!/bin/sh
# Hourly job on this Mac that keeps OpenTraining on the iPhone alive and up to date.
#   auto-renew.sh on | off | status
repo=$(cd "$(dirname "$0")/.." && pwd); bundle=$(cat "$repo/Config/App.xcconfig" "$repo/Config/Local.xcconfig" 2>/dev/null | sed -n 's/^APP_BUNDLE_ID *= *//p' | tail -1)
label=$bundle-renew
plist="$HOME/Library/LaunchAgents/$label.plist"; state="$repo/.renew"
case "$1" in
on)
  # The job runs its own copy, so work on the scripts never affects it. Run "on" again to update it.
  mkdir -p "$state" && cp "$repo/scripts/install-iphone.sh" "$state/job.sh" || exit 1
  cat > "$plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>$label</string>
<key>ProgramArguments</key><array><string>/bin/sh</string><string>$state/job.sh</string><string>--auto</string></array>
<key>EnvironmentVariables</key><dict><key>OT_REPO</key><string>$repo</string></dict>
<key>StartInterval</key><integer>3600</integer>
<key>RunAtLoad</key><true/>
<key>ProcessType</key><string>Background</string>
<key>StandardOutPath</key><string>/dev/null</string>
<key>StandardErrorPath</key><string>$state/job.err</string>
</dict></plist>
P
  launchctl bootout "gui/$(id -u)/$label" 2>/dev/null; sleep 1
  launchctl bootstrap "gui/$(id -u)" "$plist" && echo "On. This Mac checks every hour." ;;
off) launchctl bootout "gui/$(id -u)/$label" 2>/dev/null; rm -f "$plist"; echo "Off. The app keeps opening until its end date." ;;
*)
  launchctl print "gui/$(id -u)/$label" >/dev/null 2>&1 && echo "Automatic renewal: on" || echo "Automatic renewal: off"
  [ -f "$state/expires" ] && echo "The app lasts until $(date -r "$(cat "$state/expires")" '+%Y-%m-%d %H:%M')"
  tail -5 "$state/renew.log" 2>/dev/null ;;
esac
