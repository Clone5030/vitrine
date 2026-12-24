#!/bin/sh
# build.sh: builds check.m against this checkout's KaraokeLines.m and LyricsLook.m as a Mac Catalyst binary and runs it,
# so no simulator is needed.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$HERE/../../tweak/Sources" && pwd)
SDK=$(xcrun --sdk macosx --show-sdk-path)
mkdir -p "$HERE/build"
xcrun -sdk macosx clang -target arm64-apple-ios17.0-macabi -isysroot "$SDK" -iframework "$SDK/System/iOSSupport/System/Library/Frameworks" -fobjc-arc -g -Wall \
    -Wno-deprecated-declarations -I"$SRC" -I"$SRC/Redesigned/Lyrics" "$HERE/check.m" "$SRC/Redesigned/Lyrics/LyricsLook.m" "$SRC/Redesigned/Lyrics/LyricsText.m" "$SRC/Core/SGPrefs.m" \
    "$SRC/Shared/Lyrics/KaraokeLines.m" "$SRC/Shared/Lyrics/KaraokeTiming.m" "$SRC/Shared/Lyrics/Romanise.m" \
    -framework UIKit -framework CoreGraphics -framework QuartzCore -framework NaturalLanguage -framework Foundation -o "$HERE/build/lyrics-rows-check"
"$HERE/build/lyrics-rows-check"
