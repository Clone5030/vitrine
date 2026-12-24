#!/bin/sh
# Builds the download check (main.m) for the Mac, through Mac Catalyst since Sing.h imports UIKit: SGSingModel.m
# and Shared/ModelDownload/SGModelStore.m as the tweak compiles them, with shim/Core/SGCore.h standing in for the mod's core.
#   ./build.sh          builds it and runs the checks that need no network
#   ./build.sh only && CFFIXED_USER_HOME="$(mktemp -d)" ../build/download 0.2
set -e
cd "$(dirname "$0")"
SRC=../../../tweak/Sources
mkdir -p ../build
xcrun clang -fobjc-arc -O1 -g -Wall -Werror -target arm64-apple-ios18.0-macabi \
    -isysroot "$(xcrun --sdk macosx --show-sdk-path)" \
    -iframework "$(xcrun --sdk macosx --show-sdk-path)/System/iOSSupport/System/Library/Frameworks" \
    -I shim -I "$SRC" main.m "$SRC/Shared/Sing/SGSingModel.m" "$SRC/Shared/ModelDownload/SGModelStore.m" \
    -framework Foundation -framework Network -o ../build/download
echo "built ../build/download"
# The checks that need no network, each in a home of its own: one leaves a model that another must not find.
[ $# = 0 ] || exit 0
for check in combined dev drops; do
    rm -rf "../build/download-home/$check"
    mkdir -p "../build/download-home/$check"
    CFFIXED_USER_HOME="$PWD/../build/download-home/$check" ../build/download "$check"
done
