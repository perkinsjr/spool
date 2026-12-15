#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
config=release
if [[ "$#" -gt 0 && "$1" == "--debug" ]]; then config=debug; fi
swift build --disable-keychain -c "$config"
products="$(swift build --disable-keychain -c "$config" --show-bin-path)"
app="$PWD/dist/Spool.app"
if [[ "$config" == "debug" ]]; then app="$PWD/.build/qa/Spool.app"; fi
if [[ -n "${SPOOL_PROVISIONING_PROFILE:-}" ]]; then
  app="$PWD/.build/development/$config/Spool.app"
fi
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
if [[ ! -e .build/Spool.icns || Scripts/Icon.swift -nt .build/Spool.icns || Sources/Spool/Views/BrandPaths.swift -nt .build/Spool.icns ]]; then
  swiftc Scripts/Icon.swift Sources/Spool/Views/BrandPaths.swift -o .build/IconGenerator
  .build/IconGenerator .build/Spool.iconset
  iconutil -c icns .build/Spool.iconset -o .build/Spool.icns
fi
cp Resources/Info.plist "$app/Contents/Info.plist"
cp .build/Spool.icns Resources/Acknowledgements.txt "$app/Contents/Resources/"
install -m 644 LICENSE "$app/Contents/Resources/Spool-MIT.txt"
install -m 644 .build/checkouts/MPVKit/LICENSE "$app/Contents/Resources/LGPL-3.0.txt"
cp Resources/GPL-3.0.txt "$app/Contents/Resources/"
install -m 755 "$products/Spool" "$app/Contents/MacOS/Spool"
if [[ "$config" == "debug" ]]; then
  /usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier app.spool.mac.debug' "$app/Contents/Info.plist"
else
  # Keep local source paths from debug symbols out of the distributed executable.
  xcrun strip -S "$app/Contents/MacOS/Spool"
fi
plutil -lint "$app/Contents/Info.plist"
if [[ -n "${SPOOL_PROVISIONING_PROFILE:-}" ]]; then
  python3 Scripts/sign-mac.py "$app" "$SPOOL_PROVISIONING_PROFILE"
else
  rm -f "$app/Contents/embedded.provisionprofile"
  codesign --force --sign - --timestamp=none "$app"
fi
codesign --verify --deep --strict --verbose=2 "$app"
echo "$app"
