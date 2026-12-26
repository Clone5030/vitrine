#!/usr/bin/env bash
# Compiles the tweak's and the add-on's Objective-C and Swift against the iOS 26 SDK, which GitHub's builds and
# everybody on Xcode 26 use, on a Mac whose Xcode is newer: a name that only a later SDK has compiles here and nowhere else.
# Part of `make check`; 40 s on 18 cores, the first time after an Xcode update more, for Swift's modules. The headers are Mac Catalyst's, in the macOS 26 SDK that the Command Line
# Tools keep beside newer ones, or in the SDK that SDK26 names. Without one, or with Xcode 26 itself, it says so and passes.
#
# It only compiles, and it does not see:
#   what an older Swift compiler refuses in itself: `#if compiler(>=6.4)` counts as false here, as it is on GitHub
#   the Live Activity's extension, as Catalyst has no ActivityKit
#   a framework or a call that Catalyst lacks: such an error is named and does not count
#   whether a phone's iOS has what a declaration of ours promises: that is @available's to guard
# The build job of .github/workflows/checks.yml is the whole proof.
#   scripts/check-sdk.sh [file.m|file.x|file.swift ...]   from the repo's root; every file without one. JOBS at once (6).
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
WARNINGS=$(sed -n 's/^SG_WARNINGS := //p' tweak/Makefile)
[ -n "$WARNINGS" ] || { echo "sdk: no SG_WARNINGS in tweak/Makefile" >&2; exit 1; }
export SDK26 WORK WARNINGS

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
        -D__AEREGISTRY__ -D__DATETIMEUTILS__ -fobjc-arc -Wall -Werror $WARNINGS \
        -Wnullable-to-nonnull-conversion -Wno-error=nullable-to-nonnull-conversion -ferror-limit=0 -fno-color-diagnostics -fno-caret-diagnostics \
        -Itweak/Sources -I"$(dirname "$file")" -F"$THEOS/vendor/lib" -I"$THEOS/include" -I"$THEOS/vendor/include" \
        -DSG_VERSION='"0"' -DSG_DRIVER=1 ${extra[@]+"${extra[@]}"} "$source" > "$WORK/$name.log" 2>&1 && return
    grep -q 'error:' "$WORK/$name.log" || { cat "$WORK/$name.log"; return 1; }   # clang itself fell over
    grep 'error:.*not available on macCatalyst' "$WORK/$name.log" | sed 's/^/not counted, Catalyst only: /'
    ! grep 'error:' "$WORK/$name.log" | grep -v 'not available on macCatalyst'
}
export -f check

# The Swift files are one module, so they are read together.
check_swift() {
    local file copies=()
    [ $# -gt 0 ] || return 0
    for file in "$@"; do
        copies+=("$WORK/$(printf '%s' "$file" | tr / _)")
        sed -E 's/#if compiler\(>=(6\.([4-9]|[1-9][0-9])|[7-9]).*\)/#if false/' "$file" > "${copies[${#copies[@]}-1]}"
    done
    xcrun swiftc -typecheck -target arm64-apple-ios16.0-macabi -sdk "$SDK26" -Fsystem "$SDK26/System/iOSSupport/System/Library/Frameworks" \
        -I "$SDK26/System/iOSSupport/usr/lib/swift" -module-cache-path "${TMPDIR:-/tmp}/vitrine-sdk-swift" \
        -module-name spotifyglass -parse-as-library -continue-building-after-errors "${copies[@]}" > "$WORK/swift.log" 2>&1 && return
    grep -q '^/.*error:' "$WORK/swift.log" || { cat "$WORK/swift.log"; return 1; }
    grep '^/.*error:.*unavailable in Mac Catalyst' "$WORK/swift.log" | sed "s,$WORK/\([^:]*\).*,not counted\, Catalyst only: \1," | sort | uniq -c
    ! grep '^/.*error:' "$WORK/swift.log" | grep -v 'unavailable in Mac Catalyst' | sed "s,$WORK/,," | grep .
}

whole=$((! $#))
[ $# -gt 0 ] || while IFS= read -r file; do set -- "$@" "$file"; done \
    < <(find tweak/Sources addons/haptics \( -name '*.m' -o -name '*.x' -o -name '*.swift' \) ! -path '*/.theos/*' | sort)
swifts=() others=() status=0
for file in "$@"; do
    case $file in
        tweak/Sources/*.swift) swifts+=("$file") ;;
        *.swift) echo "sdk: not checked, only the Swift of tweak/Sources is: $file" ;;
        *) others+=("$file") ;;
    esac
done
# A Swift file alone lacks the module's others.
[ ${#swifts[@]} -eq 0 ] || check_swift $(find tweak/Sources -name '*.swift' | sort) & swiftly=$!
[ ${#others[@]} -eq 0 ] || printf '%s\n' "${others[@]}" | xargs -P "${JOBS:-6}" -I{} bash -c 'check "$1"' _ {} || status=1
wait $swiftly || status=1
nullable=0
find "$WORK" -name '*.log' -exec cat {} + > "$WORK/all"
[ "$whole" = 0 ] || { mkdir -p out && cp "$WORK/all" out/nullable.log; }   # for check-nullable.py --fixed
python3 scripts/check-nullable.py "$WORK/all" || nullable=1
if [ $status = 0 ]; then
    echo "sdk: $((${#swifts[@]} + ${#others[@]})) files compile with the headers of $(basename "$SDK26")"
else
    echo "sdk: these do not compile with the iOS 26 SDK that GitHub builds with. Declare a name it lacks in the file, as" >&2
    echo "sdk: Shared/Navigation/SafariLinks.m and Redesigned/Navbar/TabBarSystem.x do, behind their @available; in Swift," >&2
    echo "sdk: put it in #if compiler(>=6.4), as Shared/LyricsTranslation/OnDeviceTranslation.swift does." >&2
    echo "sdk: One that ends in [-Werror,...] is a warning of SG_WARNINGS in tweak/Makefile" >&2
    exit 1
fi
exit $nullable
