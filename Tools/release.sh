#!/bin/bash
# Build on the signing Mac. Credentials and the private update key stay local.
set -euo pipefail
cd "$(dirname "$0")/.."
version="$(plutil -extract CFBundleShortVersionString raw -o - App/Info.plist)"
tag="v$version"
repo=adarshchbs/Commute
pkg="build/dist/Commute-$version-arm64.pkg"
[[ "$(git remote get-url origin)" == "https://github.com/$repo.git" ]]
[[ -z "$(git status --porcelain)" ]] || { echo "Commit the release files first." >&2; exit 1; }
head="$(git rev-parse HEAD)"
[[ "$(git ls-remote origin refs/heads/main | cut -f1)" == "$head" ]]
[[ -f "docs/$tag.md" ]]
if [[ "${1:-}" == "--publish" ]]; then
    : "${APP_IDENTITY:?Missing Developer ID Application}" "${INSTALLER_IDENTITY:?Missing Developer ID Installer}"
    export NOTARY_PROFILE="${NOTARY_PROFILE:-Commute}"
    gh run list -R "$repo" --workflow macos.yml --branch main --commit "$head" --json conclusion --jq '.[0].conclusion' | grep -qx success
elif [[ "${1:-}" != "--prepare" ]]; then
    echo "Usage: Tools/release.sh --prepare | --publish" >&2; exit 1
fi
./Packaging/build-package.sh
./Tools/test-install.sh
swiftc -swift-version 6 Tools/Sign.swift -o build/sign
build/sign "$version" "$pkg"
build/Tests --package "$pkg" "$version"
if [[ "$1" == "--publish" ]]; then
    [[ "$head" == "$(git rev-parse HEAD)" && -z "$(git status --porcelain)" ]]
    gh release create "$tag" -R "$repo" --target "$head" --title "Commute $version" --prerelease --draft \
        --notes-file "docs/$tag.md" "$pkg" "$pkg.sha256" "$pkg.sig"
    gh release edit "$tag" -R "$repo" --draft=false
fi
