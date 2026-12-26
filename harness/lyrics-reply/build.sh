#!/bin/sh
# build.sh: builds check.m against this checkout's LyricsHook.x and the walk behind it as a Mac Catalyst binary and
# runs it, so no simulator, no Spotify and no network is needed.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$HERE/../../tweak/Sources" && pwd)
LS="$SRC/Shared/LyricsSources"
SDK=$(xcrun --sdk macosx --show-sdk-path)
mkdir -p "$HERE/build/gen"
"${THEOS:?Set THEOS}/bin/logos.pl" -c generator=internal "$LS/LyricsHook.x" > "$HERE/build/gen/LyricsHook.m"
xcrun -sdk macosx clang -target arm64-apple-ios17.0-macabi -isysroot "$SDK" -iframework "$SDK/System/iOSSupport/System/Library/Frameworks" -fobjc-arc -g -Wall -I"$SRC" -I"$LS" -DSG_VERSION=\"0.0.0\" \
    "$HERE/check.m" "$HERE/build/gen/LyricsHook.m" "$LS/LyricsSources.m" "$LS/LyricsPick.m" "$LS/LyricsWords.m" "$LS/LyricsWordMatch.m" "$LS/LyricsCredits.m" "$LS/SongMatch.m" "$SRC/Shared/Lyrics/Romanise.m" "$SRC/Shared/Lyrics/KaraokeTiming.m" "$SRC/Shared/Lyrics/KaraokeBody.m" "$SRC/Shared/AdBlock/Protobuf.m" "$SRC/Core/SGPrefs.m" "$SRC/Core/SGLRU.m" "$SRC/Core/SGLog.m" \
    -framework UIKit -framework Foundation -framework CoreGraphics -framework NaturalLanguage -framework QuartzCore -o "$HERE/build/lyrics-reply-check"
"$HERE/build/lyrics-reply-check" "$@"
