#!/bin/sh
# Lays out every player style with every kind of font chosen on the Appearance page, built for the Mac like check.sh. A font of
# the listener's own has none of the system's designs, and a style that asked for one crashed the player. The sources are the
# player harness's (player/build.sh), with its stubs.
set -eu
cd "$(dirname "$0")"
export SRC=../../tweak/Sources
SDK=$(xcrun --sdk macosx --show-sdk-path); export SDK
OUT=$PWD/build/styles; export OUT
HOME_DIR=$OUT/home
FONTS="$HOME_DIR/Library/Application Support/Vitrine/Font"
rm -rf "$OUT"; mkdir -p "$FONTS" "$OUT/gen"
hooks=$(grep -oE '(Redesigned|Shared)/[A-Za-z0-9/]+\.x' ../player/build.sh | sort -u)
for f in $hooks Shared/Fonts/Fonts.x; do
    "$THEOS/bin/logos.pl" -c generator=internal "$SRC/$f" > "$OUT/gen/$(basename "$f" .x).m"
done
{
    grep -oE '\$SRC"/[A-Za-z0-9/]+\.m' ../player/build.sh | sed "s,.*SRC\"/,$SRC/,"
    for f in Redesigned/Theme/SkinPrint Redesigned/Theme/SkinRecord Redesigned/Theme/AppLook Redesigned/Theme/LookTextures \
        Shared/Fonts/FontImport Shared/LiveActivity/SGLiveActivityPreview; do echo "$SRC/$f.m"; done
    ls "$OUT"/gen/*.m
    printf '%s\n' ../player/stubs.m ../player/queue.m ../tabbar/touch.m ../app-stubs.m styles.m
} | sort -u | xargs -n 1 -P 6 sh -c '
    case $1 in */SkinArt.m) set -- "$1" -include matrix.h ;; esac
    file=$1; shift
    xcrun clang -c -fobjc-arc -O0 -g -Wno-deprecated-declarations -target arm64-apple-ios17.0-macabi -isysroot "$SDK" \
        -iframework "$SDK/System/iOSSupport/System/Library/Frameworks" -isystem "$SDK/System/iOSSupport/usr/include" -D__AEREGISTRY__ -D__DATETIMEUTILS__ \
        -I"$SRC" -I"$SRC/Redesigned/Player" -I"$SRC/Redesigned/Kit" -I"$SRC/Redesigned/Theme" -I"$SRC/Shared/VitrineDJ" -I"$SRC/Shared/Haptics" -I../player \
        "$@" "$file" -o "$OUT/$(basename "$file" .m).o"' sh
xcrun clang -fobjc-arc -target arm64-apple-ios17.0-macabi -isysroot "$SDK" -iframework "$SDK/System/iOSSupport/System/Library/Frameworks" "$OUT"/*.o \
    -framework UIKit -framework QuartzCore -framework CoreGraphics -framework CoreText -framework CoreImage -framework Foundation -framework Symbols \
    -framework AVFoundation -framework CoreMedia -framework CoreVideo -framework Accelerate -framework MediaPlayer -framework NaturalLanguage -framework Metal \
    -framework IOKit -framework UniformTypeIdentifiers -o "$OUT/font-styles-check"

MAC=/System/Library/Fonts/Supplemental
result=0
# launch <what> <settings and font files to register>
launch() {
    echo "$1"; shift
    CFFIXED_USER_HOME=$HOME_DIR "$OUT/font-styles-check" "$@" -spotifyglass.redesign YES 2> "$OUT/log" || { grep -v '^$' "$OUT/log" | tail -20; echo "  FAILED"; result=1; }
}
for i in 0 1 2 3 4; do launch "built in font $i" -spotifyglass.font $i; done
python3 named.py "$MAC/Comic Sans MS.ttf" "$FONTS/TestSans.ttf" "Test Sans" Regular TestSans-Regular
python3 named.py "$MAC/Comic Sans MS Bold.ttf" "$FONTS/TestSans-Bold.ttf" "Test Sans" Bold TestSans-Bold
launch "an imported font" -spotifyglass.font 5 -spotifyglass.font.files '("TestSans.ttf", "TestSans-Bold.ttf")' -spotifyglass.font.name "Test Sans"
launch "a family of iOS" -spotifyglass.font 6 -spotifyglass.font.family Georgia
python3 named.py "$MAC/Comic Sans MS.ttf" "$OUT/mix.ttf" "Spotify Mix UI" Regular SpotifyMixUI-Regular
python3 named.py "$MAC/Comic Sans MS Bold.ttf" "$OUT/mix-bold.ttf" "Spotify Mix UI" Bold SpotifyMixUI-Bold
launch "Spotify Mix" "$OUT/mix.ttf" "$OUT/mix-bold.ttf" -spotifyglass.font 7
exit $result
