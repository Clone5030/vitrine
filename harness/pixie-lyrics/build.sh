#!/bin/sh
# build.sh: builds main.m against OfflineLyrics.x, through Logos as the tweak builds it, as a Mac Catalyst binary, and runs
# it. No Pixie, no simulator, no request. SRC=<path> takes another checkout's tweak/Sources, to see a check fail before its
# fix.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=${SRC:-$(cd "$HERE/../../tweak/Sources" && pwd)}
rm -rf "$HERE/build"; mkdir -p "$HERE/build/home"
"${THEOS:-$HOME/theos}/bin/logos.pl" -c generator=internal "$SRC/Shared/Pixie/OfflineLyrics.x" > "$HERE/build/OfflineLyrics.m"
SDK=$(xcrun --sdk macosx --show-sdk-path)
# OfflineLyrics.x finds Pixie's functions by name, so main.m exports them. The network is main.m's to take away.
xcrun clang -target arm64-apple-ios17.0-macabi -isysroot "$SDK" -iframework "$SDK/System/iOSSupport/System/Library/Frameworks" \
    -fobjc-arc -g -O1 -Wall -Werror -DSG_DRIVER=1 -Wl,-export_dynamic \
    -Dnw_path_monitor_set_update_handler=SGHarnessNetwork -Dnw_path_get_status=SGHarnessStatus -I"$SRC" -I"$SRC/Shared/Pixie" "$HERE/main.m" "$HERE/build/OfflineLyrics.m" \
    -framework UIKit -framework Network -framework Foundation -o "$HERE/build/pixie-lyrics-check"
for what in cancel fail download refresh offline write unread; do
    CFFIXED_USER_HOME="$HERE/build/home" "$HERE/build/pixie-lyrics-check" $what
done
# The table itself, in a home of its own.
xcrun swiftc -target arm64-apple-ios17.0-macabi -sdk "$SDK" -Fsystem "$SDK/System/iOSSupport/System/Library/Frameworks" -swift-version 5 \
    -module-name OfflineStoreCheck "$HERE/store/main.swift" "$SRC/Shared/Pixie/OfflineLyricsStore.swift" -o "$HERE/build/store-check"
mkdir "$HERE/build/store-home"
CFFIXED_USER_HOME="$HERE/build/store-home" "$HERE/build/store-check"
