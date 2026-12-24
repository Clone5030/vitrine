#!/bin/sh
set -e
cd "$(dirname "$0")"
mkdir -p build
xcrun clang -fobjc-arc -O2 -Wall -Werror -I ../../tweak/Sources -framework Foundation -framework AudioToolbox \
    main.m ../../tweak/Sources/Shared/Haptics/SGMusicAnalyzer.m -o build/haptics
xcrun clang -fobjc-arc -O2 -Wall -Werror -I ../../tweak/Sources -framework Foundation \
    track.m ../../tweak/Sources/Shared/Haptics/SGHapticTrack.m ../../tweak/Sources/Shared/SpotifyMetadata/SGExtendedMetadata.m ../../tweak/Sources/Shared/SpotifyMetadata/SGPlayCounts.m ../../tweak/Sources/Shared/SpotifyMetadata/SGShowCover.m ../../tweak/Sources/Shared/AdBlock/Protobuf.m -o build/track
echo "built build/haptics and build/track"
build/track
