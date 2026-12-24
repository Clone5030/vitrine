#!/bin/sh
# Every check of the harness that needs no model, side by side: they mostly wait on the clock, under a minute in all.
# It builds what it runs.
set -e
cd "$(dirname "$0")"
./build.sh
names=$(build/sing names)
logs=$(mktemp -d "${TMPDIR:-/tmp}/sing.XXXXXX")
trap 'rm -rf "$logs"' EXIT
for name in $names; do
    (build/sing "$name" > "$logs/$name" 2>&1 || touch "$logs/failed") &
done
(build/stage > "$logs/stage-alone" 2>&1 || touch "$logs/failed") &
wait
grep -hv '^  log ' "$logs"/[a-z]*
[ ! -e "$logs/failed" ]
