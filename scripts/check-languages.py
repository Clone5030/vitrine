#!/usr/bin/env python3
"""Checks the app language tables (tweak/Sources/Core/Languages/<code>.m) before a build.

Each table is lines of `    "English", "translation",`. The check fails when a table has a line that is not of
that form, the same English twice, an empty translation, format specifiers (%@, %lu, ...) that differ from the
English ones, a line of the DJ's that does not end as a sentence, a stray % in a line that has specifiers, or a set of English lines that differs from the other tables'. It also fails when text
written in a call that shows it in the app language (SGL, a settings row, a section, a page's title or note) has no line in
the tables, which would show it in English everywhere. Text that reaches such a call through a variable or a
function is not seen: the x-test language finds that (docs/tweaks.md, App language). It warns, and does not fail, for
an English line that is no longer a string in the sources: that text was changed or removed, and its
translation is no longer shown.

Usage: check-languages.py <Sources dir>
"""
import pathlib
import re
import sys

PAIR = re.compile(r'\s*"((?:[^"\\]|\\.)*)", "((?:[^"\\]|\\.)*)",\s*')
SPEC = re.compile(r'%(?:\d+\$)?[-+0#]*\d*(?:\.\d+)?(?:l{1,2}|z)?[@dDiuUxXfFeEgGcCsS%]')
NAME = re.compile(r'\{\w+\}')
LITERAL = re.compile(r'@"((?:[^"\\\n]|\\.)*)"((?:\s*@?"(?:[^"\\\n]|\\.)*")*)')
MORE = re.compile(r'"((?:[^"\\\n]|\\.)*)"')

# What shows its text through SGL: these calls, and these properties of a settings row.
SHOWS = re.compile(r'\b(?:SGL|SGNote|SGSectionHeader|SGOfferRestart|SGSourcesPageMake|SG\w*Row|SG\w*Section|initWithTitle|make|effect|choice'
                   r'|slider|fluidSlider|lookSlider|menuRow|pageRow|fileRow)\(|\.(?:info|warning|choiceFooter|choiceNotes|subtitle)\s*=\s*(?!=)')
# No text to translate: a symbol, a flag, a key, an address, or a number with its unit.
CODE = re.compile(r'(?:https?:|spotify:|#)\S*|[a-z0-9_-]+(?:[._][A-Za-z0-9_-]+)*|[\W\d]*(?:Hz|dB|ms|s|min|h|pt)?')
# Names, the same in every language.
SAME = {'DJ', 'PetitLyrics', 'Beta'}
# Licenses are quoted as they are; the others give `subtitle` to the rows of menus outside Mod Settings, which stay English.
UNREAD = {'Licenses.m': 'SGNotedSection(', 'PlayerMenu.m': '.subtitle', 'BatchTranslation.x': '.subtitle'}


def end_of(source, at):
    """Where the call whose bracket opens at `at`, or the assignment whose value starts there, ends."""
    depth, quoted = 0, False
    while at < len(source):
        char = source[at]
        if quoted:
            if char == '\\':
                at += 1
            elif char == '"':
                quoted = False
        elif char == '"':
            quoted = True
        elif char in '([{':
            depth += 1
        elif char in ')]}':
            depth -= 1
            if depth <= 0:
                return at
        elif char == ';' and depth == 0:
            return at
        at += 1
    return at


def untranslated(sources, every):
    """Text written in a call that shows it through SGL and that no table has a line for."""
    errors = []
    for path in sorted(sources.rglob('*')):
        if path.suffix not in ('.m', '.x') or path.parent.name == 'Languages':
            continue
        source, seen = path.read_text(encoding='utf-8', errors='replace'), set()
        for call in SHOWS.finditer(source):
            if path.name in UNREAD and call.group().startswith(UNREAD[path.name]):
                continue
            start = call.end() - 1 if call.group().endswith('(') else call.end()
            for match in LITERAL.finditer(source, start, end_of(source, start)):
                text = match.group(1) + ''.join(MORE.findall(match.group(2)))
                if text in every or text in SAME or text in seen or CODE.fullmatch(SPEC.sub('', text).replace('\\n', '')):
                    continue
                if re.search(r'(?:SGLog|NSLog|deleteQueued)\([^;]*$', source[:match.start()]):
                    continue
                seen.add(text)
                line = source.count('\n', 0, match.start()) + 1
                errors.append(f'{path.relative_to(sources)}:{line}: no table has a line for "{text}"')
    return errors


def read(path, spoken):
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
        # The DJ's sentences: each name once, in any order.
        if sorted(NAME.findall(english)) != sorted(NAME.findall(shown)):
            errors.append(f'{path.name}:{number}: the {{names}} differ from "{english}"')
        # They are said one after the other: without its end one would run into the next.
        if english in spoken and shown[-1:] not in '.?!。？！':
            errors.append(f'{path.name}:{number}: a line of the DJ\'s without a full stop at its end')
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
        # The audio effects' engine is plain C and names its errors in C strings, which AudioEffects.x shows through SGL.
        found.update(re.findall(r'copyError\(\w+, \w+, "((?:[^"\\\n]|\\.)*)"', path.read_text(errors='replace')))
    return found


def main():
    if len(sys.argv) < 2:
        sys.exit('usage: check-languages.py <Sources dir>')
    sources = pathlib.Path(sys.argv[1])
    dj = (sources / 'Shared' / 'VitrineDJ' / 'SGDJLines.m').read_text(encoding='utf-8')
    spoken = {line for line in re.findall(r'@"([^"\\\n]*)"', dj) if line[-1:] in ('.', '?')}
    tables, errors = {}, []
    for path in sorted((sources / 'Core' / 'Languages').glob('*.m')):
        tables[path.name], found = read(path, spoken)
        errors += found
    if not tables:
        sys.exit('check-languages: no tables found')
    every = set().union(*tables.values())
    for name, pairs in tables.items():
        for english in sorted(every - set(pairs)):
            errors.append(f'{name}: no line for "{english}"')
    errors += untranslated(sources, every)
    stale = sorted(every - literals(sources))
    for english in stale:
        print(f'check-languages: warning: "{english}" is not a string in the sources', file=sys.stderr)
    if errors:
        sys.exit('\n'.join(f'check-languages: {error}' for error in errors))
    print(f'check-languages: {len(tables)} tables, {len(every)} lines each, {len(stale)} not in the sources')


if __name__ == '__main__':
    main()
