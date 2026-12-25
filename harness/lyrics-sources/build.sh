#!/bin/sh
# build.sh: builds check.m against this checkout's lyrics sources and word splitting as a Mac Catalyst
# binary and runs it, so no simulator is needed. Arguments go to the check (saved replies to read).
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$HERE/../../tweak/Sources" && pwd)
LS="$SRC/Shared/LyricsSources"
mkdir -p "$HERE/build"
xcrun -sdk macosx clang -target arm64-apple-ios17.0-macabi -isysroot "$(xcrun --sdk macosx --show-sdk-path)" -iframework "$(xcrun --sdk macosx --show-sdk-path)/System/iOSSupport/System/Library/Frameworks" -fobjc-arc -g -Wall -I"$SRC" -DFIXTURES="\"$HERE/../lyrics/fixtures/\"" -DSG_DRIVER=1 -DSG_VERSION=\"0.0.0\" \
    "$HERE/check.m" "$LS/AMLL.m" "$LS/SGTTML.m" "$LS/KuGou.m" "$LS/PetitLyrics.m" "$LS/QQMusic.m" "$LS/NetEase.m" "$LS/BiniLyrics.m" "$LS/Unison.m" "$LS/Musixmatch.m" "$SRC/Core/SGLRU.m" "$LS/LrcLib.m" "$LS/Lyricsfile.m" "$LS/SongMatch.m" "$LS/LyricsCredits.m" "$LS/../Lyrics/Romanise.m" "$LS/LyricsWordMatch.m" "$SRC/Shared/Lyrics/KaraokeTiming.m" "$SRC/Shared/Lyrics/LyricsChorus.m" "$SRC/Shared/Lyrics/KaraokeBody.m" "$SRC/Shared/AdBlock/Protobuf.m" \
    -framework UIKit -framework Foundation -framework NaturalLanguage -lz -o "$HERE/build/lyrics-sources-check"
"$HERE/build/lyrics-sources-check" "$@"
