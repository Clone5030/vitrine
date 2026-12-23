#!/bin/sh
# build.sh: builds main.m against this checkout's SGLyricsPiPFrame.m as a Mac Catalyst binary and runs it, so no
# simulator is needed. With a cover image as its argument, the pictures are drawn over that one. Nothing here opens a
# window: the pictures go to build/.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$HERE/../../tweak/Sources" && pwd)
SDK=$(xcrun --sdk macosx --show-sdk-path)
mkdir -p "$HERE/build"
xcrun -sdk macosx clang -target arm64-apple-ios17.0-macabi -isysroot "$SDK" -iframework "$SDK/System/iOSSupport/System/Library/Frameworks" \
    -fobjc-arc -g -O2 -Wall -Werror -I"$SRC" "$HERE/main.m" "$SRC/Shared/LyricsPiP/SGLyricsPiPFrame.m" "$SRC/Shared/LockScreenLyrics/SGLyricsClip.m" \
    "$SRC/Shared/Lyrics/KaraokeTiming.m" "$SRC/Shared/Lyrics/Romanise.m" \
    -framework UIKit -framework Foundation -framework AVFoundation -framework CoreMedia -framework CoreVideo -framework CoreImage \
    -framework CoreText -framework CoreGraphics -framework ImageIO -framework UniformTypeIdentifiers -framework Accelerate \
    -o "$HERE/build/lyrics-pip"
cd "$HERE" && build/lyrics-pip "$@"
