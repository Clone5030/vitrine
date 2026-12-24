#!/bin/sh
# build.sh: builds check.m against the timing of the player's lyrics line (LyricLineTiming.m) as a Mac Catalyst binary
# and runs it, so no simulator is needed.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$HERE/../../tweak/Sources" && pwd)
SDK=$(xcrun --sdk macosx --show-sdk-path)
mkdir -p "$HERE/build"
xcrun -sdk macosx clang -target arm64-apple-ios17.0-macabi -isysroot "$SDK" -iframework "$SDK/System/iOSSupport/System/Library/Frameworks" -fobjc-arc -g -Wall \
    -I"$SRC" -I"$SRC/Redesigned/Player" "$HERE/check.m" "$SRC/Redesigned/Player/LyricLineTiming.m" "$SRC/Shared/Lyrics/KaraokeTiming.m" \
    -framework UIKit -framework CoreGraphics -framework Foundation -o "$HERE/build/lyric-line-check"
"$HERE/build/lyric-line-check"
# The row drawn at chosen moments (picture.m takes SGRLyricLine.m in); the picture is build/line.png.
xcrun -sdk macosx clang -target arm64-apple-ios17.0-macabi -isysroot "$SDK" -iframework "$SDK/System/iOSSupport/System/Library/Frameworks" -fobjc-arc -g -Wall -Wno-deprecated-declarations \
    -I"$SRC" -I"$SRC/Redesigned/Player" "$HERE/picture.m" "$SRC/Redesigned/Player/LyricLineTiming.m" "$SRC/Shared/Lyrics/KaraokeTiming.m" \
    "$SRC/Shared/Lyrics/KaraokeLines.m" "$SRC/Shared/Lyrics/Furigana.m" "$SRC/Shared/Lyrics/Romanise.m" "$SRC/Core/SGViewTree.m" \
    -framework UIKit -framework CoreGraphics -framework QuartzCore -framework Metal -framework NaturalLanguage -framework Foundation -o "$HERE/build/picture"
"$HERE/build/picture" "$HERE/build"
