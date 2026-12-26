#!/bin/sh
# Runs Fonts.x and FontImport.m on imported fonts as a launch of Spotify does, built for the Mac (Mac Catalyst, for UIKit) the way
# harness/tokens builds. The fonts are copies of the Mac's own under the names that went wrong: Spotify's old font, a name of
# Spotify's own font now, names iOS has already, a hidden one, none. Every case fails when its text comes back in another font.
set -eu
cd "$(dirname "$0")"
SRC=../../tweak/Sources
SDK=$(xcrun --sdk macosx --show-sdk-path)
HOME_DIR=$PWD/build/home
FONTS="$HOME_DIR/Library/Application Support/Vitrine/Font"
rm -rf build; mkdir -p "$FONTS"
"$THEOS/bin/logos.pl" -c generator=internal "$SRC/Shared/Fonts/Fonts.x" > build/Fonts.m
xcrun clang -fobjc-arc -O0 -g -Wall -Werror -Wno-deprecated-declarations -target arm64-apple-ios17.0-macabi -isysroot "$SDK" \
    -iframework "$SDK/System/iOSSupport/System/Library/Frameworks" -isystem "$SDK/System/iOSSupport/usr/include" \
    -I"$SRC" ../app-stubs.m check.m build/Fonts.m "$SRC"/Shared/Fonts/FontImport.m \
    "$SRC"/Settings/SGPage.m "$SRC"/Settings/SGPageStyle.m "$SRC"/Settings/SGRestartBar.m "$SRC"/Settings/SGModPage.m "$SRC"/Settings/SGPictureCell.m "$SRC"/Settings/SGGlowSwitch.m \
    "$SRC"/Core/SGLog.m "$SRC"/Core/SGPrefs.m "$SRC"/Core/SGViewTree.m "$SRC"/Core/SGGlass.m "$SRC"/Core/SGBackdropLuma.m "$SRC"/Core/SGLegacyGlass.m "$SRC"/Core/SGGlassTouch.m "$SRC"/Core/SGFlagForce.m "$SRC"/Core/SGUIMode.m \
    -framework UIKit -framework QuartzCore -framework CoreGraphics -framework Foundation -framework CoreText -framework UniformTypeIdentifiers \
    -o build/fonts-check

MAC=/System/Library/Fonts/Supplemental
result=0
build/fonts-check || result=1
# launch <family> <regular face> <bold face> <files> [digits]
set_redesign=
launch() {
    echo "$1 ($2)${set_redesign:+ in the redesign}"
    CFFIXED_USER_HOME=$HOME_DIR build/fonts-check "$2" "$3" ${set_redesign:+-spotifyglass.redesign YES} -spotifyglass.font 5 -spotifyglass.font.files "$4" -spotifyglass.font.name "$1" ${5:-} 2> build/log || { cat build/log; result=1; }
}
# family <family> <PostScript name before the style>: two files, regular and bold
family() {
    python3 named.py "$MAC/Comic Sans MS.ttf" "$FONTS/$2.ttf" "$1" Regular "$2-Regular"
    python3 named.py "$MAC/Comic Sans MS Bold.ttf" "$FONTS/$2-Bold.ttf" "$1" Bold "$2-Bold"
    launch "$1" "$2-Regular" "$2-Bold" "(\"$2.ttf\", \"$2-Bold.ttf\")"
}
family "Test Sans" TestSans
family "Circular Std" CircularStd
family "CircularSp" CircularSp
family "Spotify Mix UI" SpotifyMixUI
family "Helvetica Neue" HelveticaNeue
family ".Hidden" .Hidden
# One style, under the name of a face iOS has: bold comes out regular, and never iOS's own bold.
python3 named.py "$MAC/Comic Sans MS.ttf" "$FONTS/arial.ttf" "My Arial" Regular ArialMT
launch "My Arial" ArialMT ArialMT '("arial.ttf")'
# New York, whose digits can be of one width, under a name of Spotify's: made again for them, it keeps them.
python3 named.py /System/Library/Fonts/NewYork.ttf "$FONTS/digits.ttf" "Spotify Mix UI" Regular SpotifyMixUI-Regular
launch "Spotify Mix UI" any any '("digits.ttf")' digits
# No name inside at all: Core Text makes one up.
python3 named.py "$MAC/Comic Sans MS.ttf" "$FONTS/nameless.ttf" "" "" ""
launch nameless any any '("nameless.ttf")'
# The Mac's own Skia: one variable file.
cp "$MAC/Skia.ttf" "$FONTS/"
launch Skia Skia-Regular Skia-Regular_Bold '("Skia.ttf")'
# No font chosen: the redesign's Default is the system's with rows at Apple's body size, the native look keeps Spotify's own.
for size in L AccessibilityM; do
    echo "default, redesigned, $size"
    CFFIXED_USER_HOME=$HOME_DIR build/fonts-check default redesigned -spotifyglass.redesign YES -size UICTContentSizeCategory$size 2> build/log || { cat build/log; result=1; }
done
echo "default, native"
CFFIXED_USER_HOME=$HOME_DIR build/fonts-check default native -spotifyglass.redesign NO -size UICTContentSizeCategoryL 2> build/log || { cat build/log; result=1; }
# The imported font wins in the redesign too.
set_redesign=1
launch "Test Sans" TestSans-Regular TestSans-Bold '("TestSans.ttf", "TestSans-Bold.ttf")'
exit $result
