#!/bin/sh
# The import of a whole shader pack into Clover (vendor/clover, Pack.m and the ZIP reader in Draft.m), on packs made here.
#
#   harness/clover-pack/build.sh [pack.zip]     # with a ZIP: imports that one instead and prints what it brought
#
# scripts/pipeline.sh --shaders tries a pack with the second before it builds.
set -eu
[ $# = 0 ] || set -- "$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
cd "$(dirname "$0")"
mkdir -p build
clover=../../vendor/clover
port=$clover/harness/shader-port
xcrun clang -fobjc-arc -O1 -g -fsanitize=address,undefined -Wall -Wno-undefined-internal -DSG_SHADER_COMPANION=1 \
    -I stub -I "$clover/tweak/Sources" -I "$port/companion" -I "$port/wgsl/include" -framework Foundation -lz \
    main.m "$port/companion/Pack.m" "$port/companion/Draft.m" "$clover/tweak/Sources/Shared/ShaderPort/SGShaderPortStore.m" -o build/clover-pack
[ $# = 1 ] || rm -rf build/packs
[ $# = 1 ] || python3 packs.py build/packs
build/clover-pack "$@"
