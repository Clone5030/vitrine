#!/bin/sh
# build.sh: the settings pages' column and the bars at its foot, checked as a Mac Catalyst binary. Opens no window.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$HERE/../../tweak/Sources" && pwd)
SDK=$(xcrun --sdk macosx --show-sdk-path)
mkdir -p "$HERE/build"
xcrun -sdk macosx clang -target arm64-apple-ios17.0-macabi -isysroot "$SDK" -iframework "$SDK/System/iOSSupport/System/Library/Frameworks" \
    -fobjc-arc -g -O0 -Wall -Werror -Wno-deprecated-declarations -I"$SRC" "$HERE/main.m" "$HERE/../app-stubs.m" \
    "$SRC/Settings/SGPage.m" "$SRC/Settings/SGPageStyle.m" "$SRC/Settings/SGRestartBar.m" \
    "$SRC/Core/SGLog.m" "$SRC/Core/SGPrefs.m" "$SRC/Core/SGViewTree.m" "$SRC/Core/SGGlass.m" "$SRC/Core/SGBackdropLuma.m" "$SRC/Core/SGLegacyGlass.m" \
    "$SRC/Core/SGGlassTouch.m" "$SRC/Core/SGFlagForce.m" "$SRC/Core/SGUIMode.m" \
    -framework UIKit -framework QuartzCore -framework CoreGraphics -framework CoreImage -framework Foundation -framework Accelerate \
    -o "$HERE/build/settings-column"
"$HERE/build/settings-column"
