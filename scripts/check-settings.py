#!/usr/bin/env python3
"""Fail when a setting that holds a list or a dictionary has no place in a settings export.

    scripts/check-settings.py tweak/Sources

Export settings writes every `spotifyglass.` key but the ones Core/SGPrefs.m names as this install's own state, and an
import takes a list or a dictionary only when App/About/ImportShape.m says what it holds. So each such key needs its
line in one of the two. Without one the user's lists are silently left out of an import. A line whose key is gone from
the sources stays: phones and exported files still hold what older versions wrote.

A key is seen where it is read or written as a list or a dictionary (arrayForKey:, dictionaryForKey:, SGArray,
SGKeptFor, or objectForKey: with a class test close by) under a constant or a literal. A key handed around in a
variable is not seen.
"""
import re
import sys
from pathlib import Path

CONSTANT = re.compile(r'(?:#\s*define\s+(\w+)\s+|NSString\s*\*\s*const\s+(\w+)\s*=\s*)@"([^"]*)"')
READS = re.compile(r'\b(?:arrayForKey|dictionaryForKey|stringArrayForKey):\s*(\w+|@"[^"]*")\]|\b(?:SGArray|SGKeptFor|SGKeepFor)\((\w+|@"[^"]*")')
TESTED = re.compile(r'\b(?P<value>\w+)\s*=[^;\n]*\bobjectForKey:(\w+|@"[^"]*")\];(?:[^\n]*\n){0,3}?[^\n]*\[(?P=value) isKindOfClass:NS(?:Mutable)?(?:Array|Dictionary)\.class')


def fail(problems):
    sys.exit('\n'.join(f'check-settings: {p}' for p in problems))


def listed(path, start, end):
    text = path.read_text(encoding='utf-8')
    if start not in text or end not in text[text.index(start):]:
        fail([f'cannot find the list in {path}'])
    text = text[text.index(start):]
    return re.sub(r'//[^\n]*', '', text[:text.index(end)])


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    sources = Path(sys.argv[1])
    shape_file, state_file = sources / 'App/About/ImportShape.m', sources / 'Core/SGPrefs.m'
    shapes = set(re.findall(r'@"(spotifyglass\.[^"]+)"\s*:', listed(shape_file, 'shapes = @{', '\n        };')))
    state = {key for mine in ('phones = @[', 'accounts = @[')
             for key in re.findall(r'@"(spotifyglass\.[^"]+)"', listed(state_file, mine, '];'))}
    files = [p for p in sorted(sources.rglob('*')) if p.suffix in ('.x', '.m', '.h', '.inc') and p.parent.name != 'Languages']
    text = {p: re.sub(r'^\s*//.*$', '', p.read_text(encoding='utf-8', errors='replace'), flags=re.M) for p in files}
    here = {p: {a or b: key for a, b, key in CONSTANT.findall(t)} for p, t in text.items()}
    # A file's own constant hides one of the same name elsewhere, and a static one is seen in its file alone.
    everywhere = {a or b: key for t in text.values() for a, b, key in CONSTANT.findall(re.sub(r'^static [^\n]*$', '', t, flags=re.M))}

    problems, seen = [], set()
    for path, source in text.items():
        for match in [*READS.finditer(source), *TESTED.finditer(source)]:
            name = [g for g in match.groups() if g][-1]
            key = name[2:-1] if name.startswith('@') else here[path].get(name) or everywhere.get(name)
            if not key or not key.startswith('spotifyglass.') or key in seen:
                continue
            seen.add(key)
            if key not in shapes and not key.startswith(tuple(state)):
                line = source.count('\n', 0, match.start()) + 1
                problems.append(f'{path.relative_to(sources)}:{line}: "{key}" holds a list or a dictionary: give it a line in '
                                'shapes() (App/About/ImportShape.m) if it is a choice of the user\'s, or in '
                                'SGPrefsKeyIsInstallState (Core/SGPrefs.m) if it belongs to this install')

    if len(seen) < 30:
        problems.append(f'only {len(seen)} list and dictionary keys found: the check no longer reads the sources')
    if problems:
        fail(problems)
    print(f'check-settings: {len(seen)} list and dictionary keys, each in the import table or this install\'s own state')


if __name__ == '__main__':
    main()
