#!/usr/bin/env bash
# Runs the harnesses under harness/, so a source file that gains a dependency is not found weeks later by a harness
# that no longer links. Needs a Mac, Xcode and THEOS. It fails when one fails. There are two lists, told apart by what a
# script compiles for, so neither is kept by hand:
#   checks    build for the Mac, run there and exit with their failures: each *.sh and check.py that is not an app
#   apps      the *.sh that build for iphonesimulator. They only build here; a person installs and drives them
#   scripts/check-harnesses.sh                 the checks
#   scripts/check-harnesses.sh --apps          the apps: before a release, and after a change to what one compiles
#   scripts/check-harnesses.sh --all           both
#   scripts/check-harnesses.sh prefs lyrics    both, of those folders of harness/
#   scripts/check-harnesses.sh --build-only    both, and only a compile or link that fails counts; a harness that builds
#                                              and then fails is only named (CI, whose Intel Mac runs no arm64 program)
#   scripts/check-harnesses.sh --list          prints the two lists and runs nothing
# JOBS says how many run at once (3). The log of each goes to build/<script>.log beside it, and the log of one that fails
# also to out/harness-failed/, where the next run does not overwrite it.
set -u
cd "$(dirname "$0")/.." || exit 1
export THEOS=${THEOS:-$HOME/theos} HARNESS_BUILD_ONLY=0
which=checks
case "${1:-}" in
    --build-only) HARNESS_BUILD_ONLY=1; which=all; shift ;;
    --apps|--all|--list) which=${1#--}; shift ;;
    -*) echo "check-harnesses: no option $1" >&2; exit 1 ;;
esac
[ $# = 0 ] || [ "$which" != checks ] || which=all

scripts=() apps=()
for name in "${@:-*}"; do
    found=0
    # shellcheck disable=SC2086
    while IFS= read -r script; do
        found=1
        # A folder with a check.sh is run through it: that one builds what it runs.
        [ "$(basename "$script")" = build.sh ] && [ -f "$(dirname "$script")/check.sh" ] && continue
        if grep -q iphonesimulator "$script"; then apps+=("$script"); else scripts+=("$script"); fi
    done < <(find harness/$name \( -name '*.sh' -o -name check.py \) ! -path '*/build/*' | sort)
    [ $found = 1 ] || { echo "check-harnesses: no harness called $name" >&2; exit 1; }
done
case $which in
    list)
        echo "checks (${#scripts[@]}):"; printf '    %s\n' ${scripts[@]+"${scripts[@]}"}
        echo "apps (${#apps[@]}):"; printf '    %s\n' ${apps[@]+"${apps[@]}"}
        exit ;;
    apps) scripts=(${apps[@]+"${apps[@]}"}) ;;
    all) scripts+=(${apps[@]+"${apps[@]}"}) ;;
esac
[ ${#scripts[@]} -gt 0 ] || { echo "check-harnesses: nothing to run" >&2; exit 1; }
[ -x "$THEOS/bin/logos.pl" ] || { echo "check-harnesses: no Theos at $THEOS; set THEOS" >&2; exit 1; }

HARNESS_WORK=$(mktemp -d "${TMPDIR:-/tmp}/vitrine-harnesses.XXXXXX") || exit 1
export HARNESS_WORK
# harness/launch compiles the flag table `make flags` makes. A checkout without one gets an empty one for the run, taken
# away after, so no build picks it up.
flags=tweak/Sources/Shared/Flags/SGFlagList.m
if [ -f $flags ]; then trap 'rm -rf "$HARNESS_WORK"' EXIT
else
    trap 'rm -rf "$HARNESS_WORK" $flags' EXIT
    printf '#import "Flags.h"\nconst SGFlagDef SGFlagTable[] = {{"", SGFlagUnknown, 0, 0, 0}};\nconst NSUInteger SGFlagCount = 0;\n' > $flags
fi

# The scripts call these to compile. Ahead of the real ones on PATH, they note that one ran, and a compile or link that fails.
mkdir "$HARNESS_WORK/bin"
for tool in xcrun clang clang++ cc swiftc; do
    real=$(command -v "$tool") || continue
    cat > "$HARNESS_WORK/bin/$tool" <<SHIM
#!/bin/sh
"$real" "\$@"
code=\$?
case "$tool \$*" in
    "xcrun "*clang*|"xcrun "*swiftc*|clang*|cc*|swiftc*)
        echo "$tool" >> "\$HARNESS_COMPILED"
        [ \$code = 0 ] || echo "$tool" >> "\$HARNESS_BROKEN" ;;
esac
exit \$code
SHIM
    chmod +x "$HARNESS_WORK/bin/$tool"
done

one() {
    script=$1
    name=$(echo "$script" | tr '/' '-')
    export HARNESS_BROKEN="$HARNESS_WORK/$name.broken" HARNESS_COMPILED="$HARNESS_WORK/$name.compiled"
    log="$HARNESS_WORK/$name.log"
    # A home of its own, so the files a check saves never reach the one of whoever runs it. Settings are not moved: macOS
    # keeps them by program name in the real home, so no two checks may build a program of one name.
    export CFFIXED_USER_HOME="$HARNESS_WORK/home/$name"
    mkdir -p "$CFFIXED_USER_HOME"
    case "$script" in *.py) with=python3 ;; *) with=sh ;; esac
    # A harness stuck on a window or a server that does not answer ends after six minutes, with all it started.
    (cd "$(dirname "$script")" && PATH="$HARNESS_WORK/bin:$PATH" perl -e '
        my $most = shift;
        my $child = fork;
        if (!$child) { setpgrp; exec @ARGV; exit 127 }
        my $end = sub { kill "KILL", -$child; exit $_[0] };
        $SIG{ALRM} = sub { print "ended after $most s\n"; $end->(142) };
        $SIG{INT} = $SIG{TERM} = sub { $end->(130) };
        alarm $most;
        waitpid $child, 0;
        exit($? & 127 ? 128 + ($? & 127) : $? >> 8)' 360 \
        "$with" "$(basename "$script")") > "$log" 2>&1 < /dev/null
    code=$?
    mkdir -p "$(dirname "$script")/build"
    cp "$log" "$(dirname "$script")/build/$(basename "$script" .sh).log"
    if [ $code = 0 ]; then echo "ok      $script"; return; fi
    if [ -s "$HARNESS_BROKEN" ]; then
        echo "BROKEN  $script does not build. Add the new source file or a stand-in for its functions to the script:"
    elif [ ! -s "$HARNESS_COMPILED" ] && grep -v '^ *#' "$script" | grep -qE 'clang|swiftc|(^|[ "])cc '; then
        echo "BROKEN  $script ends with $code before it compiles anything:"
    elif [ "$HARNESS_BUILD_ONLY" = 1 ]; then
        echo "built   $script (its run ends with $code here)"
        return
    else
        echo "FAILED  $script exits with $code:"
    fi
    grep -E 'error:|Undefined symbols|referenced from|^ +"_|FAIL|Assertion' "$log" | head -12 | sed 's/^/        /'
    [ -s "$HARNESS_BROKEN" ] || tail -n 5 "$log" | sed 's/^/        /'
    mkdir -p out/harness-failed
    kept="out/harness-failed/$(date +%Y%m%d-%H%M%S)-$name.log"
    cp "$log" "$kept"
    echo "        log: $kept"
    echo "$script" >> "$HARNESS_WORK/failed"
}
export -f one

printf '%s\n' "${scripts[@]}" | xargs -n 1 -P "${JOBS:-3}" bash -c 'one "$0"'

if [ -s "$HARNESS_WORK/failed" ]; then
    echo "check-harnesses: $(wc -l < "$HARNESS_WORK/failed" | tr -d ' ') of ${#scripts[@]} failed" >&2
    exit 1
fi
echo "check-harnesses: ${#scripts[@]} harness scripts done"
