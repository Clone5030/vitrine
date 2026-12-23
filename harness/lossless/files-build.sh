#!/bin/sh
# Builds files.m for the Mac (Mac Catalyst, for the UIKit that the tweak's headers bring) and runs it with a home folder
# of its own, so it never touches the user's Documents or defaults.
set -eu
HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
SRC="$HERE/../../tweak/Sources"
OUT="$HERE/build/files"
rm -rf "$OUT"
mkdir -p "$OUT/gen" "$OUT/home"
SDK=$(xcrun --sdk macosx --show-sdk-path)
for NAME in LosslessQuality Lossless; do
  "${THEOS:?Set THEOS}/bin/logos.pl" -c generator=internal "$SRC/Shared/Lossless/$NAME.x" > "$OUT/gen/$NAME.m"
done
xcrun --sdk macosx clang -target arm64-apple-ios17.0-macabi -fobjc-arc -O1 -g -Wall -isysroot "$SDK" \
  -iframework "$SDK/System/iOSSupport/System/Library/Frameworks" -I"$SRC" -I"$SRC/Shared/Lossless" -Wno-deprecated-declarations \
  "$HERE/files.m" "$OUT/gen/LosslessQuality.m" "$OUT/gen/Lossless.m" "$SRC/Shared/Lossless/SGLosslessStore.m" \
  -framework Foundation -framework AudioToolbox -o "$OUT/files"
TONE='aevalsrc=0.08*sin(2*PI*440*t)|0.06*sin(2*PI*997*t):s=44100:d=12'
ffmpeg -v error -y -f lavfi -i "$TONE" -c:a flac -sample_fmt s16 "$OUT/flac.flac"
cp "$OUT/flac.flac" "$OUT/other.flac"
ffmpeg -v error -y -f lavfi -i "$TONE" -c:a alac -sample_fmt s16p "$OUT/alac.m4a"
ffmpeg -v error -y -f lavfi -i "$TONE" -c:a aac "$OUT/aac.m4a"
CFFIXED_USER_HOME="$OUT/home" "$OUT/files" "$OUT"
