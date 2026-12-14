#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
Helper/build.sh
app=build/Commute.app/Contents
mkdir -p "$app/MacOS"
cp App/Info.plist "$app/"
plutil -lint "$app/Info.plist"
swiftc -swift-version 6 -warnings-as-errors -parse-as-library App/Model.swift Tests.swift -o build/Tests
build/Tests
swiftc -swift-version 6 -warnings-as-errors -parse-as-library -O App/*.swift -o "$app/MacOS/Commute"
codesign --force --sign - --options runtime build/Commute.app
codesign --verify --strict build/Commute.app
