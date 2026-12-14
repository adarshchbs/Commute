#!/bin/bash
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
app="$1"
label=local.commute-menu
agent="$HOME/Library/LaunchAgents/$label.plist"
domain="gui/$(id -u)"
[[ "$(id -u)" -ge 500 ]]
codesign --verify --strict "$app"
mkdir -p "$HOME/Library/LaunchAgents"
temporary="$(mktemp "$HOME/Library/LaunchAgents/commute.XXXXXXXX")"
plutil -create xml1 "$temporary"
plutil -insert Label -string "$label" "$temporary"
plutil -insert ProgramArguments -xml '<array/>' "$temporary"
plutil -insert ProgramArguments.0 -string "$app/Contents/MacOS/Commute" "$temporary"
plutil -insert RunAtLoad -bool YES "$temporary"
plutil -insert LimitLoadToSessionType -string Aqua "$temporary"
plutil -lint "$temporary"
if launchctl print "$domain/$label" >/dev/null 2>&1; then launchctl bootout "$domain/$label"; fi
mv -f "$temporary" "$agent"
launchctl bootstrap "$domain" "$agent"
sleep 2
launchctl print "$domain/$label" | grep 'state = running'
