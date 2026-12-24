#!/usr/bin/env bash
# Prints the decrypted Spotify IPA to build from, for the Makefile: $IPA when it is set, else the only one in ipa/.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if [ -z "${IPA:-}" ]; then
  shopt -s nullglob
  found=("$ROOT"/ipa/*.ipa)
  if [ ${#found[@]} -eq 0 ]; then
    echo "no IPA: put a decrypted Spotify .ipa in ipa/, or name one (IPA=\"path.ipa\")" >&2
    exit 1
  fi
  if [ ${#found[@]} -gt 1 ]; then
    echo "several IPAs in ipa/: name the one to use, for example IPA=\"ipa/${found[0]##*/}\"" >&2
    printf '  %s\n' "${found[@]##*/}" >&2
    exit 1
  fi
  IPA="${found[0]}"
fi
[ -f "$IPA" ] || { echo "no such file: $IPA" >&2; exit 1; }
printf '%s\n' "$IPA"
