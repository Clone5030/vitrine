#!/usr/bin/env bash
# Builds Clover's Shaders.dylib against this repo's headers, for scripts/pipeline.sh --clover.
#
#   vendor/clover/build.sh <out.dylib>
#
# Needs Xcode and Rust with the iOS target (rustup target add aarch64-apple-ios). The first build downloads
# the crates Cargo.lock pins.
set -euo pipefail

[ $# = 1 ] || { sed -n '2,7p' "$0"; exit 2; }
HERE="$(cd "$(dirname "$0")" && pwd)"
PORT="$HERE/harness/shader-port"
ENGINE="$HERE/tweak/Sources/Shared/ShaderPort"
OBJ="$HERE/build/obj"

command -v cargo >/dev/null || { echo "missing cargo -> install Rust from https://rustup.rs" >&2; exit 1; }
[ -d "$(cd "$PORT/wgsl" && rustc --print target-libdir --target aarch64-apple-ios)" ] || {
  echo "missing Rust's iOS target -> rustup target add aarch64-apple-ios" >&2; exit 1; }

# Upstream aborts on a panic in release builds. Unwinding lets clover_msl's catch_unwind report a shader the
# compiler panics on as a failed import, where an abort would take Spotify down.
(cd "$PORT/wgsl" && CARGO_PROFILE_RELEASE_PANIC=unwind IPHONEOS_DEPLOYMENT_TARGET=16.1 \
  cargo build --locked --release --target aarch64-apple-ios --target-dir "$HERE/build/rust")

rm -rf "$OBJ" && mkdir -p "$OBJ"
CC=(xcrun --sdk iphoneos clang -target arm64-apple-ios16.1)
# tweak/Sources is this repo's: a declaration that changed there fails here, not in the app.
FLAGS=(-Os -fobjc-arc -Wall -Werror -fvisibility=hidden -DSG_SHADER_COMPANION=1 -I"$HERE/tweak/Sources" -I"$HERE/../../tweak/Sources")
"${CC[@]}" "${FLAGS[@]}" -fsyntax-only "$HERE/host-types.m"
for src in "$PORT/companion/"*.m; do
  "${CC[@]}" "${FLAGS[@]}" -c "$src" -o "$OBJ/$(basename "$src" .m).o"
done
for src in "$ENGINE/"*.m; do
  "${CC[@]}" "${FLAGS[@]}" -I"$PORT/companion" -include Host.h -c "$src" -o "$OBJ/$(basename "$src" .m).o"
done

FRAMEWORKS=()
for f in Accelerate AVFoundation CoreFoundation CoreGraphics CoreMedia CoreMotion CoreText CoreVideo Foundation ImageIO \
         MediaPlayer Metal QuartzCore UIKit UniformTypeIdentifiers WebKit; do FRAMEWORKS+=(-framework "$f"); done
mkdir -p "$(dirname "$1")"
"${CC[@]}" -dynamiclib "$OBJ/"*.o "$HERE/build/rust/aarch64-apple-ios/release/libclover_wgsl.a" -lz -lobjc "${FRAMEWORKS[@]}" \
  -Wl,-dead_strip -Wl,-exported_symbols_list,/dev/null -Wl,-install_name,@rpath/Shaders.dylib -o "$1"
strip -x "$1"
