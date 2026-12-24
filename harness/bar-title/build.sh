#!/bin/sh
# Builds and runs the check of the name in a page's bar (Mac Catalyst, for UIKit): Redesigned/Kit/SGRBarTitle.m as the
# tweak compiles it, over a page of stand-ins (check.m).
set -e
cd "$(dirname "$0")"
SRC=../../tweak/Sources
SDK=$(xcrun --sdk macosx --show-sdk-path)
mkdir -p build
xcrun clang -fobjc-arc -O0 -g -target arm64-apple-ios26.0-macabi -isysroot "$SDK" \
    -iframework "$SDK/System/iOSSupport/System/Library/Frameworks" -isystem "$SDK/System/iOSSupport/usr/include" \
    -Wno-incomplete-implementation -Wno-objc-property-implementation -I"$SRC" \
    check.m "$SRC"/Redesigned/Kit/SGRBarTitle.m "$SRC"/Redesigned/Kit/SGRPass.m "$SRC"/Redesigned/Kit/SGRTokens.m \
    "$SRC"/Core/SGLog.m "$SRC"/Core/SGPrefs.m "$SRC"/Core/SGViewTree.m \
    -framework UIKit -framework CoreGraphics -framework QuartzCore -o build/bar-title-check
build/bar-title-check
