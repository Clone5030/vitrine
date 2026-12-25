#!/bin/sh
# Builds the check of Shared/Player/BarAtLaunch.x for the Mac, as a Mac Catalyst tool, with the player's state read by
# the real Shared/Player/PlayerState.x and mocks of Spotify's main screen and player, and runs it once for each launch: what is once in a launch is static in the file.
set -e
# SRC may point at another checkout of tweak/Sources.
SRC=${SRC:-$(cd "$(dirname "$0")/../../tweak/Sources" && pwd)}
OUT=${OUT:-$(dirname "$0")/build}
rm -rf "$OUT"; mkdir -p "$OUT/gen"
for f in PlayerState BarAtLaunch; do
    "$THEOS/bin/logos.pl" -c generator=internal "$SRC/Shared/Player/$f.x" > "$OUT/gen/$f.m"
done
SDK=$(xcrun --sdk macosx --show-sdk-path)
xcrun clang -target arm64-apple-ios18.0-macabi -isysroot "$SDK" -iframework "$SDK/System/iOSSupport/System/Library/Frameworks" \
    -fobjc-arc -g -O0 -Wall -I"$SRC" -I"$SRC/Shared/Player" "$(dirname "$0")/main.m" "$OUT/gen/PlayerState.m" "$SRC/Shared/Player/PlayerVoice.m" "$OUT/gen/BarAtLaunch.m" \
    -framework UIKit -framework QuartzCore -o "$OUT/bar-at-launch"
failed=0
for launch in song-first screen-first details-late nothing-played spotify-first already-shown later; do
    "$OUT/bar-at-launch" $launch || failed=1
done
exit $failed
