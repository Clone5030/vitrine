#!/usr/bin/env bash
# Builds the check for the Mac and runs it against mock.py on 127.0.0.1.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
xcrun clang -fobjc-arc -O2 -Wall -Werror -I ../../tweak/Sources -framework Foundation \
    main.m keychain-stub.m ../../tweak/Sources/Shared/SponsorBlock/SGSponsorBlockContribute.m -framework Security -o build/sponsorblock
# No export or import may carry the drafts or where an id was set; the ids are in the Keychain.
grep -q '@"spotifyglass.sponsorblock.userID"' ../../tweak/Sources/Core/SGPrefs.m
rm -f build/port build/port2
python3 mock.py 0 > build/port 2> build/mock.log &
mock=$!
python3 mock.py 0 > build/port2 2> build/mock2.log &
mock2=$!
trap 'kill $mock $mock2' EXIT
for _ in $(seq 50); do [ -s build/port ] && [ -s build/port2 ] && break; sleep 0.1; done
./build/sponsorblock "http://127.0.0.1:$(cat build/port)" "http://127.0.0.1:$(cat build/port2)"
