#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
[[ "$(id -u)" == "$(stat -f %u "/Library/Application Support/local.commute-sleep/limits")" ]] || {
    echo "Install the helper first from this user account." >&2
    exit 1
}
app="$HOME/Applications/Commute.app"
label=local.commute-menu
agent="$HOME/Library/LaunchAgents/$label.plist"
domain="gui/$(id -u)"
codesign --verify --strict build/Commute.app
build/Tests --live
mkdir -p "$HOME/Applications" "$HOME/Library/LaunchAgents"
if [[ -e "$app" ]]; then
    [[ "$(plutil -extract CFBundleIdentifier raw -o - "$app/Contents/Info.plist")" == "$label" ]]
fi
if launchctl print "$domain/$label" >/dev/null 2>&1; then launchctl bootout "$domain/$label"; fi
ditto build/Commute.app "$app"
codesign --verify --strict "$app"
cat > "$agent" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>$label</string>
<key>ProgramArguments</key><array><string>$app/Contents/MacOS/Commute</string></array>
<key>RunAtLoad</key><true/>
<key>LimitLoadToSessionType</key><string>Aqua</string>
</dict></plist>
PLIST
plutil -lint "$agent"
launchctl bootstrap "$domain" "$agent"
sleep 2
launchctl print "$domain/$label" | grep -E 'state = running|pid = '
