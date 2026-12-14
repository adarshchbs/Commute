#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version="$(plutil -extract CFBundleShortVersionString raw -o - App/Info.plist)"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
if [[ -n "${APP_IDENTITY:-}${INSTALLER_IDENTITY:-}${NOTARY_PROFILE:-}" ]]; then
    : "${APP_IDENTITY:?Missing Developer ID Application}" "${INSTALLER_IDENTITY:?Missing Developer ID Installer}" "${NOTARY_PROFILE:?Missing notarytool profile}"
fi
./build.sh
stage="$(mktemp -d build/.package.XXXXXXXX)"
mkdir -p "$stage/root/Applications" "$stage/scripts" build/dist
ditto --noextattr --noqtn build/Commute.app "$stage/root/Applications/Commute.app"
cp Packaging/preinstall Packaging/postinstall Tools/start-menu.sh Helper/{install.sh,commute,local.commute-sleep.plist,checksums} "$stage/scripts/"
chmod 755 "$stage/scripts/"{preinstall,postinstall,commute,install.sh,start-menu.sh}
pkg="build/dist/Commute-$version-arm64.pkg"
options=()
if [[ -n "${INSTALLER_IDENTITY:-}" ]]; then
    options=(--sign "$INSTALLER_IDENTITY" --timestamp)
fi
pkgbuild --root "$stage/root" --install-location / --ownership recommended \
    --component-plist Packaging/components.plist --scripts "$stage/scripts" \
    --identifier local.commute.installer --version "$version" \
    ${options[@]+"${options[@]}"} "$stage/Commute.pkg"
if [[ -n "${NOTARY_PROFILE:-}" ]]; then
    pkgutil --check-signature "$stage/Commute.pkg"
    xcrun notarytool submit "$stage/Commute.pkg" --keychain-profile "$NOTARY_PROFILE" --wait --output-format json > "$stage/notary.json"
    [[ "$(plutil -extract status raw -o - "$stage/notary.json")" == Accepted ]] || {
        echo "Apple did not accept the package. See $stage/notary.json" >&2; exit 1;
    }
    xcrun stapler staple "$stage/Commute.pkg"
    xcrun stapler validate "$stage/Commute.pkg"
    spctl --assess --type install --verbose=2 "$stage/Commute.pkg"
fi
pkgutil --expand-full "$stage/Commute.pkg" "$stage/expanded"
packaged="$stage/expanded/Payload/Applications/Commute.app"
codesign --verify --strict "$packaged"
icon="$(plutil -extract CFBundleIconFile raw -o - "$packaged/Contents/Info.plist")"
cmp build/Commute.icns "$packaged/Contents/Resources/$icon"
cmp Resources/EveningStarTemplate.svg "$packaged/Contents/Resources/EveningStarTemplate.svg"
(cd "$stage/expanded/Scripts" && shasum -a 256 -c checksums && ./commute --test)
for file in "$stage/expanded/Scripts/"{preinstall,postinstall,install.sh,start-menu.sh}; do bash -n "$file"; done
mv -f "$stage/Commute.pkg" "$pkg"
(cd build/dist && shasum -a 256 "$(basename "$pkg")" > "$(basename "$pkg").sha256")
echo "$pkg"
