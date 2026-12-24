#!/bin/sh
set -e
cd "$(dirname "$0")"
mkdir -p build
xcrun clang -fobjc-arc -O2 -Wall -Werror -I ../../tweak/Sources -framework Foundation \
    main.m ../../tweak/Sources/Shared/HeadGestures/SGHeadDetector.m -o build/head-gestures
echo "built build/head-gestures"
build/head-gestures "$@"
