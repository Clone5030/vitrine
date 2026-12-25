#!/bin/sh
# Builds the Jam auto-invite check for the Mac: Shared/Privacy/JamInvites.m as the tweak compiles it,
# clean-links/shim standing in for Privacy.h's UIKit.
set -e
cd "$(dirname "$0")"
SRC=../../tweak/Sources
mkdir -p build
xcrun clang -fobjc-arc -O0 -g -Wall -Werror -target arm64-apple-macos13.0 -I ../clean-links/shim -I "$SRC" -I "$SRC/Shared/Privacy" \
    check.m "$SRC"/Shared/Privacy/JamInvites.m "$SRC"/Shared/AdBlock/Protobuf.m -framework Foundation -o build/jam-invites-check
echo "built build/jam-invites-check"
build/jam-invites-check "$@"
