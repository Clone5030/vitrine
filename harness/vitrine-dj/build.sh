#!/bin/sh
# Builds main.m, queue.m, talk.m, memory.m, learn.m, order.m, match.m and phrases.m against this checkout's Vitrine DJ as a Mac Catalyst binary, since SongMatch.m includes UIKit's headers.
set -e
cd "$(dirname "$0")"
mkdir -p build
S=../../tweak/Sources
# The mixing of the voice, as it is in SpeedPitch.x, for talk.m.
sed -n '/^#pragma mark - the render thread: a voice over the music/,/^\/\/ On every started output/p' $S/Shared/Player/SpeedPitch.x > build/voice.inc
SDK=$(xcrun --sdk macosx --show-sdk-path)
xcrun -sdk macosx clang -target arm64-apple-ios17.0-macabi -isysroot "$SDK" -iframework "$SDK/System/iOSSupport/System/Library/Frameworks" \
    -fobjc-arc -O2 -Wall -Werror -Wno-format-extra-args -I $S -framework UIKit -framework Foundation -framework NaturalLanguage -framework AVFoundation -framework Accelerate -lz main.m queue.m talk.m memory.m match.m learn.m order.m phrases.m $S/Shared/VitrineDJ/SGDJKeeper.m \
    $S/Shared/VitrineDJ/SGDJSets.m $S/Shared/VitrineDJ/SGDJOrder.m $S/Shared/VitrineDJ/SGDJSeason.m $S/Shared/VitrineDJ/SGDJMoment.m $S/Shared/VitrineDJ/SGDJSinging.m $S/Shared/VitrineDJ/SGDJNotebook.m $S/Shared/VitrineDJ/SGDJLearning.m $S/Shared/VitrineDJ/SGDJTaste.m $S/Shared/VitrineDJ/SGDJMatch.m $S/Shared/VitrineDJ/SGDJLines.m $S/Shared/VitrineDJ/SGDJMemory.m $S/Shared/VitrineDJ/SGDJTalk.m $S/Shared/VitrineDJ/SGDJShow.m $S/Shared/VitrineDJ/SGDJRefusal.m $S/Shared/VitrineDJ/SGDJRequest.m $S/Shared/VitrineDJ/SGDJPhrases.m $S/Shared/VitrineDJ/SGDJMessages.m \
    $S/Shared/ListeningStats/SGPlayLog.m $S/Shared/LyricsSources/SongMatch.m $S/Shared/AdBlock/Protobuf.m $S/Shared/SpotifyMetadata/SGExtendedMetadata.m $S/Shared/Player/VoiceLevels.m -o build/vitrine-dj
