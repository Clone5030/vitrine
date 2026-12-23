#!/bin/sh
# build.sh: builds main.m against KaraokeSource.x and the two lock screen readers of its lines, through Logos as the
# tweak builds them, as a Mac Catalyst binary, and runs it once for each reader. No simulator, sound or network.
# SRC=<path> takes another checkout's tweak/Sources, to see a check fail before its fix.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=${SRC:-$(cd "$HERE/../../tweak/Sources" && pwd)}
OUT="$HERE/build"
rm -rf "$OUT"; mkdir -p "$OUT/gen" "$OUT/home"

for f in Lyrics/KaraokeSource LockScreenLyrics/LockScreenLyrics LockScreenLyrics/LyricsArtwork; do
    "$THEOS/bin/logos.pl" -c generator=internal "$SRC/Shared/$f.x" > "$OUT/gen/$(basename "$f").m"
done

# main.m first: its constructor puts its settings and the system's setter in place before the %ctors run.
SDK=$(xcrun --sdk macosx --show-sdk-path)
xcrun clang -target arm64-apple-ios18.0-macabi -isysroot "$SDK" -iframework "$SDK/System/iOSSupport/System/Library/Frameworks" \
    -fobjc-arc -g -O1 -Wall -I"$SRC" -I"$SRC/Shared/Lyrics" -I"$SRC/Shared/LockScreenLyrics" \
    "$HERE/main.m" "$OUT"/gen/*.m "$SRC/Shared/LockScreenLyrics/SGLyricsClip.m" \
    "$SRC/Shared/Lyrics/LyricsDelay.m" "$SRC/Shared/Lyrics/KaraokeTiming.m" "$SRC/Shared/Lyrics/KaraokeBody.m" "$SRC/Shared/Lyrics/Romanise.m" "$SRC/Shared/AdBlock/Protobuf.m" \
    "$SRC/Core/SGPrefs.m" "$SRC/Core/SGLog.m" "$SRC/Core/SGLRU.m" \
    -framework UIKit -framework MediaPlayer -framework AVFoundation -framework CoreMedia -framework CoreVideo -framework CoreImage \
    -framework CoreText -framework CoreGraphics -framework QuartzCore -framework NaturalLanguage -framework Accelerate \
    -o "$OUT/lyrics-request"

# A home of its own: LyricsArtwork.x empties its folder in the caches.
status=0
for reader in line artwork inside; do
    CFFIXED_USER_HOME="$OUT/home" READER=$reader "$OUT/lyrics-request" 2>"$OUT/$reader.log" || status=1
done
exit $status
