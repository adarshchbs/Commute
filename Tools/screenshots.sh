#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p docs build/Preview.app/Contents/MacOS
cp App/Info.plist build/Preview.app/Contents/
swiftc -swift-version 6 -D SCREENSHOT -parse-as-library App/*.swift Tools/Screenshots.swift -o build/Preview.app/Contents/MacOS/Commute
build/Preview.app/Contents/MacOS/Commute
