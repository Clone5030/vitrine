#!/bin/sh
set -eu
cd "$(dirname "$0")"
mkdir -p build
xcrun clang -fobjc-arc -Wall -Wextra -Werror -I ../../tweak/Sources -framework Foundation check.m -o build/check
build/check
