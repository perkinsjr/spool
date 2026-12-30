#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -n "${SPOOL_PROVISIONING_PROFILE:-}" ]]; then
  echo "Development profiles are private. Unset SPOOL_PROVISIONING_PROFILE before packaging." >&2
  exit 1
fi
if [[ $# -eq 0 ]]; then
  ./Scripts/build.sh
  app=dist/Spool.app
  echo "Local ad hoc build. For public distribution, use --notarized-app." >&2
elif [[ $# -eq 2 && "$1" == --notarized-app ]]; then
  app="$2"
  if [[ "$(basename "$app")" != Spool.app || ! -d "$app" || -e "$app/Contents/embedded.provisionprofile" ]]; then
    echo "Expected a public Spool.app without a development profile." >&2
    exit 1
  fi
  for field in CFBundleIdentifier CFBundleShortVersionString CFBundleVersion; do
    expected="$(plutil -extract "$field" raw -o - Resources/Info.plist)"
    actual="$(plutil -extract "$field" raw -o - "$app/Contents/Info.plist")"
    if [[ "$expected" != "$actual" ]]; then
      echo "$field does not match the release." >&2
      exit 1
    fi
  done
  if [[ "$(lipo -archs "$app/Contents/MacOS/Spool")" != arm64 ]]; then
    echo "Expected the Apple silicon release." >&2
    exit 1
  fi
  codesign --verify --strict --deep "$app"
  xcrun stapler validate "$app"
  mkdir -p .build dist
else
  echo "Usage: $0 [--notarized-app /path/to/Spool.app]" >&2
  exit 2
fi
stage="$(mktemp -d "$PWD/.build/package-XXXXXX")"
trap 'rm -rf "$stage"' EXIT

ditto -c -k --norsrc --noextattr --noacl --keepParent "$app" "$stage/Spool-macOS-arm64.zip"
ditto -x -k "$stage/Spool-macOS-arm64.zip" "$stage/unpacked"
codesign --verify --deep --strict --verbose=2 "$stage/unpacked/Spool.app"
cmp "$app/Contents/MacOS/Spool" "$stage/unpacked/Spool.app/Contents/MacOS/Spool"
if [[ $# -eq 2 ]]; then
  # Check the actual distribution after a round trip through the ZIP.
  xcrun stapler validate "$stage/unpacked/Spool.app"
  syspolicy_check distribution "$stage/unpacked/Spool.app"
  spctl --assess --type execute --verbose=4 "$stage/unpacked/Spool.app"
fi

mkdir "$stage/Spool"
cp -R Package.swift Package.resolved README.md LICENSE .gitignore docs Resources Scripts Sources Tests "$stage/Spool/"
# Keep the cross-platform links in the README usable from the Mac source archive.
mkdir -p "$stage/Spool/Windows/Spool/Notices"
cp Windows/README.md "$stage/Spool/Windows/"
cp Windows/Spool/Notices/Acknowledgements.txt "$stage/Spool/Windows/Spool/Notices/"
(
    cd "$stage"
    COPYFILE_DISABLE=1 /usr/bin/zip -qr Spool-source.zip Spool -x '*/.DS_Store' '*.p8' '*.p12' '*.pfx' '*.provisionprofile' '*.mobileprovision' '*/.env*' '*/Library.json' '*/TorBox.bin' '*/AppLock'
    /usr/bin/unzip -tq Spool-source.zip
)
mv "$stage/Spool-source.zip" "$stage/Spool-macOS-arm64.zip" dist/
(
    cd dist
    shasum -a 256 Spool-macOS-arm64.zip Spool-source.zip > SHA256SUMS
    shasum -a 256 -c SHA256SUMS
)
