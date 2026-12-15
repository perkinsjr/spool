#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -n "${SPOOL_PROVISIONING_PROFILE:-}" ]]; then
  echo "Development profiles are private. Unset SPOOL_PROVISIONING_PROFILE before packaging." >&2
  exit 1
fi
./Scripts/build.sh
stage="$(mktemp -d "$PWD/.build/package-XXXXXX")"
trap 'rm -rf "$stage"' EXIT

ditto -c -k --norsrc --noextattr --noacl --keepParent dist/Spool.app "$stage/Spool-macOS-arm64.zip"
ditto -x -k "$stage/Spool-macOS-arm64.zip" "$stage/unpacked"
codesign --verify --deep --strict --verbose=2 "$stage/unpacked/Spool.app"
cmp dist/Spool.app/Contents/MacOS/Spool "$stage/unpacked/Spool.app/Contents/MacOS/Spool"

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
