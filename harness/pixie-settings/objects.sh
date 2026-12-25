#!/bin/sh
# objects.sh <folder> [flags for VitrineLook.m]: compiles Pixie's settings pages with pixie-stubs.m, for this harness and mod-settings.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
PIXIE=$(cd "$HERE/../../vendor/vitrine-pixie/NativeDownloads" && pwd)
O=$1; shift
CC="xcrun -sdk iphonesimulator clang -target arm64-apple-ios17.0-simulator -isysroot $(xcrun --sdk iphonesimulator --show-sdk-path) -fobjc-arc -g -O0"
for d in . Public Generated UI Library Export Artwork Devices Spotify Playlists Diagnostics; do CC="$CC -I$PIXIE/src/$d"; done

for f in UI/PixieManagerSettings UI/PixiePageController UI/Localization UI/ArtistDownloadComponents \
         Library/OfflineLibraryUI Library/OfflineLibraryChrome Library/OfflineLibraryProgress; do
    $CC -w -c "$PIXIE/src/$f.m" -o "$O/$(basename $f).o"
done
$CC -Wall -Werror "$@" -c "$PIXIE/src/UI/VitrineLook.m" -o "$O/VitrineLook.o"
$CC -Wall -Werror -Wno-incomplete-implementation -c "$HERE/pixie-stubs.m" -o "$O/pixie-stubs.o"
