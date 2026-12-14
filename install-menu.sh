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
Tools/start-menu.sh "$app"
