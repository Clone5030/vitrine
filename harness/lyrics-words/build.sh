#!/bin/sh
# build.sh: builds check.m against this checkout's word filling (LyricsWords.m) as a Mac Catalyst binary and runs
# it, so no simulator and no network is needed.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$HERE/../../tweak/Sources" && pwd)
mkdir -p "$HERE/build"
xcrun -sdk macosx clang -target arm64-apple-ios17.0-macabi -isysroot "$(xcrun --sdk macosx --show-sdk-path)" -iframework "$(xcrun --sdk macosx --show-sdk-path)/System/iOSSupport/System/Library/Frameworks" -fobjc-arc -g -Wall -I"$SRC" -DSG_VERSION=\"0.0.0\" \
    "$HERE/check.m" "$SRC/Shared/LyricsSources/LyricsWordMatch.m" "$SRC/Shared/Lyrics/KaraokeTiming.m" \
    -framework UIKit -framework Foundation -framework NaturalLanguage -o "$HERE/build/lyrics-words-check"
"$HERE/build/lyrics-words-check" "$@"
