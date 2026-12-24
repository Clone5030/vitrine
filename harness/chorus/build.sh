#!/bin/sh
# build.sh: builds check.m against this checkout's PlayerChorus.m and PlayerChorusBar.x as a Mac Catalyst binary and runs
# it, so no simulator is needed. Theos's Logos is needed.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$HERE/../../tweak/Sources" && pwd)
THEOS=${THEOS:-$HOME/theos}
SDK=$(xcrun --sdk macosx --show-sdk-path)
mkdir -p "$HERE/build"
"$THEOS/bin/logos.pl" -c generator=internal "$SRC/Redesigned/Player/PlayerChorusBar.x" > "$HERE/build/PlayerChorusBar.m"
xcrun -sdk macosx clang -target arm64-apple-ios17.0-macabi -isysroot "$SDK" -iframework "$SDK/System/iOSSupport/System/Library/Frameworks" -fobjc-arc -g -Wall -I"$SRC" -I"$SRC/Redesigned/Player" -DSG_VERSION=\"0.0.0\" \
    "$HERE/check.m" "$HERE/build/PlayerChorusBar.m" "$SRC/Redesigned/Kit/SGRRestyle.m" "$SRC/Core/SGViewTree.m" "$SRC/Redesigned/Player/PlayerChorus.m" "$SRC/Shared/Lyrics/LyricsChorus.m" "$SRC/Shared/Lyrics/KaraokeTiming.m" "$SRC/Shared/Lyrics/KaraokeBody.m" "$SRC/Shared/AdBlock/Protobuf.m" \
    -framework UIKit -framework QuartzCore -framework CoreGraphics -framework Foundation -o "$HERE/build/chorus-check"
"$HERE/build/chorus-check"
