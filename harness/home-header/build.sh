#!/bin/sh
# Builds and runs the check of where Home's first cards stand below iOS 26 (Mac Catalyst, for UIKit): liftFeed and insetFeed of
# Redesigned/Home/HomeHeader.x as the tweak compiles them, over a page of stand-ins (main.m).
set -e
cd "$(dirname "$0")"
SRC=../../tweak/Sources
SDK=$(xcrun --sdk macosx --show-sdk-path)
mkdir -p build
"${THEOS:-$HOME/theos}"/bin/logos.pl -c generator=internal "$SRC"/Redesigned/Home/HomeHeader.x > build/HomeHeader.m
# What the two functions do not call is left out of the link.
xcrun clang -fobjc-arc -O0 -g -target arm64-apple-ios26.0-macabi -isysroot "$SDK" \
    -iframework "$SDK/System/iOSSupport/System/Library/Frameworks" -isystem "$SDK/System/iOSSupport/usr/include" \
    -I"$SRC" -I"$SRC"/Redesigned/Home -Ibuild -Wno-unused-function -Wl,-undefined,dynamic_lookup,-dead_strip,-no_fixup_chains \
    main.m "$SRC"/Core/SGLog.m "$SRC"/Core/SGPrefs.m "$SRC"/Core/SGViewTree.m \
    -framework UIKit -framework CoreGraphics -framework QuartzCore -o build/home-header-check
build/home-header-check
