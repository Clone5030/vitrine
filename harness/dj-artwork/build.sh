#!/bin/sh
# Which Home cards are Spotify's AI DJ and when one gets the mod's cover: DJArtworkIdentity.m as the tweak compiles it,
# how each look's DJArtwork.x draws it, and the DJ's section of HomeSections.x with the hook on its cell, on the Mac (Mac Catalyst, for UIKit). The clock is check.m's own.
set -e
cd "$(dirname "$0")"
SRC=../../tweak/Sources
SDK=$(xcrun --sdk macosx --show-sdk-path)
mkdir -p build
# The functions that find the DJ in a section, up to the ones that size it.
{ sed -n '/^@interface SGRDJCheck/,/^@end/p;/^@implementation SGRDJCheck/,/^@end/p;/^static BOOL isDJClass/,/^}/p' "$SRC/Redesigned/Home/HomeSections.x"
  sed -n '/^static BOOL containsDJCard/,/^\/\/ The DJ subtree is recognized/p' "$SRC/Redesigned/Home/HomeSections.x"; } > build/section.inc
sed -n '/^%hook _TtC12Element_List18CollectionViewCell/,/^%end/p' "$SRC/Redesigned/Home/HomeSections.x" > build/cell.x
"$THEOS/bin/logos.pl" -c generator=internal build/cell.x > build/cell.inc
# All but the hooks, so no image is fetched: the check puts a cover in.
for look in Native Redesigned; do sed '/^%hook/,$d;/^#import "Home.h"/d' "$SRC/$look/Home/DJArtwork.x"; done > build/drawing.inc
xcrun clang -fobjc-arc -O0 -g -Wall -target arm64-apple-ios17.0-macabi -isysroot "$SDK" \
    -iframework "$SDK/System/iOSSupport/System/Library/Frameworks" -isystem "$SDK/System/iOSSupport/usr/include" \
    -DCFAbsoluteTimeGetCurrent=HarnessNow -DCACurrentMediaTime=HarnessMediaTime -I"$SRC" -Ibuild \
    check.m "$SRC"/Shared/Player/DJArtworkIdentity.m "$SRC"/Core/SGViewTree.m "$SRC"/Core/SGLog.m \
    -framework UIKit -framework CoreGraphics -framework QuartzCore -framework Foundation -o build/dj-artwork-check
build/dj-artwork-check
