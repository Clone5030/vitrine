#!/usr/bin/env bash
# Compiles the tweak's and the add-on's Objective-C against the headers of the iOS 26 SDK, which GitHub's builds and
# everybody on Xcode 26 use, on a Mac whose Xcode is newer: a name that only a later SDK has compiles here and nowhere else.
# Part of `make check`; 40 s on 18 cores. The headers are Mac Catalyst's, in the macOS 26 SDK that the Command Line
# Tools keep beside newer ones, or in the SDK that SDK26 names. Without one, or with Xcode 26 itself, it says so and passes.
#
# It only compiles, and it does not see:
#   Swift, whose compiler is another version too
#   a framework or a call that Catalyst lacks: such an error is named and does not count
#   whether a phone's iOS has what a declaration of ours promises: that is @available's to guard
# The build job of .github/workflows/checks.yml is the whole proof.
#   scripts/check-sdk.sh [file.m|file.x ...]   from the repo's root; every file without one. JOBS at once (6).
set -u
cd "$(dirname "$0")/.." || exit 1
skip() { echo "sdk: not checked against the iOS 26 SDK: $1"; exit 0; }

export THEOS=${THEOS:-$HOME/theos}
[ -x "$THEOS/bin/logos.pl" ] || skip "no Theos at $THEOS"
sdk=$(xcrun --sdk iphoneos --show-sdk-version 2>/dev/null) || skip "no Xcode"
[ "${sdk%%.*}" -gt 26 ] || skip "this Xcode builds with it ($sdk)"
SDK26=${SDK26:-$(find /Library/Developer/CommandLineTools/SDKs -maxdepth 1 -type d -name 'MacOSX26.*.sdk' 2>/dev/null | sort -V | tail -1)}
[ -d "$SDK26/System/iOSSupport" ] || skip "no macOS 26 SDK in the Command Line Tools; SDK26 can name one"

WORK=$(mktemp -d "${TMPDIR:-/tmp}/vitrine-sdk.XXXXXX") || exit 1
trap 'rm -rf "$WORK"' EXIT
export SDK26 WORK

# The flags of tweak/Makefile and Theos that decide what compiles. The two __ names keep out headers of the Mac's that
# take names of ours (keyWindow, shortDate).
check() {
    local file=$1 name source extra=()
    name=$(printf '%s' "$file" | tr / _) source=$file
    if [ "${file##*.}" = x ]; then
        source=$WORK/$name.m
        "$THEOS/bin/logos.pl" -c generator=internal "$file" > "$source" 2> "$WORK/$name.log" || { cat "$WORK/$name.log"; return 1; }
    fi
    case $file in
        */SGDSPCrossfeed.m) extra=(-isystem vendor/audio/libbs2b) ;;
        */SGDSPLiveprog.m) extra=(-isystem vendor/audio/wdl/eel2) ;;
    esac
    xcrun clang -fsyntax-only -target arm64-apple-ios16.0-macabi -isysroot "$SDK26" \
        -iframework "$SDK26/System/iOSSupport/System/Library/Frameworks" -isystem "$SDK26/System/iOSSupport/usr/include" \
        -D__AEREGISTRY__ -D__DATETIMEUTILS__ -fobjc-arc -Wall -Werror -ferror-limit=0 -fno-color-diagnostics -fno-caret-diagnostics \
        -Itweak/Sources -I"$(dirname "$file")" -F"$THEOS/vendor/lib" -I"$THEOS/include" -I"$THEOS/vendor/include" \
        -DSG_VERSION='"0"' -DSG_DRIVER=1 ${extra[@]+"${extra[@]}"} "$source" > "$WORK/$name.log" 2>&1 && return
    grep -q 'error:' "$WORK/$name.log" || { cat "$WORK/$name.log"; return 1; }   # clang itself fell over
    grep 'error:.*not available on macCatalyst' "$WORK/$name.log" | sed 's/^/not counted, Catalyst only: /'
    ! grep 'error:' "$WORK/$name.log" | grep -v 'not available on macCatalyst'
}
export -f check

[ $# -gt 0 ] || while IFS= read -r file; do set -- "$@" "$file"; done \
    < <(find tweak/Sources addons/haptics \( -name '*.m' -o -name '*.x' \) ! -path '*/.theos/*' | sort)
if printf '%s\n' "$@" | xargs -P "${JOBS:-6}" -I{} bash -c 'check "$1"' _ {}; then
    echo "sdk: $# files compile with the headers of $(basename "$SDK26")"
else
    echo "sdk: these do not compile with the iOS 26 SDK that GitHub builds with. Declare a name it lacks in the file, as" >&2
    echo "sdk: Shared/Navigation/SafariLinks.m and Redesigned/Navbar/TabBarSystem.x do, behind their @available" >&2
    exit 1
fi
