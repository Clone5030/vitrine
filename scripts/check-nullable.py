#!/usr/bin/env python3
"""Fails when a change passes something that may be nil where nil may not go: more often than not a crash. A font descriptor
that was nil in one player style ended Spotify whenever the player opened.

    scripts/check-nullable.py <log>              what clang said with -Wnullable-to-nonnull-conversion, of a build or of check-sdk.sh
    scripts/check-nullable.py out/nullable.log --fixed      takes what is fixed off the list, after check-sdk.sh wrote that log

scripts/known-nullable.txt has how many places each file had when the check came. A file may have fewer, never more. It is a
count, so code that moves within its file changes nothing. Code that moves to another file takes its count along: correct the
two numbers by hand. check-change.py fails when their sum rises.

A file with fewer places than its number is only named, and does not fail: another Xcode's headers may say less of what may be nil.

It does not see a nil that goes through a local variable or comes from a function or a property of ours first, as those do not say
that they may be nil:
    UIFontDescriptor *round = [plain fontDescriptorWithDesign:design];     // may be nil
    label.font = [UIFont fontWithDescriptor:round size:17];                // no warning
"""
import collections
import os
import pathlib
import re
import subprocess
import sys

KNOWN = pathlib.Path('scripts/known-nullable.txt')
WARNING = re.compile(r"^(\S+?):(\d+):(\d+): warning: implicit conversion from nullable pointer '([^']*)'.*\[-Wnullable-to-nonnull-conversion\]")
HEAD = """# How many times each file passes something that may be nil where nil may not go, by scripts/check-nullable.py. This list only gets
# shorter: correct a place, run scripts/check-sdk.sh, then scripts/check-nullable.py out/nullable.log --fixed. scripts/check-change.py fails when the sum rises.

"""


def places(log):
    """file -> its places, each once: a file that others take in is compiled more than once."""
    found = collections.defaultdict(set)
    for line in log.split('\n'):
        match = WARNING.match(re.sub(r'\x1b\[[0-9;]*[mK]', '', line))
        if match:
            path = os.path.normpath(match[1])   # the add-on takes files of the tweak in by ../../tweak
            path = 'tweak/' + path if path.startswith('Sources/') else path   # Theos builds in tweak/
            path = re.sub(r'^/.*?/(?=tweak/Sources/|addons/)', '', path)   # and names a file that another includes in full
            found[path].add((int(match[2]), int(match[3]), match[4].split(' _')[0]))
    return found


def listed(text):
    return {path: int(count) for count, path in (line.split(' ', 1) for line in text.splitlines() if line and line[0] != '#')}


def changed(path):
    """The lines of the file that this change wrote, where git can say."""
    def git(*arguments):
        done = subprocess.run(['git', *arguments], capture_output=True, text=True, errors='replace')
        return done.stdout.strip() if done.returncode == 0 else ''
    base = git('rev-parse', '-q', '--verify', 'HEAD^1') if os.environ.get('GITHUB_ACTIONS') == 'true' else git('merge-base', 'HEAD', 'origin/main')
    lines = set()
    for start, count in re.findall(r'^@@ -\S+ \+(\d+)(?:,(\d+))? @@', git('diff', '-U0', base, '--', path) if base else '', re.M):
        lines.update(range(int(start), int(start) + int(count or 1)))
    return lines


def more(found, known, changed=changed):
    """What to say of each file that has more places than it may."""
    for path, at in sorted(found.items()):
        allowed = known.get(path, 0)
        if len(at) <= allowed:
            continue
        lines = changed(path)
        new = [place for place in sorted(at) if place[0] in lines]
        yield f'{path} passes what may be nil where nil may not go, {len(at)} times instead of {allowed}. ' + (
            'In the lines of this change:' if new else 'One of these is new:')
        for line, column, kind in new or sorted(at):
            yield f'    {path}:{line}:{column}: this {kind} may be nil'


def main():
    log = pathlib.Path(sys.argv[1]).resolve().read_text(encoding='utf-8', errors='replace')
    os.chdir(pathlib.Path(__file__).resolve().parent.parent)
    found, known = places(log), listed(KNOWN.read_text(encoding='utf-8')) if KNOWN.exists() else {}
    if '--fixed' in sys.argv:
        first = not KNOWN.exists()
        counts = {path: len(at) if first else min(len(at), known.get(path, 0)) for path, at in found.items()}
        KNOWN.write_text(HEAD + ''.join(f'{count} {path}\n' for path, count in sorted(counts.items()) if count), encoding='utf-8')
        return
    errors = list(more(found, known))
    if errors:
        sys.exit('\n'.join(['check-nullable: ' + error if error[0] != ' ' else error for error in errors] + [
            'check-nullable: test it for nil first and say what happens then, or use what cannot be nil. Do not raise the number in ' + str(KNOWN)]))
    fewer = [path for path in known if path in found and len(found[path]) < known[path]]
    if fewer:
        print(f'check-nullable: fewer places than {KNOWN} says. If you corrected some, lower the number: {", ".join(fewer)}')
    print(f'check-nullable: {sum(map(len, found.values()))} known places, none new')


if __name__ == '__main__':
    main()
