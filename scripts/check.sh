#!/bin/sh
# Every check that needs neither Theos nor a phone, in one command: `make check`, and the checks job of
# .github/workflows/checks.yml. The rules they hold are listed in AGENTS.md, "Rules and what enforces them".
#   scripts/check.sh            the source checks and the C tests: scripts/tests, harness/tabbar/*-check.c, harness/lossless/anchor-ring.c,
#                               and on a Mac a compile with the iOS 26 SDK's headers (check-sdk.sh)
#   scripts/check.sh sources    the source checks alone, as tweak/Makefile runs them before every build
# `make check-harnesses` (scripts/check-harnesses.sh) is the other half, for a Mac with Theos.
cd "$(dirname "$0")/.." || exit 1
status=0

sh scripts/check-layers.sh tweak/Sources || status=1
sh scripts/check-traps.sh tweak/Sources || status=1
python3 scripts/check-settings.py tweak/Sources || status=1
python3 scripts/check-languages.py tweak/Sources || status=1
python3 scripts/check-mistakes.py tweak/Sources || status=1
[ "$1" = sources ] && exit $status
python3 scripts/check-change.py || status=1
python3 scripts/tests/check-mistakes-test.py && echo "tests: scripts/tests/check-mistakes-test.py passed" || status=1
python3 scripts/tests/check-nullable-test.py && echo "tests: scripts/tests/check-nullable-test.py passed" || status=1
python3 harness/lossless/anchor.py --selftest || status=1
python3 scripts/tests/merge-gate.py || status=1

out=$(mktemp -d "${TMPDIR:-/tmp}/vitrine-check.XXXXXX") || exit 1
trap 'rm -rf "$out"' EXIT
for test in scripts/tests/*.c harness/tabbar/*-check.c harness/lossless/anchor-ring.c; do
    if cc -std=gnu11 -O1 -Wall -Werror -I scripts/tests/shim -I tweak/Sources/Redesigned/Navbar -Wno-deprecated -Wno-unknown-pragmas -pthread -o "$out/test" "$test" -lm \
        && "$out/test"; then
        echo "tests: $test passed"
    else
        echo "tests: $test failed" >&2
        status=1
    fi
done
# Foundation is a Mac's.
if [ "$(uname)" = Darwin ]; then
    for name in SGLRU SGAsked; do
        test=scripts/tests/$(echo $name | tr A-Z a-z).m
        if clang -fobjc-arc -framework Foundation -DSG_ASK_AGAIN=0.2 -I tweak/Sources "$test" "tweak/Sources/Core/$name.m" -o "$out/$name" \
            && "$out/$name"; then
            echo "tests: $test passed"
        else
            echo "tests: $test failed" >&2
            status=1
        fi
    done
    ./scripts/check-sdk.sh || status=1
fi
exit $status
