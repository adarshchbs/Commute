#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
Tools/icon.sh
mkdir -p docs build/Preview.app/Contents/{MacOS,Resources}
cp App/Info.plist build/Preview.app/Contents/
plutil -replace CFBundleIdentifier -string local.commute-preview build/Preview.app/Contents/Info.plist
cp build/Commute.icns build/Preview.app/Contents/Resources/
swiftc -swift-version 6 -D SCREENSHOT -parse-as-library App/*.swift Tools/Screenshots.swift -o build/Preview.app/Contents/MacOS/Commute
build/Preview.app/Contents/MacOS/Commute
