#!/bin/sh
# Which of Spotify's account requests AdNetwork.x lets go while Spoof Premium is on, before, during and after a login.
# SRC=<path> takes another checkout's tweak/Sources, to see a check fail before its fix.
set -eu
cd "$(dirname "$0")"
SRC=${SRC:-../../tweak/Sources}
rm -rf build; mkdir -p build
"${THEOS:-$HOME/theos}/bin/logos.pl" -c generator=internal "$SRC/Shared/AdBlock/AdNetwork.x" > build/AdNetwork.m
# The clock AdNetwork.x reads is main.m's. The stubs come before the tweak's own headers of the same names.
xcrun clang -fobjc-arc -O1 -g -fsanitize=address,undefined -Wall -Wno-unused-function -DCFAbsoluteTimeGetCurrent=SGHarnessNow \
    -I stub -I "$SRC/Shared/AdBlock" -I "$SRC" -framework Foundation main.m build/AdNetwork.m -o build/ad-network
# A home of its own, with what Spotify saves in it.
users="build/home/Library/Application Support/Users"
for user in a-user b-user; do mkdir -p "$users/$user"; touch "$users/$user/pending-tracking.pb" "$users/$user/prefs"; done
CFFIXED_USER_HOME="$PWD/build/home" build/ad-network
