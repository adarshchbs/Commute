#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
dir=build/Commute.iconset
mkdir -p "$dir"
for size in 16 32 128 256 512; do
    for scale in 1 2; do
        pixels=$((size*scale))
        extra=""
        if [[ $scale == 2 ]]; then extra="@2x"; fi
        sips -z "$pixels" "$pixels" Resources/Commute.png --out "$dir/icon_${size}x${size}$extra.png" >/dev/null
    done
done
iconutil -c icns "$dir" -o build/Commute.icns
