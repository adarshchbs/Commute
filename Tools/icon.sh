#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
swiftc -swift-version 6 -warnings-as-errors Tools/RenderIcon.swift -o build/render-icon
build/render-icon Resources/Commute.svg build/Commute.iconset
iconutil -c icns build/Commute.iconset -o build/Commute.icns
