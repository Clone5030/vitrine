#!/bin/sh
# build.sh [lyrics|locks|held|video|steps]: builds main.m against LyricsPiP.m as a Mac Catalyst binary and runs that part, or
# all, side by side. No simulator, window or sound. SRC=<path> takes another checkout's tweak/Sources, to see a check fail before its fix.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=${SRC:-$(cd "$HERE/../../../tweak/Sources" && pwd)}
SDK=$(xcrun --sdk macosx --show-sdk-path)
mkdir -p "$HERE/build"
# The system's window and SpringBoard's lock state are main.m's own, by these names.
xcrun -sdk macosx clang -target arm64-apple-ios17.0-macabi -isysroot "$SDK" -iframework "$SDK/System/iOSSupport/System/Library/Frameworks" \
    -fobjc-arc -g -O2 -Wall -Wno-deprecated-declarations -I"$SRC" \
    -DAVPictureInPictureController=HarnessPiP -Dnotify_get_state=harness_get_state -Dnotify_register_dispatch=harness_register_dispatch \
    "$HERE/main.m" "$SRC/Shared/LyricsPiP/LyricsPiP.m" "$SRC/Shared/Player/PlayerVoice.m" "$SRC/Shared/LyricsPiP/SGLyricsPiPFrame.m" "$SRC/Shared/LockScreenLyrics/SGLyricsClip.m" \
    "$SRC/Shared/Lyrics/KaraokeTiming.m" "$SRC/Shared/Lyrics/KaraokeLines.m" "$SRC/Shared/Lyrics/Romanise.m" "$SRC/Core/SGPrefs.m" "$SRC/Core/SGLog.m" \
    -framework UIKit -framework Foundation -framework AVFoundation -framework AVKit -framework CoreMedia -framework CoreVideo -framework CoreImage \
    -framework CoreText -framework CoreGraphics -framework QuartzCore -framework MediaPlayer -framework Accelerate -framework NaturalLanguage \
    -o "$HERE/build/logic"
if [ $# -gt 0 ]; then "$HERE/build/logic" "$@"; exit; fi
rm -f "$HERE/build"/*.out "$HERE/build/failed"
for part in lyrics locks held video steps; do
    ("$HERE/build/logic" $part > "$HERE/build/$part.out" 2>&1 || touch "$HERE/build/failed") &
done
wait
cat "$HERE/build"/*.out
[ ! -e "$HERE/build/failed" ]
