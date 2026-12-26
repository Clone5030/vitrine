#!/bin/sh
# Builds check.m against this checkout's chip and menu as a Mac Catalyst binary and runs it: no simulator, but Theos's Logos is needed.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$HERE/../../tweak/Sources" && pwd)
THEOS=${THEOS:-$HOME/theos}
SDK=$(xcrun --sdk macosx --show-sdk-path)
mkdir -p "$HERE/build"
for f in PlayerQuality PlayerQualityMenu PlayerChorusBar; do
    "$THEOS/bin/logos.pl" -c generator=internal "$SRC/Redesigned/Player/$f.x" > "$HERE/build/$f.m"
done
xcrun -sdk macosx clang -target arm64-apple-ios17.0-macabi -isysroot "$SDK" -iframework "$SDK/System/iOSSupport/System/Library/Frameworks" -fobjc-arc -g -Wall -I"$SRC" -I"$SRC/Redesigned/Player" -DSG_VERSION=\"0.0.0\" \
    "$HERE/check.m" "$HERE"/build/Player*.m "$SRC/Redesigned/Kit/SGRRestyle.m" "$SRC/Core/SGViewTree.m" \
    -framework UIKit -framework QuartzCore -framework CoreGraphics -framework Foundation -framework Network -o "$HERE/build/player-quality-check"
"$HERE/build/player-quality-check"
