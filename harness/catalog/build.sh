#!/bin/sh
# build.sh: builds check.m against this checkout's SGCatalogStore.m, SGAlbumAbout.m and SGFolderLimit.m for the Mac, and
# token.m against its SGMotionCatalog.m, and runs them with a home of their own under build/, so they write nothing to the
# Mac's caches.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$HERE/../../tweak/Sources" && pwd)
rm -rf "$HERE/build"
mkdir -p "$HERE/build/home"
xcrun -sdk macosx clang -fobjc-arc -g -Wall -Werror -I"$SRC" "$HERE/check.m" "$SRC/Shared/AnimatedArtwork/SGCatalogStore.m" \
    "$SRC/Shared/AnimatedArtwork/SGAlbumAbout.m" "$SRC/Core/SGFolderLimit.m" "$SRC/Core/SGEntities.m" -framework Foundation -o "$HERE/build/catalog-check"
CFFIXED_USER_HOME="$HERE/build/home" "$HERE/build/catalog-check"
# The web player's token, once for each answer, as the pause after it lasts longer than a check.
SDK=$(xcrun --sdk macosx --show-sdk-path)
xcrun -sdk macosx clang -target arm64-apple-ios17.0-macabi -isysroot "$SDK" -iframework "$SDK/System/iOSSupport/System/Library/Frameworks" \
    -fobjc-arc -g -Wall -Werror -DSG_DRIVER=1 -DSG_VERSION=\"0.0.0\" -I"$SRC" "$HERE/token.m" "$SRC/Shared/AnimatedArtwork/SGMotionCatalog.m" \
    "$SRC/Shared/AnimatedArtwork/SGCatalogStore.m" "$SRC/Shared/AnimatedArtwork/SGAlbumAbout.m" "$SRC/Core/SGLRU.m" "$SRC/Core/SGFolderLimit.m" "$SRC/Core/SGEntities.m" \
    -framework UIKit -framework Foundation -o "$HERE/build/catalog-token"
for answer in lost page script; do
    CFFIXED_USER_HOME="$HERE/build/home" "$HERE/build/catalog-token" $answer
done
