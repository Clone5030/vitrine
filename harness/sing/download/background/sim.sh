#!/usr/bin/env bash
# Builds sim.m and runs it on a booted simulator, with iOS starting the app again: THEOS=~/theos ./sim.sh <udid> [own],
# with `own` for an app delegate that has the method already, as Spotify 9.2.10's has. It takes about
# half a minute, puts its app on screen for the first seconds and removes it at the end.
set -euo pipefail
cd "$(dirname "$0")"
OWN=${2:-} ID=com.vitrine.modelbackgroundsim
SRC=../../../../tweak/Sources OUT=../../build/background-sim
APP=$OUT/ModelBackgroundSim.app SDK=$(xcrun --sdk iphonesimulator --show-sdk-path)
rm -rf "$OUT"; mkdir -p "$APP"
"$THEOS/bin/logos.pl" -c generator=internal "$SRC/Shared/ModelDownload/SGModelBackground.x" > "$OUT/SGModelBackground.m"
xcrun -sdk iphonesimulator clang -target arm64-apple-ios17.0-simulator -fobjc-arc -g -O0 -isysroot "$SDK" ${2:+-DOWN} -Wall -Werror -Wno-deprecated-declarations \
    -I simshim -I "$SRC" -I "$SRC/Shared/ModelDownload" sim.m "$OUT/SGModelBackground.m" "$SRC/Shared/ModelDownload/SGModelStore.m" \
    -framework UIKit -framework Foundation -framework Network -o "$APP/ModelBackgroundSim"
U=${1:-}
[ -n "$U" ] || { echo "built; name a simulator to run it"; exit 0; }   # as scripts/check-harnesses.sh wants it
cat > "$APP/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>ModelBackgroundSim</string>
<key>CFBundleIdentifier</key><string>$ID</string>
<key>CFBundleName</key><string>ModelBackgroundSim</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>UILaunchScreen</key><dict/>
<key>UIApplicationSceneManifest</key><dict><key>UIApplicationSupportsMultipleScenes</key><false/>
<key>UISceneConfigurations</key><dict><key>UIWindowSceneSessionRoleApplication</key><array><dict>
<key>UISceneConfigurationName</key><string>Main</string><key>UISceneDelegateClassName</key><string>Scene</string></dict></array></dict></dict>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
</dict></plist>
PLIST
codesign -f -s - "$APP" 2> /dev/null
python3 server.py "$PWD/$OUT/requests" > "$OUT/port" &
SERVER=$!
trap 'kill $SERVER; xcrun simctl uninstall "$U" $ID' EXIT
until [ -s "$OUT/port" ]; do sleep 0.1; done
xcrun simctl install "$U" "$APP"
xcrun simctl launch "$U" $ID leave "http://127.0.0.1:$(cat "$OUT/port")/" 0.3
LOG=$(xcrun simctl get_app_container "$U" $ID data)/Documents/log.txt
for _ in $(seq 90); do sleep 1; grep -q "two in, nothing running" "$LOG" 2> /dev/null && break; done
cat "$LOG"; cat "$OUT/requests"
failed=0
check() { if eval "$2"; then echo "PASS $1"; else echo "FAIL $1"; failed=1; fi; }
check "iOS starts the app in the background with news of the download" 'grep -A9 "left at" "$LOG" | grep -q "launched in the background"'
check "it is told once, with both models in" '[ "$(grep -c "told iOS" "$LOG")" -eq 1 ]'
check "and nothing left running" 'grep -q "done: one in, two in, nothing running" "$LOG"'
check "each file is asked for once" '[ "$(cut -d" " -f1 "$OUT/requests" | sort | uniq -d | wc -l)" -eq 0 ] && [ "$(wc -l < "$OUT/requests")" -eq 3 ]'
check "another session's events are answered" 'grep -q "another session" "$LOG"'
check "by the app's own method, if it has one, and only them" '[ "$(grep "own method gets" "$LOG" | grep -vc com.spotify.other)" -eq 0 ] && [ "$(grep -c "own method gets com.spotify.other" "$LOG")" -eq "$([ -n "$OWN" ] && grep -c "launched" "$LOG" || echo 0)" ]'
[ $failed = 0 ] && echo "all passed" || { echo FAILED; exit 1; }
