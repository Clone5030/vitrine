#!/bin/sh
# Builds the lock screen's moving artwork check for the Mac, as a Mac Catalyst tool: LockScreenMotion.x and
# NowPlayingExtras.x through Logos as the tweak builds them, SGMotionFollower.m and main.m, and runs it.
set -e
# SRC may point at another checkout of tweak/Sources (an older commit, to see a bug before its fix).
SRC=${SRC:-$(cd "$(dirname "$0")/../../tweak/Sources" && pwd)}
OUT=${OUT:-$(dirname "$0")/build}
rm -rf "$OUT"; mkdir -p "$OUT/gen"

for f in Shared/Player/NowPlayingExtras.x Shared/AnimatedArtwork/LockScreenMotion.x; do
    "$THEOS/bin/logos.pl" -c generator=internal "$SRC/$f" > "$OUT/gen/$(basename "$f" .x).m"
done

# main.m first, so its constructor replaces the system's setter before the hook wraps it.
SDK=$(xcrun --sdk macosx --show-sdk-path)
xcrun clang -target arm64-apple-ios26.0-macabi -isysroot "$SDK" -iframework "$SDK/System/iOSSupport/System/Library/Frameworks" \
    -fobjc-arc -g -O0 -Wall -I"$SRC" -I"$SRC/Shared/AnimatedArtwork" \
    "$(dirname "$0")/main.m" "$OUT/gen/NowPlayingExtras.m" "$OUT/gen/LockScreenMotion.m" \
    "$SRC/Shared/AnimatedArtwork/SGMotionFollower.m" \
    -framework UIKit -framework CoreGraphics -framework MediaPlayer -o "$OUT/lock-motion"
"$OUT/lock-motion"
