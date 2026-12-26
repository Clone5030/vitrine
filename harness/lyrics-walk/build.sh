#!/bin/sh
# build.sh: builds check.m against this checkout's walk and pick (LyricsSources.m, LyricsPick.m) as a Mac
# Catalyst binary and runs it, so no simulator and no network is needed. SGLyricsSecond shortens the walk's waits.
# settings.m is a second one, for the Lyrics page's row of the joined sources.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$HERE/../../tweak/Sources" && pwd)
LS="$SRC/Shared/LyricsSources"
mkdir -p "$HERE/build"
xcrun -sdk macosx clang -target arm64-apple-ios17.0-macabi -isysroot "$(xcrun --sdk macosx --show-sdk-path)" -iframework "$(xcrun --sdk macosx --show-sdk-path)/System/iOSSupport/System/Library/Frameworks" -fobjc-arc -g -Wall -I"$SRC" -DSG_VERSION=\"0.0.0\" -DSGLyricsSecond=0.1 \
    "$HERE/check.m" "$LS/LyricsSources.m" "$LS/LyricsPick.m" "$LS/LyricsCache.m" "$LS/LyricsWords.m" "$LS/LyricsWordMatch.m" "$LS/LyricsCredits.m" "$LS/SongMatch.m" "$SRC/Shared/Lyrics/Romanise.m" "$SRC/Shared/Lyrics/KaraokeTiming.m" "$SRC/Shared/Lyrics/KaraokeBody.m" "$SRC/Shared/AdBlock/Protobuf.m" "$SRC/Core/SGPrefs.m" "$SRC/Core/SGLRU.m" \
    -framework UIKit -framework Foundation -framework CoreGraphics -framework NaturalLanguage -framework QuartzCore -o "$HERE/build/lyrics-walk-check"
"$HERE/build/lyrics-walk-check" "$@"
xcrun -sdk macosx clang -target arm64-apple-ios17.0-macabi -isysroot "$(xcrun --sdk macosx --show-sdk-path)" -iframework "$(xcrun --sdk macosx --show-sdk-path)/System/iOSSupport/System/Library/Frameworks" -fobjc-arc -g -Wall -I"$SRC" \
    "$HERE/settings.m" "$SRC/Shared/Lyrics/LyricsSettings.m" -framework UIKit -framework Foundation -framework CoreGraphics -o "$HERE/build/lyrics-settings-check"
"$HERE/build/lyrics-settings-check"
