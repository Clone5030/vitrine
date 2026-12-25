#!/bin/sh
# Builds the launch check for the Mac as Mac Catalyst, so the tweak's UIKit headers compile and the
# sources go in as the tweak builds them: the flag forcing of Core/, AdBlock.m's forcer, the redesign's
# and the generated flag table (copy tweak/Sources/Shared/Flags/SGFlagList.m in first, `make flags`).
set -e
cd "$(dirname "$0")"
SRC=../../tweak/Sources
mkdir -p build
SDK=$(xcrun --sdk macosx --show-sdk-path)
IOS="$SDK/System/iOSSupport"
xcrun clang -isysroot "$SDK" -iframework "$IOS/System/Library/Frameworks" -isystem "$IOS/usr/include" \
    -F "$IOS/System/Library/Frameworks" -L "$IOS/usr/lib" -fobjc-arc -O2 -g -Wall -Werror -target arm64-apple-ios17.0-macabi -I "$SRC" -DSG_VERSION='"0.0.0"' \
    main.m "$SRC"/Core/SGFlagForce.m "$SRC"/Core/SGPrefs.m "$SRC"/Core/SGLog.m "$SRC"/Core/SGUIMode.m \
    "$SRC"/Shared/AdBlock/AdBlock.m "$SRC"/Shared/Flags/SGFlagList.m "$SRC"/Redesigned/Kit/SGRedesign.m \
    -framework Foundation -framework UIKit -o build/launch-check
echo "built build/launch-check"
# The guard of an untested redesign, on a system it takes for one below iOS 26, with its 15 s made 0.3.
sed -e 's/@available(iOS 26\.0, \*)/@available(iOS 99.0, *)/' -e 's/kStarted = 15;/kStarted = 0.3;/' "$SRC"/Core/SGUIMode.m > build/SGUIMode.m
grep -q 'iOS 99' build/SGUIMode.m && grep -q 'kStarted = 0.3' build/SGUIMode.m
xcrun clang -isysroot "$SDK" -iframework "$IOS/System/Library/Frameworks" -isystem "$IOS/usr/include" \
    -F "$IOS/System/Library/Frameworks" -L "$IOS/usr/lib" -fobjc-arc -O2 -g -Wall -Werror -target arm64-apple-ios17.0-macabi -I "$SRC" -I "$SRC"/Core -DSG_VERSION='"0.0.0"' \
    guard.m build/SGUIMode.m "$SRC"/Core/SGPrefs.m "$SRC"/Core/SGLog.m -framework Foundation -framework UIKit -o build/guard-check
build/launch-check "$@"
build/guard-check
