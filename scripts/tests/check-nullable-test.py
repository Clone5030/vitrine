#!/usr/bin/env python3
"""check-nullable.py on the warning of the line that crashed the Water player style, as check-sdk.sh and Theos print it."""
import importlib.util
import pathlib

spec = importlib.util.spec_from_file_location('check_nullable', pathlib.Path(__file__).parent.parent / 'check-nullable.py')
check = importlib.util.module_from_spec(spec)
spec.loader.exec_module(check)

PATH = 'tweak/Sources/Redesigned/Theme/SkinWater.m'
SAID = (":%d:39: warning: implicit conversion from nullable pointer 'UIFontDescriptor * _Nullable' to non-nullable pointer type "
        "'UIFontDescriptor * _Nonnull' [-Wnullable-to-nonnull-conversion]\n")
line = PATH + SAID % 13


def said(log, known, changed=()):
    return list(check.more(check.places(log), known, lambda path: set(changed)))


assert not said('', {}), 'nothing warned of'
assert any(f'{PATH}:13:39: this UIFontDescriptor * may be nil' in text for text in said(line, {})), 'a new place, named'
assert said('Sources/' + line.split('Sources/')[1], {}) == said(line, {}), "Theos's paths"
assert said('/Users/a/tweaks/vitrine/' + line, {}) == said(line, {}), "a file included by another, in Theos"
assert said('addons/haptics/../../' + line, {}) == said(line, {}), "the add-on's paths"
assert not said(line + line, {PATH: 1}), 'the same place twice is one'
assert not said(PATH + SAID % 99, {PATH: 1}), 'moved within its file'
two = said(line + PATH + SAID % 20, {PATH: 1}, [20])
assert '2 times instead of 1' in two[0] and len(two) == 2 and ':20:' in two[1], 'the line of the change is the one named'
assert check.listed('# a\n\n3 a b.m\n') == {'a b.m': 3}, 'the list'
