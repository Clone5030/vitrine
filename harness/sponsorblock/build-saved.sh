#!/usr/bin/env bash
# The segments kept on disk (saved.m), as a Mac Catalyst binary against mock.py on 127.0.0.1: a process for each launch of
# Spotify, and a server that has segments, cannot be reached, and has none for the episode any more. The home is the
# check's own, so nothing is written to the Mac's caches.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
SRC=../../tweak/Sources
SDK=$(xcrun --sdk macosx --show-sdk-path)
xcrun -sdk macosx clang -target arm64-apple-ios17.0-macabi -isysroot "$SDK" -iframework "$SDK/System/iOSSupport/System/Library/Frameworks" \
    -fobjc-arc -g -Wall -Werror -DSG_VERSION=\"harness\" -I"$SRC" saved.m "$SRC/Shared/SponsorBlock/SGSponsorBlockAPI.m" \
    "$SRC/Shared/AnimatedArtwork/SGCatalogStore.m" "$SRC/Core/SGFolderLimit.m" -framework UIKit -framework Foundation -o build/saved
rm -rf build/home
mkdir -p build/home
mock= port=0
stop() { if [ -n "$mock" ]; then kill "$mock"; wait "$mock" 2> /dev/null || true; mock=; fi; }
trap stop EXIT
start() {
    stop
    rm -f build/port-saved
    python3 mock.py "$port" "$@" > build/port-saved 2> build/mock-saved.log &
    mock=$!
    for _ in $(seq 50); do [ -s build/port-saved ] && break; sleep 0.1; done
    port=$(cat build/port-saved)
}
saved() { CFFIXED_USER_HOME="$PWD/build/home" ./build/saved "http://127.0.0.1:$port" "$1"; }
start --episode ep
saved online
stop
saved offline
saved old
start --episode ep
saved online
saved damaged
saved online
start
saved gone
stop
saved nothing
echo "sponsorblock saved: all checks passed"
