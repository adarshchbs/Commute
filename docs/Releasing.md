# Release process

Build on an Apple silicon Mac with Swift 6. The hosted macOS jobs validate the app and package without receiving the signing keys. The release script runs locally so private keys stay on the signing Mac.

1. Increment both version fields in `App/Info.plist`. Use a three-part version and a monotonically increasing build number. Add `docs/vVERSION.md`, update the screenshots with `./Tools/screenshots.sh`, and push to main.
2. Run `./Tools/release.sh --prepare` on the signing Mac for a local package, checksum, signature and tests. This mode does not publish.
3. Install the Developer ID Application and Developer ID Installer identities in Keychain. Save a notarytool profile using `xcrun notarytool store-credentials Commute`. The certificate identity is public on signed packages.
4. Export APP_IDENTITY and INSTALLER_IDENTITY with the matching Developer ID names or hashes. Run `./Tools/release.sh --publish` after the macOS workflow passes. This builds, signs, submits to Apple, staples and verifies the ticket, checks the package and its detached signature, and publishes a GitHub prerelease. A failed signing or notarization step blocks publication.

## Update trust

The menu verifies an Ed25519 signature over the UTF-8 prefix `Commute VERSION` followed by a newline and the package bytes. The private update key stays at `~/Library/Application Support/CommuteRelease/update.key` on the original signing Mac. Back it up securely. Only `Resources/update.pub` is public. Do not replace that key for an existing channel or installed clients will reject updates.

Independent forks must change the repository URLs and identifiers and generate their own keys before shipping a first version. Compile `Tools/Sign.swift` with Swift 6 and run it with `generate` in a fresh checkout without an existing public key. Keep credentials and signing files out of source control.

## Local development signing

Run `./Tools/build-local.sh /path/to/reference.app` with an installed app signed by your Apple Development identity. The script matches its public certificate to an existing Keychain identity, builds Commute and checks that both local executables use the same certificate. No certificate, private key or fingerprint goes into source control. This build is for local use only. The separate publication command rebuilds with Developer ID credentials.
