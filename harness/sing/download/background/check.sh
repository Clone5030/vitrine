#!/usr/bin/env bash
# Builds main.m as a Mac app (a background session belongs to a bundle) and runs it launch after launch against server.py.
# No network. Files go to an empty home of its own. Exits non-zero when a check fails.
#   harness/sing/download/background/check.sh
set -euo pipefail
cd "$(dirname "$0")"
SRC=../../../../tweak/Sources OUT=../../build/background
SDK=$(xcrun --sdk macosx --show-sdk-path)
APP=$OUT/ModelBackground.app/Contents
rm -rf "$OUT"; mkdir -p "$APP/MacOS"
cat > "$APP/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.vitrine.modelbackgroundharness</string>
<key>CFBundleExecutable</key><string>background</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
</dict></plist>
PLIST
xcrun clang -fobjc-arc -O1 -g -Wall -Werror -target arm64-apple-macos15.0 -isysroot "$SDK" -I ../shim -I "$SRC" \
    main.m "$SRC/Shared/ModelDownload/SGModelStore.m" -framework Foundation -framework Network -o "$APP/MacOS/background"
codesign -f -s - "$OUT/ModelBackground.app" 2> /dev/null

HOME_DIR=$(mktemp -d) LOG=$OUT/requests
python3 server.py "$PWD/$LOG" > "$OUT/port" &
SERVER=$!
failed=0
run() { echo "-- $*"; CFFIXED_USER_HOME=$HOME_DIR "$APP/MacOS/background" "$1" "$REPO" "${@:2}" || failed=1; }
trap 'run empty > /dev/null 2>&1 || true; kill $SERVER; rm -rf "$HOME_DIR"' EXIT
until [ -s "$OUT/port" ]; do sleep 0.1; done
REPO=http://127.0.0.1:$(cat "$OUT/port")/
asked() { # asked <path> <times>: how often the server was asked for a file since the check began
    local times; times=$(grep -c "^$1 " "$LOG" || true)
    if [ "$times" = "$2" ]; then echo "PASS $1 was asked for $2 time(s)"; else echo "FAIL $1 was asked for $times time(s), not $2"; failed=1; fi
}
begin() { echo "== $1"; run empty > /dev/null; sleep 0.5; : > "$LOG"; }

begin "closed, and opened again while the file comes in"
run leave 0.3 0; sleep 1; run open 0.3; sleep 0.3
asked one/weights/big 1

begin "closed, and started by iOS once both models are in"
run leave 0.3; sleep 9; run events 1; sleep 0.3
asked one/weights/big 1; asked two/big 1

begin "opened by the listener after the file is in, iOS not having started the app"
run leave 0.3 0; sleep 8; run open 0; sleep 0.3
asked one/weights/big 1

begin "paused after a relaunch"
run leave 0.2 0; run stop 0.4; run paused; sleep 0.3
if grep -q "^one/weights/big [1-9]" "$LOG"; then echo "PASS the server was asked for the rest alone"; else echo "FAIL the file started over"; failed=1; fi

begin "closed between the two models"
run between; sleep 0.3
asked one/weights/big 0; asked two/big 1

begin "another model chosen before the launch"
run leave 0.2 0; run other; sleep 0.5
if [ "$(awk '$1 == "one/weights/big" { print ($3 < 24000000) }' "$LOG")" = 1 ]; then echo "PASS and its request ends"; else echo "FAIL its request went on"; failed=1; fi

begin "events with nothing to pick up"
run events 0
[ $failed = 0 ] && echo "all passed" || { echo FAILED; exit 1; }
