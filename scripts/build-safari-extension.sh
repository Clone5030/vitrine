#!/usr/bin/env bash
# Builds the Safari extension that opens open.spotify.com links in the app (extension/SafariLinks), without an Xcode project.
#
#   scripts/build-safari-extension.sh <host Info.plist> <out dir>
#
# Writes <out dir>/VitrineSafariLinks.appex. TARGET=<triple> with SDK=iphonesimulator builds it for the simulator.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HOST_PLIST="${1:?usage: $0 <host Info.plist> <out dir>}"
OUT="${2:?usage: $0 <host Info.plist> <out dir>}"
NAME=VitrineSafariLinks
APPEX="$OUT/$NAME.appex"
SRC="$ROOT/extension/SafariLinks"

echo "==> building $NAME.appex"
rm -rf "$APPEX"
mkdir -p "$APPEX"
CC=(xcrun --sdk "${SDK:-iphoneos}" clang)
# Without Xcode, xcrun finds no iphoneos SDK, so the newest one in Theos's folder is named.
if ! xcrun --sdk "${SDK:-iphoneos}" --show-sdk-path >/dev/null 2>&1; then
  CC=(clang -isysroot "$(ls -d "${THEOS:-$HOME/theos}"/sdks/iPhoneOS*.sdk | sort -V | tail -1)")
fi
"${CC[@]}" -target "${TARGET:-arm64-apple-ios16.0}" -fobjc-arc -fapplication-extension -Os -framework Foundation \
  -Wl,-e,_NSExtensionMain -o "$APPEX/$NAME" "$SRC/Handler.m"

cp -R "$SRC/web/" "$APPEX"
for SIZE in 48 96 128 256 512; do
  sips -z $SIZE $SIZE "$ROOT/docs/icon.png" --out "$APPEX/icon-$SIZE.png" >/dev/null
done

sed -e "s/HOST_BUNDLE_ID/$(plutil -extract CFBundleIdentifier raw -o - "$HOST_PLIST")/" \
    -e "s/HOST_SHORT_VERSION/$(plutil -extract CFBundleShortVersionString raw -o - "$HOST_PLIST")/" \
    -e "s/HOST_VERSION/$(plutil -extract CFBundleVersion raw -o - "$HOST_PLIST")/" \
    "$SRC/Info.plist" > "$APPEX/Info.plist"
plutil -convert binary1 "$APPEX/Info.plist"
codesign -f -s - "$APPEX" >/dev/null 2>&1
echo "    $APPEX"
