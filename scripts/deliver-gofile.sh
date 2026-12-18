#!/usr/bin/env bash
# Upload without printing the URL, response, token, or delivery endpoint.
set -euo pipefail
set +x
umask 077
if [[ "${BUILD_DELIVERY_URL:-}" != https://* || "$#" -eq 0 ]]; then
  printf '%s\n' 'A private build delivery endpoint and a build file are required.' >&2
  exit 1
fi
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
: > "$scratch/links"
for p in "$@"; do
  if [[ ! -s "$p" ]]; then printf '%s\n' 'Build file missing.' >&2; exit 1; fi
  if ! curl -fs --max-time 1200 --proto '=https' --form "file=@$p" 'https://upload.gofile.io/uploadfile' > "$scratch/result"; then
    printf '%s\n' 'Gofile upload did not complete.' >&2; exit 1
  fi
  if ! jq -er '. | select(.status == "ok") | .data.downloadPage | select(type == "string" and test("^https://gofile\\.io/d/[A-Za-z0-9_-]+$"))' "$scratch/result" >> "$scratch/links"; then
    printf '%s\n' 'Gofile did not return a verified link format.' >&2; exit 1
  fi
done
{ printf 'install build-delivery · run %s\nLinks:\n' "${GITHUB_RUN_ID:-manual}"; cat "$scratch/links"; } > "$scratch/notice"
if ! curl -fs --max-time 30 --proto '=https' --output "$scratch/delivered" --data-binary "@$scratch/notice" -- "$BUILD_DELIVERY_URL"; then
  printf '%s\n' 'Upload succeeded, but private link delivery failed. No link was published in Actions.' >&2; exit 1
fi
printf '%s\n' 'Gofile upload and private link delivery complete.'
