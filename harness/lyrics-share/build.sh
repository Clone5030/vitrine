#!/bin/sh
# build.sh: builds check.m against this checkout's Share Lyrics as a Mac Catalyst binary and runs it, so no simulator is
# needed. The pictures it makes, of lines made up for it, are in build/ to look at.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$HERE/../../tweak/Sources" && pwd)
SDK=$(xcrun --sdk macosx --show-sdk-path)
mkdir -p "$HERE/build"
xcrun -sdk macosx clang -target arm64-apple-ios17.0-macabi -isysroot "$SDK" -iframework "$SDK/System/iOSSupport/System/Library/Frameworks" -fobjc-arc -g -Wall \
    -Wno-deprecated-declarations -I"$SRC" "$HERE/check.m" "$HERE/../app-stubs.m" "$SRC/Redesigned/Lyrics/LyricsShare.m" \
    "$SRC/Shared/Lyrics/KaraokeLines.m" "$SRC/Shared/Lyrics/KaraokeTiming.m" "$SRC/Shared/Lyrics/KaraokeBody.m" "$SRC/Shared/Lyrics/Romanise.m" "$SRC/Shared/AdBlock/Protobuf.m" \
    -framework UIKit -framework CoreGraphics -framework QuartzCore -framework CoreText -framework NaturalLanguage -framework Foundation -o "$HERE/build/lyrics-share-check"
"$HERE/build/lyrics-share-check" "$HERE/build"
