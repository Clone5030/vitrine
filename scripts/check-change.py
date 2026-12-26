#!/usr/bin/env python3
"""Compares what a change made of the sources with main, for what the sources alone do not show.

    scripts/check-change.py        with the commit before on GitHub, else with where the branch left origin/main

Fails when scripts/known-mistakes.txt has a case it did not have before: that list only gets shorter. A case may move to
another file, and a rule that is new may bring the old cases it finds. scripts/known-nullable.txt (check-nullable.py) is a
count for each file, and their sum may not rise.

Warns when a function that two files have a copy of changed in one of them only: a fix to a menu below iOS 26 is wanted
on iOS 26 as well more often than not, and was left out of the other file again and again. It does not fail, as some
changes are for one of the two. Which files are such copies is in COPIES; the two looks' own copies are not, since they
are to differ (AGENTS.md), nor are copies whose functions have other names.
"""
import collections
import os
import pathlib
import re
import subprocess
import sys

COPIES = [
    ('tweak/Sources/Redesigned/ContextMenu/ContextMenu.x', 'tweak/Sources/Redesigned/ContextMenu/ContextMenuNative26.x'),
    ('tweak/Sources/Native/Album/Album.x', 'tweak/Sources/Native/Artist/Artist.x'),
]
KNOWN = 'scripts/known-mistakes.txt'
NULLABLE = 'scripts/known-nullable.txt'


def git(*arguments):
    done = subprocess.run(['git', *arguments], capture_output=True, text=True, encoding='utf-8', errors='replace')
    return done.stdout if done.returncode == 0 else None


def functions(text):
    """name -> (line, body without comments and spacing) of each function and method that starts at a line's first column
    and is longer than that line. A method that several classes of the file have is named with its class."""
    found, head, body, start, owner = {}, [], None, 0, ''
    for number, line in enumerate(text.split('\n'), 1):
        code = re.sub(r'\s*//.*', '', line).rstrip()
        if body is None:
            within = re.match(r'(?:%hook|@implementation)\s+(\w+)', line)
            owner = within.group(1) if within else '' if re.match('%end|@end', line) else owner
            if re.match(r'[A-Za-z_+-]', line) and not re.match(r'(?:typedef|struct|enum|extern)\b', line):
                head, start = [code], number
            elif line[:1] in (' ', '\t') and head:
                head.append(code)
            else:
                head = []
                continue
            if code.endswith('{'):
                body = list(head)
            elif code.endswith((';', '}')):
                head = []
            continue
        body.append(code)
        if not line.startswith('}'):
            continue
        opening = ' '.join(head).split('{')[0]
        if re.match(r'[-+]\s*\(', opening):
            parts = re.findall(r'(\w+)\s*:\s*\(', opening)
            name = opening[0] + (':'.join(parts) + ':' if parts else opening.split(')')[-1].strip())
        else:
            called = re.match(r'[^=(]*?(\w+)\s*\(', opening)
            name = called and called.group(1)
        if name:
            found.setdefault(name, []).append((owner, start, re.sub(r'\s+', ' ', ' '.join(body)).strip()))
        head, body = [], None
    return {f'{name} of {owner}' if len(all_of) > 1 else name: (line, text)
            for name, all_of in found.items() for owner, line, text in all_of}


def one_sided(before, now):
    """The functions both copies have that changed in one: (file, line, name, the other file, its line)."""
    for pair in COPIES:
        old, new = [functions(before(path)) for path in pair], [functions(now(path)) for path in pair]
        for name in new[0].keys() & new[1].keys():
            if name not in old[0] or name not in old[1]:
                continue
            changed = [old[i][name][1] != new[i][name][1] for i in (0, 1)]
            if changed[0] != changed[1]:
                here = changed.index(True)
                yield pair[here], new[here][name][0], name, pair[1 - here], new[1 - here][name][0]


def cases(text):
    """rule -> its cases, whichever file they are in."""
    of = collections.defaultdict(collections.Counter)
    for line in text.splitlines():
        if line and not line.startswith('#'):
            rule, _, found = line.split(' ', 2)
            of[rule].update(found.split(' | '))
    return of


def places(text):
    return sum(int(line.split()[0]) for line in text.splitlines() if line and not line.startswith('#'))


def main():
    os.chdir(pathlib.Path(__file__).resolve().parent.parent)
    github = os.environ.get('GITHUB_ACTIONS') == 'true'
    base = git('rev-parse', '-q', '--verify', 'HEAD^1') if github else git('merge-base', 'HEAD', 'origin/main')
    if not base:
        print('check-change: not compared, ' + ('the checkout has one commit (fetch-depth: 2)' if github else 'there is no origin/main'))
        return
    base = base.strip()

    def before(path):
        return git('show', f'{base}:{path}') or ''

    def now(path):
        return pathlib.Path(path).read_text(encoding='utf-8', errors='replace') if pathlib.Path(path).exists() else ''

    for path, line, name, other, there in sorted(one_sided(before, now)):
        text = f'{name} changed here and not in its copy, {other}:{there}. Does the other need the same?'
        print(f'::warning file={path},line={line}::{text}' if github else f'check-change: warning: {path}:{line}: {text}')

    old, new = cases(before(KNOWN)), cases(now(KNOWN))
    rules = before('scripts/check-mistakes.py')
    added = [f'{rule}: {case}' for rule in new if f'def {rule}(' in rules for case in (new[rule] - old[rule]).elements()]
    if added:
        sys.exit(f'check-change: {KNOWN} only gets shorter, and has what it had not at {base[:9]}. Correct it in the sources: ' + ', '.join(added))
    if before(NULLABLE) and places(now(NULLABLE)) > places(before(NULLABLE)):
        sys.exit(f'check-change: {NULLABLE} only gets shorter, and counts {places(now(NULLABLE))} places after {places(before(NULLABLE))} at {base[:9]}. '
                 'Correct the new ones in the sources')
    print(f'check-change: compared with {base[:9]}')


if __name__ == '__main__':
    main()
