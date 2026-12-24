#!/bin/sh
set -e
cd "$(dirname "$0")"
mkdir -p build
xcrun clang -fobjc-arc -O2 -Wall -Werror -I ../../tweak/Sources -framework Foundation \
    main.m ../../tweak/Sources/Shared/ListeningStats/SGPlayLog.m ../../tweak/Sources/Shared/ListeningStats/SGStats.m ../../tweak/Sources/Shared/ListeningStats/SGTimes.m -o build/listening-stats
build/listening-stats "$@"
