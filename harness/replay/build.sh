#!/bin/sh
# Builds SGReplay.m and SGQueueEdit.m, as the tweak compiles them, with main.m for the Mac and runs it. SOURCE names another copy, to see the
# checks fail on a broken one.
set -e
cd "$(dirname "$0")"
SRC=../../tweak/Sources
mkdir -p build
xcrun clang -fobjc-arc -O1 -Wall -Werror -Wno-arc-retain-cycles -I $SRC -I $SRC/Shared/Player -framework Foundation \
    main.m "$SRC/Shared/Player/SGQueueEdit.m" "${SOURCE:-$SRC/Shared/Player/SGReplay.m}" -o build/replay
build/replay
