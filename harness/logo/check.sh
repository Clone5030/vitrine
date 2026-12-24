#!/bin/sh
# Builds and runs the check of a user's own logo (SGRLogoPicture: reading a pick, trim, color, frames) for the Mac (Mac
# Catalyst, for UIKit), the way harness/tokens builds.
set -eu
cd "$(dirname "$0")"
SRC=../../tweak/Sources
SDK=$(xcrun --sdk macosx --show-sdk-path)
mkdir -p build
xcrun clang -fobjc-arc -O0 -g -Wall -Wextra -Werror -Wno-unused-parameter -target arm64-apple-ios17.0-macabi -isysroot "$SDK" \
    -iframework "$SDK/System/iOSSupport/System/Library/Frameworks" -isystem "$SDK/System/iOSSupport/usr/include" \
    -I"$SRC" check.m "$SRC"/Redesigned/Kit/SGRLogoPicture.m "$SRC"/Core/SGLog.m \
    -framework UIKit -framework CoreGraphics -framework CoreImage -framework CoreVideo -framework ImageIO -framework Vision -framework UniformTypeIdentifiers -o build/logo-check
build/logo-check
