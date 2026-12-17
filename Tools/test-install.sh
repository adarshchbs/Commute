#!/bin/bash
# Validate user startup in a throwaway home. No launchd or power changes.
set -euo pipefail
cd "$(dirname "$0")/.."
base="$(mktemp -d "$PWD/build/.agent.XXXXXXXX")"
export HOME="$base"
app="$base/Applications/My & Other/Commute.app"
mkdir -p "$(dirname "$app")"
ditto build/Commute.app "$app"
icon="$(plutil -extract CFBundleIconFile raw -o - "$app/Contents/Info.plist")"
cmp build/Commute.icns "$app/Contents/Resources/$icon"
cmp Resources/EveningStarTemplate.svg "$app/Contents/Resources/EveningStarTemplate.svg"
echo "PASS: installed app artwork and menu bar template match"
# Keep optional CoreWLAN retries independent of location authorization.
info="$(plutil -convert xml1 -o - "$app/Contents/Info.plist")"
libraries="$(otool -L "$app/Contents/MacOS/Commute")"
if [[ "$info" == *"<key>NSLocation"* || "$libraries" == *CoreLocation.framework* ]]; then
    echo "Unexpected location permission or CoreLocation dependency" >&2
    exit 1
fi
echo "PASS: no location usage keys or CoreLocation dependency"
# Only run the plist generation half, never load the service in this test.
sed '/^if launchctl print/,$d' Tools/start-menu.sh > "$base/generate.sh"
/bin/bash "$base/generate.sh" "$app"
agent=("$HOME"/Library/LaunchAgents/commute.*)
[[ "$(plutil -extract ProgramArguments.0 raw -o - "${agent[0]}")" == "$app/Contents/MacOS/Commute" ]]
[[ "$(plutil -extract RunAtLoad raw -o - "${agent[0]}")" == true ]]
if ./Packaging/preinstall fixture fixture /Volumes/Unsupported; then
    echo "Unexpectedly accepted an offline volume" >&2
    exit 1
fi
echo "PASS: menu agent and install volume checks"
