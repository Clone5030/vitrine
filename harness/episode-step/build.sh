#!/bin/sh
# Builds EpisodeStep.m, the two sleep timers and SponsorBlock's skipper, as the tweak compiles them, with main.m for the
# Mac, and runs it twice: the second run is Spotify opened again the next morning. SOURCE names another copy of
# EpisodeStep.m, to see the checks fail on a broken one.
set -e
cd "$(dirname "$0")"
SRC=../../tweak/Sources
mkdir -p build
xcrun clang -fobjc-arc -O1 -Wall -Werror -I stub -I ../sleep-timer/stub -I $SRC -I $SRC/Shared/Player \
    -framework Foundation -framework QuartzCore main.m "${SOURCE:-$SRC/Shared/Player/EpisodeStep.m}" \
    $SRC/Shared/Player/SleepTimer.m $SRC/Shared/Player/SpotifySleepTimer.m \
    $SRC/Shared/SponsorBlock/SGSponsorBlockSkipper.m -o build/episode-step
build/episode-step
build/episode-step restarted
# The offer, beside the notice of a stray tap.
"${THEOS:-$HOME/theos}/bin/logos.pl" -c generator=internal $SRC/Shared/Player/EpisodeOffer.x > build/EpisodeOffer.m
xcrun clang -fobjc-arc -O1 -Wall -Werror -I offer -I stub -I $SRC -I $SRC/Shared/Player \
    -framework Foundation offer/main.m build/EpisodeOffer.m $SRC/Shared/Player/SGFollowing.m -o build/offer
build/offer
