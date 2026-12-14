#!/bin/bash
set -euo pipefail
label=local.commute-menu
agent="$HOME/Library/LaunchAgents/$label.plist"
domain="gui/$(id -u)"
app="$HOME/Applications/Commute.app"
if launchctl print "$domain/$label" >/dev/null 2>&1; then launchctl bootout "$domain/$label"; fi
if [[ -f "$agent" && "$(plutil -extract Label raw -o - "$agent")" == "$label" ]]; then unlink "$agent"; fi
if [[ -d "$app" && "$(plutil -extract CFBundleIdentifier raw -o - "$app/Contents/Info.plist")" == "$label" ]]; then
    mv "$app" "$HOME/.Trash/Commute-$(date +%s).app"
fi
