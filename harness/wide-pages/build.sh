#!/bin/sh
# build.sh: which pages get two columns and how they are split (Redesigned/Kit/SGRWide.m), checked with numbers as a Mac
# Catalyst binary. Opens no window.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$HERE/../../tweak/Sources" && pwd)
SDK=$(xcrun --sdk macosx --show-sdk-path)
mkdir -p "$HERE/build"
xcrun -sdk macosx clang -target arm64-apple-ios17.0-macabi -isysroot "$SDK" -iframework "$SDK/System/iOSSupport/System/Library/Frameworks" \
    -fobjc-arc -g -O0 -Wall -Werror -Wno-deprecated-declarations -I"$SRC" "$HERE/main.m" "$SRC/Redesigned/Kit/SGRWide.m" \
    -framework UIKit -framework CoreGraphics -framework Foundation -o "$HERE/build/wide-pages"
"$HERE/build/wide-pages"
