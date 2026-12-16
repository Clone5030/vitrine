#!/usr/bin/env python3
"""Checks the app language tables (tweak/Sources/Core/Languages/<code>.m) before a build.

Each table is lines of `    "English", "translation",`. The check fails when a table has a line that is not of
that form, the same English twice, an empty translation, format specifiers (%@, %lu, ...) that differ from the
English ones, a stray % in a line that has specifiers, or a set of English lines that differs from the other tables'. It warns, and does not fail, for
an English line that is no longer a string in the sources: that text was changed or removed, and its
translation is no longer shown.

Usage: check-languages.py <Sources dir>
"""
import pathlib
import re
import sys

PAIR = re.compile(r'\s*"((?:[^"\\]|\\.)*)", "((?:[^"\\]|\\.)*)",\s*')
SPEC = re.compile(r'%(?:\d+\$)?[-+0#]*\d*(?:\.\d+)?(?:l{1,2}|z)?[@dDiuUxXfFeEgGcCsS%]')
LITERAL = re.compile(r'@"((?:[^"\\\n]|\\.)*)"((?:\s*@?"(?:[^"\\\n]|\\.)*")*)')
MORE = re.compile(r'"((?:[^"\\\n]|\\.)*)"')


def read(path):
    pairs, errors = {}, []
    lines = path.read_text(encoding='utf-8').splitlines()
    start = next(i for i, line in enumerate(lines) if line.rstrip().endswith('[] = {')) + 1
    for number, line in enumerate(lines[start:], start + 1):
        if line.strip() in ('0,', '};', ''):
            continue
        match = PAIR.fullmatch(line)
        if not match:
            errors.append(f'{path.name}:{number}: not a "English", "translation", line')
            continue
        english, shown = match.groups()
        if english in pairs:
            errors.append(f'{path.name}:{number}: "{english}" is there twice')
        if not shown.strip():
            errors.append(f'{path.name}:{number}: empty translation of "{english}"')
        # In order: the arguments are read by position, and %@ on a number crashes.
        if [s for s in SPEC.findall(english) if s != '%%'] != [s for s in SPEC.findall(shown) if s != '%%']:
            errors.append(f'{path.name}:{number}: format specifiers differ, or are in another order, from "{english}"')
        # A format line is filled in by stringWithFormat:, where a stray % reads the arguments wrong.
        if SPEC.search(english) and '%' in SPEC.sub('', shown):
            errors.append(f'{path.name}:{number}: a % outside a format specifier in the translation of "{english}"')
        pairs[english] = shown
    return pairs, errors


def literals(sources):
    found = set()
    # Pixie (the downloads companion) draws its text through the same tables.
    pixie = sources.resolve().parents[1] / 'vendor' / 'vitrine-pixie' / 'NativeDownloads' / 'src'
    for path in [*sources.rglob('*'), *pixie.rglob('*')]:
        if path.suffix not in ('.m', '.x', '.h') or path.parent.name == 'Languages':
            continue
        for match in LITERAL.finditer(path.read_text(errors='replace')):
            found.add(match.group(1) + ''.join(MORE.findall(match.group(2))))
    return found


def main():
    if len(sys.argv) < 2:
        sys.exit('usage: check-languages.py <Sources dir>')
    sources = pathlib.Path(sys.argv[1])
    tables, errors = {}, []
    for path in sorted((sources / 'Core' / 'Languages').glob('*.m')):
        tables[path.name], found = read(path)
        errors += found
    if not tables:
        sys.exit('check-languages: no tables found')
    every = set().union(*tables.values())
    for name, pairs in tables.items():
        for english in sorted(every - set(pairs)):
            errors.append(f'{name}: no line for "{english}"')
    stale = sorted(every - literals(sources))
    for english in stale:
        print(f'check-languages: warning: "{english}" is not a string in the sources', file=sys.stderr)
    if errors:
        sys.exit('\n'.join(f'check-languages: {error}' for error in errors))
    print(f'check-languages: {len(tables)} tables, {len(every)} lines each, {len(stale)} not in the sources')


if __name__ == '__main__':
    main()
