#!/bin/sh
# build.sh: builds check.m against the native look's Home and player hide switches, through Logos as the tweak builds
# them, as a Mac Catalyst binary and runs it, so no simulator is needed. SRC=<path> takes another checkout's tweak/Sources.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=${SRC:-$(cd "$HERE/../../tweak/Sources" && pwd)}
THEOS=${THEOS:-$HOME/theos}
SDK=$(xcrun --sdk macosx --show-sdk-path)
OUT="$HERE/build"
rm -rf "$OUT"; mkdir -p "$OUT/home"
for f in Home/HomeDeclutter Player/PlayerDeclutter Album/Album Artist/Artist; do
    "$THEOS/bin/logos.pl" -c generator=internal "$SRC/Native/$f.x" > "$OUT/$(basename "$f").m"
done
xcrun clang -target arm64-apple-ios17.0-macabi -isysroot "$SDK" -iframework "$SDK/System/iOSSupport/System/Library/Frameworks" \
    -fobjc-arc -g -Wall -Wno-deprecated-declarations -I"$SRC" -I"$SRC/Native/Home" -I"$SRC/Native/Player" -I"$SRC/Native/Album" -I"$SRC/Native/Artist" \
    "$HERE/check.m" "$OUT"/*.m "$SRC/Core/SGPrefs.m" "$SRC/Core/SGViewTree.m" "$SRC/Core/SGBackdrop.m" \
    -framework UIKit -framework QuartzCore -framework CoreGraphics -framework CoreImage -framework Foundation -o "$OUT/hide-switches"
CFFIXED_USER_HOME="$OUT/home" "$OUT/hide-switches"
