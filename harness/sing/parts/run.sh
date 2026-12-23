#!/bin/sh
# Builds main.m against this checkout's SingParts.m as a Mac Catalyst binary and runs it: no simulator, no model.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$HERE/../../../tweak/Sources" && pwd)
SDK=$(xcrun --sdk macosx --show-sdk-path)
mkdir -p "$HERE/build"
xcrun -sdk macosx clang -target arm64-apple-ios17.0-macabi -isysroot "$SDK" -iframework "$SDK/System/iOSSupport/System/Library/Frameworks" -fobjc-arc -g -Wall -Werror -I"$SRC" \
    "$HERE/main.m" "$SRC/Shared/Sing/SingParts.m" "$SRC/Shared/LyricsSources/SGTTML.m" "$SRC/Shared/Lyrics/KaraokeTiming.m" "$SRC/Shared/Lyrics/KaraokeBody.m" "$SRC/Shared/AdBlock/Protobuf.m" \
    -framework UIKit -framework Foundation -o "$HERE/build/parts"
"$HERE/build/parts" "$HERE/../../lyrics/fixtures/duet.ttml"
