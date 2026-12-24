#!/usr/bin/env bash
# The segment editor in a simulator app, against mock.py. Pass another checkout's tweak/Sources to run the
# same checks on its code.
#
#     ./build-sim.sh && xcrun simctl install <udid> build/SponsorBlockHarness.app
#     python3 mock.py 8123 --episode ep &
#     xcrun simctl launch --console-pty <udid> com.vitrine.sponsorblockharness http://127.0.0.1:8123
#
# With `show` after the address it opens the editor on a draft and stays, for a picture; add
# `-UIPreferredContentSizeCategoryName UICTContentSizeCategoryAccessibilityXXXL` for the largest text.
set -euo pipefail
cd "$(dirname "$0")"
SRC=${1:-../../tweak/Sources}
APP=build/SponsorBlockHarness.app
rm -rf "$APP"
mkdir -p "$APP"
cat > build/entitlements.plist <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>application-identifier</key><string>com.vitrine.sponsorblockharness</string>
</dict></plist>
PLIST
keychain=()
if [ -f "$SRC/Core/SGKeychain.m" ]; then keychain=("$SRC/Core/SGKeychain.m"); fi
xcrun -sdk iphonesimulator clang -target arm64-apple-ios17.0-simulator -fobjc-arc -g -Wall -Wno-deprecated-declarations -Wno-incomplete-implementation \
    -I"$SRC" -DSG_VERSION=\"harness\" sim.m ../scene.m \
    "$SRC"/Shared/SponsorBlock/{SGSponsorBlockEditor,SGSponsorBlockContribute,SGSponsorBlockAPI}.m "$SRC/Shared/AnimatedArtwork/SGCatalogStore.m" "$SRC/Core/SGFolderLimit.m" ${keychain[@]+"${keychain[@]}"} \
    -framework UIKit -framework Security -framework CoreGraphics -framework Foundation -Wl,-sectcreate,__TEXT,__entitlements,build/entitlements.plist \
    -o "$APP/SponsorBlockHarness"
cat > "$APP/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>SponsorBlockHarness</string>
<key>CFBundleIdentifier</key><string>com.vitrine.sponsorblockharness</string>
<key>CFBundleName</key><string>SponsorBlockHarness</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>UILaunchScreen</key><dict/>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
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
