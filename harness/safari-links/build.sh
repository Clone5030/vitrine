#!/bin/sh
# Runs the Safari extension's open.js in macOS's own JavaScript shell over cases.txt, and what it answers through
# Shared/Navigation/Links.x as the tweak compiles it (logos.pl's internal generator), on the Mac.
set -e
cd "$(dirname "$0")"
SRC=../../tweak/Sources
JSC=/System/Library/Frameworks/JavaScriptCore.framework/Versions/Current/Helpers/jsc
mkdir -p build
"$THEOS/bin/logos.pl" -c generator=internal "$SRC/Shared/Navigation/Links.x" > build/Links.m
xcrun clang -fobjc-arc -O0 -g -target arm64-apple-macos13.0 -I build -I shim -I "$SRC" -I "$SRC/Shared/Navigation" \
    check.m -framework Foundation -o build/safari-links-check
cat > build/run.js <<'JS'
for (const line of read("cases.txt").trim().split("\n")) {
  const [address, expected] = line.split(" ");
  // The shell has no location, so the two parts of it that open.js reads are cut out here.
  const [, pathname, search = ""] = address.match(/^https:\/\/[^/]+([^?#]*)(\?[^#]*)?/);
  print(address, vitrineLink({ pathname, search }) ?? "-", expected);
}
JS
"$JSC" ../../extension/SafariLinks/web/open.js build/run.js > build/links.txt
build/safari-links-check < build/links.txt
