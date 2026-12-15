#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
: "${SPOOL_PROVISIONING_PROFILE:?Set SPOOL_PROVISIONING_PROFILE to a macOS development profile.}"
mkdir -p .build
stage="$(mktemp -d "$PWD/.build/keychain-test-XXXXXX")"
trap 'rm -rf "$stage"' EXIT
app="$stage/Spool.app"
mkdir -p "$app/Contents/MacOS"
cp Resources/Info.plist "$app/Contents/"
swiftc -swift-version 6 Sources/Spool/Core/Media.swift Sources/Spool/Services/Keychain.swift \
    Sources/Spool/Core/AppLock.swift Scripts/KeychainCheck.swift -o "$app/Contents/MacOS/Spool"
python3 Scripts/sign-mac.py "$app" "$SPOOL_PROVISIONING_PROFILE"
codesign --verify --strict "$app"
"$app/Contents/MacOS/Spool" "$stage"
