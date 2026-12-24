#!/bin/sh
# Builds Shared/PinOrder/SGPinOrder.m for the Mac and runs its checks. Exits with the number of failures.
set -e
cd "$(dirname "$0")"
SRC=../../tweak/Sources
mkdir -p build
xcrun clang -fobjc-arc -g -Wall -Werror -target arm64-apple-macos13.0 -I "$SRC" check.m "$SRC"/Shared/PinOrder/SGPinOrder.m \
    "$SRC"/Shared/AdBlock/Protobuf.m -framework Foundation -o build/pin-order-check
build/pin-order-check
