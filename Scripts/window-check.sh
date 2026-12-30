#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mode="$1"
./Scripts/build.sh --debug
dir="$PWD/.build/qa"
app="$dir/Spool.app"
# Exercise the same executable-memory restrictions as a provisioned Mac build.
codesign --force --sign - --options runtime --timestamp=none "$app"
codesign --verify --strict "$app"
if [[ "$mode" == "airplay" ]]; then
    dir="$dir/airplay"
    mkdir -p "$dir"
fi
if [[ "$mode" == "all" || "$mode" == "play" ]] && [[ ! -s "$dir/trailer.mp4" ]]; then
    curl -fsSL --max-time 90 https://media.w3.org/2010/05/bunny/trailer.mp4 -o "$dir/trailer.mp4"
fi
if [[ "$mode" == "all" || "$mode" == "multitrack" ]] && [[ ! -s "$dir/multitrack.mkv" ]]; then
    curl -fsSL --max-time 90 https://raw.githubusercontent.com/ietf-wg-cellar/matroska-test-files/master/test_files/test5.mkv -o "$dir/multitrack.mkv"
fi
rm -f "$dir/$mode.result"
SPOOL_WINDOW_CHECK="$dir" SPOOL_CHECK_MODE="$mode" "$app/Contents/MacOS/Spool"
if [[ "$mode" != "interactive" ]]; then
    cat "$dir/$mode.result"
    grep -q '^PASS$' "$dir/$mode.result"
fi
