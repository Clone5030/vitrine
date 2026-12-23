#!/bin/sh
# The sections taken out of Home's feed (Shared/AdBlock/Feeds.m, Redesigned/Home/HomePreviews.m), on feeds made here.
set -eu
cd "$(dirname "$0")"
mkdir -p build
src=../../tweak/Sources
xcrun clang -fobjc-arc -O1 -g -fsanitize=address,undefined -Wall -Wextra -Wno-unused-parameter -Wno-undefined-internal -I stub -I "$src" \
    -framework Foundation main.m "$src/Shared/AdBlock/Feeds.m" "$src/Shared/AdBlock/Protobuf.m" \
    "$src/Redesigned/Home/HomePreviews.m" -o build/home-feed
build/home-feed
