#!/usr/bin/env python3
"""Fail when a built tweak no longer has a function that Pixie (vendor/vitrine-pixie) finds in it by name.

    scripts/check-pixie.py tweak/.theos/obj/spotifyglass.dylib

Pixie looks Vitrine's functions up with dlsym and does without what is missing: with one name of
src/UI/VitrineLook.h gone, all its pages fall back to a plain look. The names are read from Pixie's source, so a
new one is checked too. harness/pixie-settings compares the types of those in VitrineLook.h with Vitrine's headers.
"""
import re, subprocess, sys
from pathlib import Path

SOURCE = Path(__file__).resolve().parent.parent / 'vendor/vitrine-pixie/NativeDownloads/src'
# The page and the row Pixie's own row is added beside (PixieManagerSettings.m, SAPVitrinePageInit).
STRINGS = {'Vitrine', 'info.circle'}


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    look = set(re.findall(r'^ +(?:X\([^,]+, |N\()(SG\w+)', (SOURCE / 'UI/VitrineLook.h').read_text(), re.M))
    source = '\n'.join(p.read_text() for p in sorted(SOURCE.rglob('*.[hm]')))
    others = set(re.findall(r'dlsym\(RTLD_DEFAULT, ?"(SG\w+)"\)', source))
    if len(look) < 30 or len(others) < 9:
        sys.exit(f'check-pixie: cannot read the names out of {SOURCE}')
    symbols = subprocess.run(['xcrun', 'nm', '-gU', sys.argv[1]], check=True, capture_output=True, text=True).stdout
    missing = (look | others) - {line.split()[-1][1:] for line in symbols.splitlines() if line}
    if missing:
        sys.exit('\n  '.join(['Pixie needs these, and the tweak does not have them:', *sorted(missing)]))
    strings = subprocess.run(['strings', '-a', '-n', '4', sys.argv[1]], check=True, capture_output=True, text=True).stdout
    if gone := STRINGS - set(strings.splitlines()):
        sys.exit('\n  '.join(['Pixie looks for these texts to place its row in Mod Settings, and the tweak does not have them:', *sorted(gone)]))
    print(f'    Pixie: {len(look | others)} functions and numbers and {len(STRINGS)} strings found in the tweak')


if __name__ == '__main__':
    main()
