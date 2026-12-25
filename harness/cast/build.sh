#!/bin/sh
set -e
# SRC may point at another checkout of tweak/Sources.
SRC=${SRC:-$(cd "$(dirname "$0")/../../tweak/Sources" && pwd)}
OUT=${OUT:-$(dirname "$0")/build}
rm -rf "$OUT"; mkdir -p "$OUT/gen"
"$THEOS/bin/logos.pl" -c generator=internal "$SRC/Shared/Connect/CastScan.x" > "$OUT/gen/CastScan.m"
xcrun -sdk iphonesimulator clang -target arm64-apple-ios17.0-simulator -fobjc-arc -g -O0 -I"$SRC" \
    "$(dirname "$0")/main.m" "$OUT/gen/CastScan.m" \
    "$SRC"/Core/SGLog.m "$SRC"/Core/SGPrefs.m "$SRC"/Core/SGViewTree.m "$SRC"/Core/SGGlass.m "$SRC"/Core/SGLegacyGlass.m "$SRC"/Core/SGGlassTouch.m \
    "$SRC"/Core/SGBackdrop.m "$SRC"/Core/SGFlagForce.m "$SRC"/Core/SGUIMode.m \
    -framework UIKit -framework QuartzCore -framework CoreGraphics -framework CoreImage -framework Foundation -o "$OUT/cast"
echo "built $OUT/cast"
