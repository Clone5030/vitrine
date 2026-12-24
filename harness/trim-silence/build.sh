#!/bin/sh
# Builds the trim silence harness for the Mac: SGTrimSilence.m as the tweak compiles it, and main.m. Then it lists
# what the engine can call at all: no Objective-C, no lock.
set -e
cd "$(dirname "$0")"
mkdir -p build
xcrun clang -O2 -Wall -dynamiclib calls.m -install_name @executable_path/calls.dylib -o build/calls.dylib
xcrun clang -fobjc-arc -O2 -Wall -I ../../tweak/Sources -c ../../tweak/Sources/Shared/Player/SGTrimSilence.m -o build/SGTrimSilence.o
xcrun clang -fobjc-arc -O2 -Wall -I ../../tweak/Sources -framework Foundation -framework AudioToolbox -framework Accelerate \
    main.m build/SGTrimSilence.o build/calls.dylib -o build/trim-silence
echo "the engine calls:" $(xcrun nm -u build/SGTrimSilence.o)

# SpeedPitch.x's clock, as a Catalyst tool.
SRC=../../tweak/Sources
mkdir -p build/gen
"${THEOS:?Set THEOS}/bin/logos.pl" -c generator=internal "$SRC/Shared/Player/SpeedPitch.x" > build/gen/SpeedPitch.m
SDK=$(xcrun --sdk macosx --show-sdk-path)
xcrun --sdk macosx clang -target arm64-apple-ios17.0-macabi -fobjc-arc -O1 -g -isysroot "$SDK" -iframework "$SDK/System/iOSSupport/System/Library/Frameworks" \
    -isystem "$SDK/System/iOSSupport/usr/include" -I. -I"$SRC" -I"$SRC/Shared/Player" -Wno-deprecated-declarations clock.m \
    "$SRC"/Shared/Player/SGTimePitch.m "$SRC"/Shared/Player/SGTrimSilence.m "$SRC"/Shared/Player/SGMixerLimit.m "$SRC"/Core/SGRebind.m \
    "$SRC"/Core/SGLog.m "$SRC"/Core/SGPrefs.m "$SRC"/Core/SGUIMode.m "$SRC"/Core/SGFlagForce.m \
    -framework UIKit -framework AudioToolbox -framework Accelerate -framework QuartzCore -framework Foundation -o build/clock
build/trim-silence "$@"
build/clock
