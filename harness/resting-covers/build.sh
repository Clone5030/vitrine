#!/bin/sh
# build.sh: builds main.m with SGRRestingCovers.m and HomeMovingCovers.m in it, as a Mac Catalyst binary, and runs it. No
# simulator, no network. SRC=<path> takes another checkout's tweak/Sources, to see a check fail before its fix.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=${SRC:-$(cd "$HERE/../../tweak/Sources" && pwd)}
rm -rf "$HERE/build"; mkdir -p "$HERE/build/home"
SDK=$(xcrun --sdk macosx --show-sdk-path)
xcrun clang -target arm64-apple-ios17.0-macabi -isysroot "$SDK" -iframework "$SDK/System/iOSSupport/System/Library/Frameworks" \
    -fobjc-arc -g -O1 -Wall -Werror -DSG_DRIVER=1 -I"$SRC" -I"$SRC/Redesigned/Kit" -I"$SRC/Redesigned/Home" "$HERE/main.m" \
    -framework UIKit -framework QuartzCore -framework CoreGraphics -framework Network -framework Foundation -o "$HERE/build/resting-covers-check"
CFFIXED_USER_HOME="$HERE/build/home" "$HERE/build/resting-covers-check"
