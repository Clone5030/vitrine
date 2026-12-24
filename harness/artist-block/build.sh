#!/bin/sh
# Builds and runs the block list checks for the Mac: Shared/ArtistBlock/ArtistBlock.m as the tweak compiles it,
# shim/ standing in for UIKit, SheetSong.swift, and for Mac Catalyst Core/SGMenuFooter.m and ArtistSkip.x's hooks.
set -e
cd "$(dirname "$0")"
SRC=../../tweak/Sources
mkdir -p build
xcrun clang -fobjc-arc -O0 -g -Wall -Werror -target arm64-apple-macos13.0 -I shim -I "$SRC" \
    check.m "$SRC"/Shared/ArtistBlock/ArtistBlock.m -framework Foundation -o build/artist-block-check
build/artist-block-check
cat "$SRC/Shared/ArtistBlock/SheetSong.swift" sheet.swift > build/sheet-check.swift
xcrun swiftc -module-cache-path build/module-cache build/sheet-check.swift -o build/sheet-check
build/sheet-check
SDK=$(xcrun --sdk macosx --show-sdk-path)
xcrun clang -fobjc-arc -Wall -Werror -target arm64-apple-ios17.0-macabi -isysroot "$SDK" \
    -iframework "$SDK/System/iOSSupport/System/Library/Frameworks" -I "$SRC" footer.m "$SRC/Core/SGMenuFooter.m" \
    -framework UIKit -framework CoreGraphics -framework Foundation -o build/footer-check
build/footer-check
"${THEOS:-$HOME/theos}/bin/logos.pl" -c generator=internal "$SRC/Shared/ArtistBlock/ArtistSkip.x" > build/ArtistSkip.m
xcrun clang -fobjc-arc -Wall -Werror -Wno-objc-designated-initializers -target arm64-apple-ios17.0-macabi -isysroot "$SDK" \
    -iframework "$SDK/System/iOSSupport/System/Library/Frameworks" -I "$SRC" -I "$SRC/Shared/ArtistBlock" \
    skip.m build/ArtistSkip.m "$SRC/Shared/ArtistBlock/ArtistBlock.m" \
    -framework UIKit -framework QuartzCore -framework Foundation -o build/skip-check
build/skip-check
