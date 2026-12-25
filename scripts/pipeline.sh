#!/usr/bin/env bash
# Builds the spotifyglass tweak and injects it (plus FLEX) into a decrypted Spotify IPA.
#
#   scripts/pipeline.sh <decrypted.ipa> [-o out.ipa] [--no-flex] [--install] [--name N] [--icon P.png] [--keep-watch] [--pixie] [--clover [--shaders pack.zip]] [--eevee-icons] [--safari-links]
#   (or: make build / make install)
#
# --keep-watch keeps Spotify's Apple Watch app, untested. Only its arm64 build is decrypted in an IPA dumped on an
# iPhone (the arm64_32 one older Watches run stays encrypted and is taken out), so it can only run on a Watch from
# Series 9 and Ultra 2 on. Its companion key names com.spotify.client until it is signed: the signer has to rename
# it and the Watch app's ids to the signing App ID, and sign the Watch app with a profile of its own that covers
# the Watch.
#
# Every icons/NAME.png becomes an alternate icon (icons/README.md). --eevee-icons adds EeveeSpotify's (docs/eevee-icons.md).
# --shaders puts a shader pack of yours in the app, for Clover to import at its first start (docs/clover.md).
# --safari-links adds the Safari extension that opens Spotify links in the app (docs/safari-links.md).
#
# --install hands the result to install.sh (sign with your certificate, push to the plugged-in iPhone).
#
# The IPA is yours to supply: drop a decrypted Spotify .ipa in ipa/ and the Makefile finds it (find-ipa.sh).
#
# Needs: Theos in $THEOS (default ~/theos), an iPhoneOS 26+ SDK from the selected Xcode or in $THEOS/sdks,
# gmake, ldid, xz (brew) and cyan (uv tool install "cyan @ git+https://github.com/asdfzxcvbn/pyzule-rw").
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
THEOS="${THEOS:-$HOME/theos}"
FLEX_DEB="$ROOT/vendor/com.hopeless.autoflex_0.0.1_iphoneos-arm.deb"
# The bundle id is left alone by default, the way EeveeSpotify and the YouTube mods leave it. Rewriting
# it only works when it ends up equal to the App ID of the profile that signs the IPA, and this build
# has no idea what that profile will be -- it is picked later, in Feather or whatever else the person
# signing uses. A mismatched pair still installs, but MediaRemote launches the now playing app by its
# application-identifier entitlement, so tapping the lock screen card asks for a bundle that does not
# exist and nothing opens. Set BUNDLE_ID only if you know it matches your App ID; scripts/install.sh
# reads that App ID out of the profile and can do it safely.
BUNDLE_ID="${BUNDLE_ID:-}"
mkdir -p "$ROOT/out"

IN="" OUT="" WITH_FLEX=1 INSTALL=0 NAME="" ICON="" KEEP_WATCH="" PIXIE=0 CLOVER=0 SHADERS="" EEVEE_ICONS="" SAFARI_LINKS=0
while [ $# -gt 0 ]; do
  case "$1" in
    -o) OUT="$2"; shift 2 ;;
    --name) NAME="$2"; shift 2 ;;
    --icon) ICON="$2"; shift 2 ;;
    --no-flex) WITH_FLEX=0; shift ;;
    --install) INSTALL=1; shift ;;
    --pixie) PIXIE=1; shift ;;
    --clover) CLOVER=1; shift ;;
    --shaders) SHADERS="$2"; shift 2 ;;
    --eevee-icons) EEVEE_ICONS="$ROOT/out/.eevee-icons"; shift ;;
    --safari-links) SAFARI_LINKS=1; shift ;;
    --keep-watch) KEEP_WATCH=1; shift ;;
    -h|--help) sed -n '2,17p' "$0"; exit 0 ;;
    *) IN="$1"; shift ;;
  esac
done
[ -n "$IN" ] || { echo "no IPA: put a decrypted Spotify .ipa in ipa/, or pass one (make build IPA=path.ipa)" >&2; exit 1; }
[ -f "$IN" ] || { echo "no such file: $IN" >&2; exit 1; }

need() { command -v "$1" >/dev/null 2>&1 || { echo "missing $1 -> $2" >&2; exit 1; }; }
need gmake "brew install make"
need ldid "brew install ldid"
need lzma "brew install xz"
need cyan "uv tool install 'cyan @ git+https://github.com/asdfzxcvbn/pyzule-rw'"
{ ls -d "$THEOS"/sdks/iPhoneOS*.sdk "$(xcode-select -p 2>/dev/null)"/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS*.sdk 2>/dev/null || true; } \
  | grep -qE 'iPhoneOS(2[6-9]|[3-9][0-9])\.' \
  || { echo "no iPhoneOS 26+ SDK: xcode-select an Xcode 26 or newer, or put the SDK in $THEOS/sdks" >&2; exit 1; }
# cyan skips -k with only a warning when its environment has no Pillow.
if [ -n "$ICON" ]; then
  [ -f "$ICON" ] || { echo "no such icon: $ICON" >&2; exit 1; }
  "$(dirname "$(readlink -f "$(command -v cyan)")")/python" -c 'import PIL' 2>/dev/null \
    || { echo "cyan has no Pillow for --icon -> uv tool install --force --with pillow 'cyan @ git+https://github.com/asdfzxcvbn/pyzule-rw'" >&2; exit 1; }
fi

if [ -n "$SHADERS" ]; then
  # A line that starts with ::error:: is shown on the page of a GitHub run.
  pack_error() { echo "${GITHUB_ACTIONS:+::error::}shader pack: $1" >&2; exit 1; }
  [ "$CLOVER" = 1 ] || pack_error "it needs Clover. Add CLOVER=1 (--clover), or leave the pack out."
  [ -f "$SHADERS" ] || pack_error "no such file: $SHADERS"
  # The app never writes outside its import folder. A pack that asks for it is not one to build in.
  PACK_STATUS=0
  PACK_NAMES="$(unzip -Z1 "$SHADERS" 2>/dev/null)" || PACK_STATUS=$?
  [ "$PACK_STATUS" -le 1 ] && [ -n "$PACK_NAMES" ] || pack_error "not a ZIP, or an empty one"
  ! grep -qE '^[/\\]|^[A-Za-z]:|(^|[/\\])\.\.([/\\]|$)' <<<"$PACK_NAMES" || pack_error "a file in it has a path that leaves its folder"
  # The import the app does, with its limits, run here on the Mac in a temporary folder.
  echo "==> trying the import of the shader pack"
  # It can name a file of the pack, and GitHub's runner takes "::" and "##[" in a line for a command.
  PACK_REPORT="$("$ROOT/harness/clover-pack/build.sh" "$SHADERS" 2>&1 | LC_ALL=C tr -d '\r' | LC_ALL=C sed 's/:::*/:/g; s/##\[/[/g')" || pack_error "$(tail -1 <<<"$PACK_REPORT")"
  LC_ALL=C sed 's/^/    /' <<<"$PACK_REPORT"
fi

APP_DIR="$(unzip -Z1 "$IN" | grep -oE '^Payload/[^/]+\.app/' | sort -u | head -1 || true)"
[ -n "$APP_DIR" ] || { echo "no Payload/*.app in $IN" >&2; exit 1; }
SPOTIFY_VERSION="$(unzip -p "$IN" "${APP_DIR}Info.plist" > "$ROOT/out/.info.plist" && plutil -extract CFBundleShortVersionString raw -o - "$ROOT/out/.info.plist")"
rm -f "$ROOT/out/.info.plist"
# The name carries the mod's version, not Spotify's: it is the one the About page shows and the one
# worth telling builds apart by. version.txt is read the way tweak/Makefile reads it, so a build from
# a fork left behind by a release is named for the version it really is.
MOD_VERSION="$(cat "$ROOT/version.txt" 2>/dev/null || true)"
: "${MOD_VERSION:=0.0.0}"
OUT="${OUT:-$ROOT/out/vitrine-$MOD_VERSION.ipa}"
echo "==> Vitrine $MOD_VERSION on Spotify $SPOTIFY_VERSION -> $OUT"
# The IPA is patched in several steps under a hidden name, so a failed step leaves none for make quick to pick up.
FINAL="$OUT"
OUT="$(dirname "$FINAL")/.partial-$(basename "$FINAL")"
if [ "$PIXIE" = 1 ]; then
  # Checked before the long build; the injected IPA keeps this executable's UUID, so the build reuses the profile.
  PIXIE_TOOLS="$ROOT/vendor/vitrine-pixie/NativeDownloads/tools"
  PIXIE_PROFILE="$ROOT/out/.pixie-target.json"
  PIXIE_GENERIC=0
  # A Spotify build with no target profile can still get Pixie 1.5: its patches are found by code shape, and
  # only export and the profile's diagnostics need a profile. That is used only when select_target.py says no
  # profile exists (exit 3, not a crash). Each patch checks its own shape and skips with a warning when it is not found.
  PIXIE_STATUS=0
  PIXIE_REASON="$(python3 "$PIXIE_TOOLS/select_target.py" "$IN" --profile-out "$PIXIE_PROFILE" 2>&1 >/dev/null)" || PIXIE_STATUS=$?
  if [ "$PIXIE_STATUS" != 0 ]; then
    rm -f "$PIXIE_PROFILE"
    if [ "$PIXIE_STATUS" != 3 ]; then
      printf '%s\n' "$PIXIE_REASON" >&2
      echo "Pixie target selection failed for Spotify $SPOTIFY_VERSION" >&2; exit 1
    fi
    PIXIE_GENERIC=1
    echo "==> no Pixie target profile for Spotify $SPOTIFY_VERSION; Pixie will be built by code shape, without export"
  fi
fi

if [ "$CLOVER" = 1 ]; then
  # Also before the long build: Rust may be missing, or a declaration Clover uses may have changed.
  echo "==> building Clover"
  CLOVER_DYLIB="$ROOT/out/Shaders.dylib"
  "$ROOT/vendor/clover/build.sh" "$CLOVER_DYLIB"
fi

# Before the long build too, since it needs the network.
[ -z "$EEVEE_ICONS" ] || "$ROOT/scripts/eevee-icons.sh" "$EEVEE_ICONS"

# The flag table is generated rather than committed, so it always matches the IPA being built: again whenever
# the Spotify it was read from (its first line) is not this one.
FLAG_LIST="$ROOT/tweak/Sources/Shared/Flags/SGFlagList.m"
if ! head -1 "$FLAG_LIST" 2>/dev/null | grep -qF "from Spotify $SPOTIFY_VERSION."; then
  echo "==> extracting the flag table for Spotify $SPOTIFY_VERSION (about 40 s)"
  "$ROOT/scripts/extract-flags.py" "$IN"
fi

echo "==> building tweak"
export THEOS
# Theos resolves its toolchain through `xcrun -sdk iphoneos`, which needs full Xcode. With only the
# Command Line Tools installed, name the tools directly instead.
if ! xcrun -sdk iphoneos --find clang >/dev/null 2>&1; then
  export TARGET_CC=clang TARGET_CXX=clang++ TARGET_LD=clang++ \
         TARGET_STRIP=strip TARGET_LIPO=lipo TARGET_CODESIGN_ALLOCATE=codesign_allocate TARGET_LIBTOOL=libtool
fi
# Theos builds its Swift support tools only at MAKELEVEL 0, and `make release` hands this script MAKELEVEL 1.
# A build with FLEX carries the phone driver too (tweak/Makefile, SG_DRIVER); --no-flex leaves it out.
env -u MAKELEVEL gmake -C "$ROOT/tweak" clean package SG_DRIVER="$WITH_FLEX" >/dev/null
TWEAK_DEB="$(ls -t "$ROOT"/tweak/packages/*.deb | head -1)"
echo "    $TWEAK_DEB"

FILES=("$TWEAK_DEB")
[ "$WITH_FLEX" = 1 ] && FILES+=("$FLEX_DEB")
[ "$PIXIE" = 0 ] || "$ROOT/scripts/check-pixie.py" "$ROOT/tweak/.theos/obj/spotifyglass.dylib"
if [ "$CLOVER" = 1 ]; then
  "$ROOT/scripts/check-clover.py" "$ROOT/tweak/.theos/obj/spotifyglass.dylib"
  FILES+=("$CLOVER_DYLIB")
fi

# The Live Activity (Shared/LiveActivity) draws in a widget extension of its own.
if xcrun --sdk iphoneos --find swiftc >/dev/null 2>&1; then
  EXT_DIR="$ROOT/out/extension"
  unzip -p "$IN" "${APP_DIR}Info.plist" > "$ROOT/out/.info.plist"
  "$ROOT/scripts/build-extension.sh" "$ROOT/out/.info.plist" "$EXT_DIR"
  rm -f "$ROOT/out/.info.plist"
  FILES+=("$EXT_DIR/SpotifyGlassLiveActivity.appex")
else
  echo "==> no Xcode selected: building without the Live Activity extension"
fi

if [ "$SAFARI_LINKS" = 1 ]; then
  unzip -p "$IN" "${APP_DIR}Info.plist" > "$ROOT/out/.info.plist"
  "$ROOT/scripts/build-safari-extension.sh" "$ROOT/out/.info.plist" "$ROOT/out/extension"
  rm -f "$ROOT/out/.info.plist"
  FILES+=("$ROOT/out/extension/VitrineSafariLinks.appex")
fi

# Spotify's widget reads what the app writes through App Group suites the re-signed IPA is not entitled
# to, and Siri reads the login from a keychain group it is not entitled to either; this dylib, loaded by
# the app and its extensions, puts them all on groups the signature does have.
echo "==> building the App Group shim"
GROUPS_DYLIB="$ROOT/out/SpotifyGlassAppGroups.dylib"
# Without Xcode, xcrun finds no iphoneos SDK, so the newest one in Theos's folder is named.
SHIM_CC=(xcrun --sdk iphoneos clang)
if ! xcrun --sdk iphoneos --show-sdk-path >/dev/null 2>&1; then
  SHIM_CC=(clang -isysroot "$(ls -d "$THEOS"/sdks/iPhoneOS*.sdk | sort -V | tail -1)")
fi
"${SHIM_CC[@]}" -target arm64-apple-ios16.0 -dynamiclib -fobjc-arc -Os -framework Foundation -framework Security \
  -install_name @rpath/SpotifyGlassAppGroups.dylib -o "$GROUPS_DYLIB" "$ROOT/extension/AppGroups/AppGroups.m"
FILES+=("$GROUPS_DYLIB")

# A key in plist/ replaces Spotify's own of that name, so the Bonjour services Connect discovery
# (Shared/Connect) browses go in after the ones Spotify lists, and Spotify's own local network wording
# is kept where it has one. The Safari extension opens the app through a scheme of its own, added the same way.
OVERLAY="$ROOT/out/.overlay.plist"
unzip -p "$IN" "${APP_DIR}Info.plist" > "$ROOT/out/.info.plist"
python3 - "$ROOT/plist/liquid-glass.plist" "$ROOT/out/.info.plist" "$OVERLAY" "$SAFARI_LINKS" <<'PY'
import plistlib, sys
with open(sys.argv[1], 'rb') as f: overlay = plistlib.load(f)
with open(sys.argv[2], 'rb') as f: app = plistlib.load(f)
services = list(app.get('NSBonjourServices', []))
services += [s for s in overlay.get('NSBonjourServices', []) if s not in services]
overlay['NSBonjourServices'] = services
if app.get('NSLocalNetworkUsageDescription'): overlay.pop('NSLocalNetworkUsageDescription', None)
if sys.argv[4] == '1':
    overlay['CFBundleURLTypes'] = app.get('CFBundleURLTypes', []) + [{'CFBundleURLName': 'vitrine', 'CFBundleURLSchemes': ['vitrine']}]
with open(sys.argv[3], 'wb') as f: plistlib.dump(overlay, f)
PY
rm -f "$ROOT/out/.info.plist"

echo "==> injecting"
# -w drops the Watch app: its companion-app key would still name com.spotify.client and block the install.
WATCH=(-w)
[ -n "$KEEP_WATCH" ] && WATCH=()
cyan -i "$IN" -o "$OUT" -f "${FILES[@]}" -l "$OVERLAY" ${BUNDLE_ID:+-b "$BUNDLE_ID"} ${NAME:+-n "$NAME"} ${ICON:+-k "$ICON"} ${WATCH[@]+"${WATCH[@]}"} -s -u --overwrite
rm -f "$OVERLAY"

if [ -n "$KEEP_WATCH" ]; then
  echo "==> keeping the Watch app, its arm64 build only (untested)"
  PATCH="$(mktemp -d)"
  OUT_ABS="$(cd "$(dirname "$OUT")" && pwd)/$(basename "$OUT")"
  (cd "$PATCH" && unzip -q "$OUT_ABS" "${APP_DIR}Watch/*")
  # The arm64_32 build is still encrypted with the App Store's DRM and could never run; the DRM records go too.
  find "$PATCH/${APP_DIR}Watch" -type f -perm -u+x | while read -r bin; do
    if lipo -archs "$bin" 2>/dev/null | grep -qw arm64_32; then lipo -remove arm64_32 "$bin" -output "$bin"; fi
  done
  find "$PATCH/${APP_DIR}Watch" -type d -name SC_Info -prune -exec rm -rf {} +
  zip -q -d "$OUT_ABS" "${APP_DIR}Watch/*" >/dev/null
  (cd "$PATCH" && zip -q -r "$OUT_ABS" "${APP_DIR}Watch")
  rm -rf "$PATCH"
fi
# The widget reads the App Group suites; Siri (IntentsExtension) and the notification service sign in
# with the credentials the app keeps in the keychain (extension/AppGroups/AppGroups.m, issue #60).
PATCH="$(mktemp -d)"
EXT_BINS=()
for EXT in WidgetExtension IntentsExtension NotificationServiceExtension; do
  echo "==> loading the App Group shim in $EXT"
  EXT_BIN="${APP_DIR}PlugIns/$EXT.appex/$EXT"
  if unzip -l "$OUT" "$EXT_BIN" >/dev/null 2>&1; then
    unzip -q "$OUT" "$EXT_BIN" -d "$PATCH"
    "$ROOT/scripts/insert-dylib.py" "$PATCH/$EXT_BIN" @rpath/SpotifyGlassAppGroups.dylib
    # Fakesigned again with its own entitlements, the way cyan -s left it, for TrollStore.
    ldid -e "$PATCH/$EXT_BIN" > "$PATCH/ents.plist"
    ldid -S"$PATCH/ents.plist" "$PATCH/$EXT_BIN"
    EXT_BINS+=("$EXT_BIN")
  else
    echo "    no $EXT.appex in this IPA"
  fi
done
# One zip pass: each update rewrites the whole IPA.
if [ ${#EXT_BINS[@]} -gt 0 ]; then
  OUT_ABS="$(cd "$(dirname "$OUT")" && pwd)/$(basename "$OUT")"
  (cd "$PATCH" && zip -q "$OUT_ABS" "${EXT_BINS[@]}")
fi
rm -rf "$PATCH"

if ls "$ROOT"/icons/*.png >/dev/null 2>&1; then
  PATCH="$(mktemp -d)"
  unzip -q "$OUT" "${APP_DIR}Info.plist" -d "$PATCH"
  "$ROOT/scripts/add-icons.sh" "$PATCH/$APP_DIR" ${EEVEE_ICONS:+"$EEVEE_ICONS"}
  OUT_ABS="$(cd "$(dirname "$OUT")" && pwd)/$(basename "$OUT")"
  (cd "$PATCH" && zip -q -r "$OUT_ABS" "$APP_DIR")
  rm -rf "$PATCH"
fi

# Music Haptics > Everywhere plays outside Spotify through an add-on in SpringBoard (addons/haptics), which a jailbroken
# phone installs with its package manager. Its .deb goes inside Spotify.app, where the Vibrations page hands it to Sileo
# or Filza (Shared/Haptics/SGHapticRelay.h): the add-on is installed from the app, and nowhere else.
echo "==> building Vitrine Addon"
env -u MAKELEVEL gmake -C "$ROOT/addons/haptics" clean package THEOS_PACKAGE_SCHEME=rootless >/dev/null
ADDON_DEB="$(ls -t "$ROOT"/addons/haptics/packages/*.deb | head -1)"
PATCH="$(mktemp -d)"
mkdir -p "$PATCH/$APP_DIR"
cp "$ADDON_DEB" "$PATCH/${APP_DIR}VitrineAddon.deb"
if [ -n "$SHADERS" ]; then
  # Clover imports a pack once, and knows it by this name (CloverInstallBundledPack).
  mkdir "$PATCH/${APP_DIR}CloverPack"
  cp "$SHADERS" "$PATCH/${APP_DIR}CloverPack/$(shasum -a 256 "$SHADERS" | cut -c1-32).zip"
fi
OUT_ABS="$(cd "$(dirname "$OUT")" && pwd)/$(basename "$OUT")"
(cd "$PATCH" && zip -q -r "$OUT_ABS" "$APP_DIR")
rm -rf "$PATCH"
echo "    $ADDON_DEB"

if [ -n "${EXT_DIR:-}" ]; then
  echo "==> adding the Live Activity intents to Spotify's App Intents metadata"
  "$ROOT/scripts/merge-appintents.py" "$OUT" "$APP_DIR" "$EXT_DIR/app/Metadata.appintents"
fi

if [ "$PIXIE" = 1 ]; then
  echo "==> applying Pixie to Spotify $SPOTIFY_VERSION"
  PIXIE_OUT="$(mktemp "${OUT}.pixie.XXXXXXXX")"
  rm -f "$PIXIE_OUT"
  if [ "$PIXIE_GENERIC" = 1 ]; then
    PIXIE_BUILD=(python3 "$PIXIE_TOOLS/build_vitrine_9190.py" "$OUT" --generic --output "$PIXIE_OUT")
  else
    PIXIE_BUILD=(env PIXIE_TARGET_PROFILE="$PIXIE_PROFILE" python3 "$PIXIE_TOOLS/build_vitrine_9190.py" "$OUT" --output "$PIXIE_OUT")
  fi
  if ! "${PIXIE_BUILD[@]}"; then
    # The IPA without Pixie would carry the name asked for one with it.
    rm -f "$PIXIE_OUT" "$OUT" "$PIXIE_PROFILE"
    echo "Pixie could not be applied; no IPA was written" >&2
    exit 1
  fi
  mv -f "$PIXIE_OUT" "$OUT"
  rm -f "$PIXIE_PROFILE"
fi
mv -f "$OUT" "$FINAL"
OUT="$FINAL"
echo "==> done: $OUT"
[ "$INSTALL" = 1 ] && exec "$ROOT/scripts/install.sh" "$OUT"
exit 0
