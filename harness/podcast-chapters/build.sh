#!/bin/sh
# Builds the podcast chapter harness for the Mac and runs it: PodcastChapters.m as the tweak compiles it, the UIKit
# headers it imports stood in for by stub/, and main.m, which answers for Spotify's server and player.
set -e
cd "$(dirname "$0")"
SRC=../../tweak/Sources
mkdir -p build
xcrun clang -fobjc-arc -O1 -Wall -Werror -I stub -I $SRC -framework Foundation main.m \
    $SRC/Shared/Player/PodcastChapters.m $SRC/Shared/AdBlock/Protobuf.m $SRC/Shared/SpotifyMetadata/SGExtendedMetadata.m \
    $SRC/Core/SGLRU.m -o build/podcast-chapters
build/podcast-chapters
