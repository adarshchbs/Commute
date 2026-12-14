#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
clang -fobjc-arc -Wall -Wextra -Werror -O2 -framework Foundation -framework IOKit commute.m -o commute
./commute --test
plutil -lint local.commute-sleep.plist
if [[ -n "${APP_IDENTITY:-}" ]]; then codesign --force --timestamp --options runtime --sign "$APP_IDENTITY" commute; fi
codesign --verify commute
shasum -a 256 commute local.commute-sleep.plist > checksums
