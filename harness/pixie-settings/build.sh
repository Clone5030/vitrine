#!/bin/sh
# build.sh: Pixie's settings pages with the look they take from Vitrine, beside a page of Vitrine's own (README.md).
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$HERE/../../tweak/Sources" && pwd)
PIXIE=$(cd "$HERE/../../vendor/vitrine-pixie/NativeDownloads" && pwd)
OUT="$HERE/build"; APP="$OUT/PixieSettingsHarness.app"
rm -rf "$OUT"; mkdir -p "$APP" "$OUT/o"
SDK=$(xcrun --sdk iphonesimulator --show-sdk-path)
CC="xcrun -sdk iphonesimulator clang -target arm64-apple-ios17.0-simulator -isysroot $SDK -fobjc-arc -g -O0"
PIXIE_INCLUDES="-I$PIXIE/src -I$PIXIE/src/Public -I$PIXIE/src/Generated -I$PIXIE/src/UI -I$PIXIE/src/Library -I$PIXIE/src/Export -I$PIXIE/src/Artwork -I$PIXIE/src/Devices -I$PIXIE/src/Spotify -I$PIXIE/src/Playlists -I$PIXIE/src/Diagnostics"

"${THEOS:-$HOME/theos}/bin/logos.pl" -c generator=internal "$SRC/Settings/SGGlassSwitch.x" > "$OUT/SGGlassSwitch.m"
for f in UI/PixieManagerSettings UI/PixiePageController UI/Localization UI/ArtistDownloadComponents \
         Library/OfflineLibraryUI Library/OfflineLibraryChrome Library/OfflineLibraryProgress; do
    $CC $PIXIE_INCLUDES -w -c "$PIXIE/src/$f.m" -o "$OUT/o/$(basename $f).o"
done
# Its dlsym goes through the harness, which can say that Vitrine has none of the names (main.m, "alone").
$CC $PIXIE_INCLUDES -Wall -Werror -Ddlsym=HarnessSymbol -c "$PIXIE/src/UI/VitrineLook.m" -o "$OUT/o/VitrineLook.o"
$CC $PIXIE_INCLUDES -Wall -Werror -Wno-incomplete-implementation -c "$HERE/pixie-stubs.m" -o "$OUT/o/pixie-stubs.o"

$CC -I"$SRC" -I"$SRC/Settings" -I"$PIXIE/src/UI" -Wall -Werror -Wno-deprecated-declarations \
    "$HERE/main.m" "$HERE/../app-stubs.m" "$HERE/../scene.m" "$OUT"/o/*.o "$OUT/SGGlassSwitch.m" \
    "$SRC"/Settings/SGPage.m "$SRC"/Settings/SGPageStyle.m "$SRC"/Settings/SGRestartBar.m "$SRC"/Settings/SGModPage.m \
    "$SRC"/Settings/SGPictureCell.m "$SRC"/Settings/SGGlowSwitch.m \
    "$SRC"/Core/SGLog.m "$SRC"/Core/SGPrefs.m "$SRC"/Core/SGViewTree.m "$SRC"/Core/SGGlass.m "$SRC"/Core/SGLegacyGlass.m \
    "$SRC"/Core/SGGlassTouch.m "$SRC"/Core/SGGlassThumb.m "$SRC"/Core/SGFlagForce.m "$SRC"/Core/SGUIMode.m \
    -framework UIKit -framework QuartzCore -framework CoreGraphics -framework CoreImage -framework Foundation -framework Accelerate \
    -o "$APP/PixieSettingsHarness"

cat > "$APP/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>PixieSettingsHarness</string>
<key>CFBundleIdentifier</key><string>com.vitrine.pixiesettingsharness</string>
<key>CFBundleName</key><string>PixieSettingsHarness</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>UILaunchScreen</key><dict/>
<key>UIApplicationSceneManifest</key><dict>
  <key>UIApplicationSupportsMultipleScenes</key><false/>
  <key>UISceneConfigurations</key><dict>
    <key>UIWindowSceneSessionRoleApplication</key><array><dict>
      <key>UISceneConfigurationName</key><string>Default</string>
      <key>UISceneDelegateClassName</key><string>SGRHarnessScene</string>
    </dict></array>
  </dict>
</dict>
</dict></plist>
PLIST
echo "built $APP"
