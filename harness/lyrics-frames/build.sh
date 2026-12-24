#!/bin/sh
# build.sh: builds check.m against this checkout's KaraokeLines.m as a Mac Catalyst binary and runs it, so no simulator
# is needed. KARAOKE_LINES=/path/KaraokeLines.m checks and times another version of that file.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$HERE/../../tweak/Sources" && pwd)
SDK=$(xcrun --sdk macosx --show-sdk-path)
mkdir -p "$HERE/build"
xcrun -sdk macosx clang -target arm64-apple-ios17.0-macabi -isysroot "$SDK" -iframework "$SDK/System/iOSSupport/System/Library/Frameworks" -fobjc-arc -g -O2 -Wall \
    -I"$SRC" -I"$SRC/Shared/Lyrics" "$HERE/check.m" "${KARAOKE_LINES:-$SRC/Shared/Lyrics/KaraokeLines.m}" "$SRC/Shared/Lyrics/Furigana.m" "$SRC/Shared/Lyrics/KaraokeTiming.m" "$SRC/Shared/Lyrics/Romanise.m" \
    -framework UIKit -framework CoreGraphics -framework QuartzCore -framework Metal -framework NaturalLanguage -framework Foundation -o "$HERE/build/lyrics-frames-check"
"$HERE/build/lyrics-frames-check" "$HERE/build"
