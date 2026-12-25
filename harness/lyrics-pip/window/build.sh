#!/bin/sh
# build.sh <udid> [pictures|buttons|leaving|landscape|covers|stay|held]: builds main.m against this checkout's LyricsPiP.m for the
# simulator and runs that part (README.md) in the booted one named, which has to be an iPad: an iPhone simulator has no
# Picture in Picture. With no <udid> it builds only.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=${SRC:-$(cd "$HERE/../../../tweak/Sources" && pwd)}
APP=$HERE/build/LyricsPiPWindow.app
SDK=$(xcrun --sdk iphonesimulator --show-sdk-path)
rm -rf "$APP"; mkdir -p "$APP"
xcrun -sdk iphonesimulator clang -target arm64-apple-ios17.0-simulator -isysroot "$SDK" -fobjc-arc -g -O0 -Wall -I"$SRC" \
    "$HERE/main.m" "$HERE/../../scene.m" "$SRC/Shared/LyricsPiP/LyricsPiP.m" "$SRC/Shared/Player/PlayerVoice.m" "$SRC/Shared/LyricsPiP/SGLyricsPiPFrame.m" \
    "$SRC/Shared/LockScreenLyrics/SGLyricsClip.m" "$SRC/Shared/Lyrics/KaraokeTiming.m" "$SRC/Shared/Lyrics/KaraokeLines.m" \
    "$SRC/Shared/Lyrics/Romanise.m" "$SRC/Core/SGPrefs.m" "$SRC/Core/SGLog.m" \
    -framework UIKit -framework Foundation -framework AVFoundation -framework AVKit -framework CoreMedia -framework CoreVideo \
    -framework CoreImage -framework CoreText -framework CoreGraphics -framework QuartzCore -framework MediaPlayer \
    -framework Accelerate -framework NaturalLanguage \
    -o "$APP/LyricsPiPWindow"
cat > "$APP/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>LyricsPiPWindow</string>
<key>CFBundleIdentifier</key><string>com.vojta.lyricspipwindow</string>
<key>CFBundleName</key><string>LyricsPiPWindow</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>UIDeviceFamily</key><array><integer>1</integer><integer>2</integer></array>
<key>UIBackgroundModes</key><array><string>audio</string></array>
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
[ -n "$1" ] || { echo "built $APP"; exit 0; }
codesign -f -s - "$APP" >/dev/null 2>&1
xcrun simctl install "$1" "$APP"
xcrun simctl launch --terminate-running-process --console-pty "$1" com.vojta.lyricspipwindow $2 | {
passed=
while IFS= read -r line; do
    printf '%s\n' "$line"
    case $line in
        *"all passed"*) passed=1 ;;
        *"> leave"*) xcrun simctl launch "$1" com.apple.Preferences >/dev/null ;;
        *"> come back"*) xcrun simctl launch "$1" com.vojta.lyricspipwindow >/dev/null ;;
    esac
done
# `held` and `stay` say no such line: they stay up for a person to look at.
case $2 in held|stay) ;; *) [ -n "$passed" ] ;; esac
}
