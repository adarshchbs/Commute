#!/bin/bash
# Local development only. Match the Apple Development certificate of another
# app without storing its identity, account name or fingerprint in the project.
set -euo pipefail
[[ $# == 1 && -d "$1" ]] || { echo "Usage: Tools/build-local.sh /path/to/signed.app" >&2; exit 2; }
ref="$(cd "$1" && pwd -P)"
cd "$(dirname "$0")/.."
[[ -z "${APP_IDENTITY:-}${INSTALLER_IDENTITY:-}${NOTARY_PROFILE:-}" ]] || {
    echo "Unset distribution credentials for a local build." >&2; exit 1;
}
codesign --verify --strict "$ref"
mkdir -p build
certs="$(mktemp -d build/local-signing.XXXXXXXX)"
trap 'for cert in "$certs"/*; do if [[ -f "$cert" ]]; then unlink "$cert"; fi; done; rmdir "$certs"' EXIT
codesign -d --extract-certificates="$certs/ref" "$ref"
[[ -s "$certs/ref0" ]] || { echo "Reference has no signing certificate" >&2; exit 1; }
identity="$(shasum -a 1 "$certs/ref0" | awk '{print toupper($1)}')"
security find-identity -v -p codesigning | awk -v id="$identity" '$2==id && /"Apple Development:/ {n++} END {exit n!=1}' || {
    echo "No matching Apple Development identity is available in Keychain." >&2
    exit 1
}
./build.sh
for artifact in Helper/commute build/Commute.app; do
    codesign --force --options runtime --timestamp=none --sign "$identity" "$artifact"
    codesign --verify --strict "$artifact"
    codesign -d --extract-certificates="$certs/$(basename "$artifact")" "$artifact"
    cmp "$certs/ref0" "$certs/$(basename "$artifact")0"
done
(cd Helper && shasum -a 256 commute local.commute-sleep.plist > checksums)
echo "Verified both local signatures against the reference certificate."
