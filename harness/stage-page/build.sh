#!/bin/sh
# Builds the Stage page harness for the simulator: Shared/Sing's settings and drawing, the Settings/
# framework as they are in the tweak, stubs.m for Sing's state and the head's motion.
set -e
SRC=$(cd "$(dirname "$0")/../../tweak/Sources" && pwd)
OUT=$(dirname "$0")/build
rm -rf "$OUT"; mkdir -p "$OUT/StagePageHarness.app"

SDK=$(xcrun --sdk iphonesimulator --show-sdk-path)
xcrun -sdk iphonesimulator clang -target arm64-apple-ios17.0-simulator -fobjc-arc -g -O0 -DSG_HARNESS=1 \
    -I"$SRC" -isysroot "$SDK" -Wall -Werror -Wno-deprecated-declarations \
    "$(dirname "$0")/main.m" "$(dirname "$0")/stubs.m" "$(dirname "$0")/../scene.m" \
    "$SRC"/Shared/Sing/SingSettings.m "$SRC"/Shared/Sing/SGSingCache.m "$SRC"/Shared/Sing/SGSingCard.m "$SRC"/Shared/Sing/SGSingModelPicker.m "$SRC"/Shared/ModelDownload/SGModelPicker.m "$SRC"/Shared/ModelDownload/SGModelStore.m "$SRC"/Shared/Sing/StageSettings.m "$SRC"/Shared/Sing/SGStageView.m "$SRC"/Shared/Sing/SGStageArt.m "$SRC"/Shared/Sing/SGSingStage.m "$SRC"/Core/SGGlass.m "$SRC"/Core/SGBackdropLuma.m "$SRC"/Core/SGLegacyGlass.m "$SRC"/Core/SGGlassTouch.m \
    "$SRC"/Shared/Player/SGLastTrack.m "$SRC"/Settings/SGMarquee.m \
    "$SRC"/Settings/SGPage.m "$SRC"/Settings/SGPageStyle.m "$SRC"/Settings/SGRestartBar.m "$SRC"/Settings/SGModPage.m "$SRC"/Settings/SGPictureCell.m "$SRC"/Settings/SGGlowSwitch.m \
    "$SRC"/Core/SGLanguage.m "$SRC"/Core/Languages/*.m "$SRC"/Core/SGLog.m "$SRC"/Core/SGPrefs.m "$SRC"/Core/SGViewTree.m "$SRC"/Core/SGFlagForce.m "$SRC"/Core/SGUIMode.m \
    -framework UIKit -framework QuartzCore -framework CoreGraphics -framework CoreText -framework CoreMotion -framework AVFAudio -framework Foundation -framework Network -framework Metal -lz \
    -o "$OUT/StagePageHarness.app/StagePageHarness"

cat > "$OUT/StagePageHarness.app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>StagePageHarness</string>
<key>CFBundleIdentifier</key><string>com.vojta.stagepageharness</string>
<key>CFBundleName</key><string>StagePageHarness</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>UIUserInterfaceStyle</key><string>Dark</string>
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
echo "built $OUT/StagePageHarness.app"
