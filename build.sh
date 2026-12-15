#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export MACOSX_DEPLOYMENT_TARGET=14.0
[[ "$(uname -m)" == arm64 ]] || { echo "Build on Apple silicon" >&2; exit 1; }
Helper/build.sh
app=build/Commute.app/Contents
mkdir -p "$app/MacOS" "$app/Resources"
Tools/icon.sh
cp build/Commute.icns Resources/EveningStarTemplate.svg Resources/update.pub LICENSE "$app/Resources/"
cp App/Info.plist "$app/"
plutil -lint "$app/Info.plist"
swiftc -target arm64-apple-macosx14.0 -swift-version 6 -warnings-as-errors -parse-as-library App/Model.swift App/Connection.swift App/Updates.swift Tools/UpdateTests.swift Tools/ConnectionTests.swift Tests.swift -o build/Tests
build/Tests
swiftc -target arm64-apple-macosx14.0 -swift-version 6 -warnings-as-errors -parse-as-library -O App/*.swift -o "$app/MacOS/Commute"
vtool -show-build "$app/MacOS/Commute" | grep -Eq "minos +14\.0"
vtool -show-build Helper/commute | grep -Eq "minos +14\.0"
sign=(--force --options runtime --sign "${APP_IDENTITY:--}")
if [[ -n "${APP_IDENTITY:-}" ]]; then sign+=(--timestamp); fi
codesign "${sign[@]}" build/Commute.app
codesign --verify --strict build/Commute.app
