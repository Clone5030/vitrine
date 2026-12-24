#!/bin/sh
# build.sh: builds check.m against this checkout's SGCatalogStore.m, SGAlbumAbout.m and SGFolderLimit.m for the Mac and
# runs it with a home of its own under build/, so it writes nothing to the Mac's caches.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$HERE/../../tweak/Sources" && pwd)
rm -rf "$HERE/build"
mkdir -p "$HERE/build/home"
xcrun -sdk macosx clang -fobjc-arc -g -Wall -Werror -I"$SRC" "$HERE/check.m" "$SRC/Shared/AnimatedArtwork/SGCatalogStore.m" \
    "$SRC/Shared/AnimatedArtwork/SGAlbumAbout.m" "$SRC/Core/SGFolderLimit.m" "$SRC/Core/SGEntities.m" -framework Foundation -o "$HERE/build/catalog-check"
CFFIXED_USER_HOME="$HERE/build/home" "$HERE/build/catalog-check"
