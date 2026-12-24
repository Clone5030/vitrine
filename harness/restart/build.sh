#!/bin/sh
# build.sh: builds main.m against SGPrefs.m and what saves at a restart, through Logos as the tweak builds them, as a Mac
# Catalyst binary, restarts and reads what is there. No simulator. SRC=<path> takes another checkout's tweak/Sources.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=${SRC:-$(cd "$HERE/../../tweak/Sources" && pwd)}
OUT="$HERE/build"
rm -rf "$OUT"; mkdir -p "$OUT/gen"
for f in ListeningStats/ListeningStats Player/GoBack; do
    "${THEOS:-$HOME/theos}/bin/logos.pl" -c generator=internal "$SRC/Shared/$f.x" > "$OUT/gen/$(basename "$f").m"
done
SDK=$(xcrun --sdk macosx --show-sdk-path)
xcrun clang -target arm64-apple-ios17.0-macabi -isysroot "$SDK" -iframework "$SDK/System/iOSSupport/System/Library/Frameworks" \
    -fobjc-arc -g -O1 -Wall -Werror -Wno-incomplete-implementation -DSG_DRIVER=1 -include "$HERE/clock.h" \
    -I"$SRC" -I"$SRC/Shared/ListeningStats" -I"$SRC/Shared/Player" $CFLAGS \
    "$HERE/main.m" "$OUT"/gen/*.m "$SRC/Core/SGPrefs.m" "$SRC/Core/SGFlagForce.m" "$SRC/Shared/ListeningStats/SGPlayLog.m" "$SRC/Shared/ListeningStats/SGOtherPlays.m" \
    "$SRC/Shared/SpotifyMetadata/SGExtendedMetadata.m" "$SRC/Shared/AdBlock/Protobuf.m" "$SRC/Shared/AdBlock/AdBlock.m" \
    "$SRC/Shared/Player/SGFollowing.m" "$SRC/Shared/Player/SGPlace.m" -framework UIKit -framework QuartzCore -framework Foundation -o "$OUT/restart-check"
for what in restart reset; do
    mkdir "$OUT/$what"
    CFFIXED_USER_HOME="$OUT/$what" "$OUT/restart-check" "$what"
    CFFIXED_USER_HOME="$OUT/$what" "$OUT/restart-check" "after-$what"
done
