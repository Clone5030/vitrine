#!/bin/sh
set -e
cd "$(dirname "$0")"
mkdir -p build
xcrun clang -fobjc-arc -O2 -Wall -Werror -I ../../tweak/Sources -framework Foundation \
    main.m others.m ../../tweak/Sources/Shared/ListeningStats/SGPlayLog.m ../../tweak/Sources/Shared/ListeningStats/SGStats.m ../../tweak/Sources/Shared/ListeningStats/SGTimes.m \
    ../../tweak/Sources/Shared/ListeningStats/SGOtherPlays.m ../../tweak/Sources/Shared/SpotifyMetadata/SGExtendedMetadata.m ../../tweak/Sources/Shared/AdBlock/Protobuf.m -o build/listening-stats
build/listening-stats "$@"
