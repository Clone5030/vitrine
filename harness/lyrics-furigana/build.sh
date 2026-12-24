#!/bin/sh
# build.sh: builds check.m against this checkout's furigana (Furigana.m) and the lines it is drawn on (KaraokeLines.m) as
# a Mac Catalyst binary and runs it, so no simulator is needed. The picture it makes is build/furigana.png.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$HERE/../../tweak/Sources" && pwd)
SDK=$(xcrun --sdk macosx --show-sdk-path)
mkdir -p "$HERE/build"
xcrun -sdk macosx clang -target arm64-apple-ios17.0-macabi -isysroot "$SDK" -iframework "$SDK/System/iOSSupport/System/Library/Frameworks" -fobjc-arc -g -Wall \
    -I"$SRC" "$HERE/check.m" "$SRC/Shared/Lyrics/Furigana.m" "$SRC/Shared/Lyrics/KaraokeLines.m" "$SRC/Shared/Lyrics/KaraokeTiming.m" "$SRC/Shared/Lyrics/Romanise.m" \
    -framework UIKit -framework CoreGraphics -framework QuartzCore -framework NaturalLanguage -framework Foundation -o "$HERE/build/lyrics-furigana-check"
"$HERE/build/lyrics-furigana-check" "$HERE/build"
