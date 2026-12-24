#!/bin/sh
# Builds and runs SGFollowing.m, as the tweak compiles it, with main.m on the Mac. SOURCE names another copy of the file,
# to see the checks fail on a broken one.
set -e
cd "$(dirname "$0")"
mkdir -p build
xcrun clang -fobjc-arc -O2 -Wall -Werror -I ../../tweak/Sources/Shared/Player -framework Foundation \
    main.m "${SOURCE:-../../tweak/Sources/Shared/Player/SGFollowing.m}" -o build/go-back
build/go-back
