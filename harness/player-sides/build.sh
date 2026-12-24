#!/usr/bin/env bash
# The size rule of the two-sided player (PlayerSides.h), in numbers. Run it from anywhere: harness/player-sides/build.sh
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="$(mktemp -d)"; trap 'rm -rf "$OUT"' EXIT
clang -Wall -Werror -I"$HERE/../../tweak/Sources/Redesigned/Player" "$HERE/check.c" -lm -o "$OUT/check" && "$OUT/check"
