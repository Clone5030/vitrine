#!/usr/bin/env python3
"""The classes and methods the tweak hooks or looks up by name that a Spotify version lacks.

    hook-sweep.py <old dump> <new dump> [<tweak sources>]     # a dump is the output of `dyld_info -objc`

A class or method the old version has and the new one lacks is listed first: that is what the new version broke.
A method that no version has can be inherited. What the tweak calls without hooking it is not looked at.
"""
import collections
import os
import re
import sys

if len(sys.argv) not in (3, 4):
    sys.exit(__doc__)
ROOT = sys.argv[3] if len(sys.argv) == 4 else os.path.join(os.path.dirname(os.path.abspath(__file__)), '../../../../tweak/Sources')
if not os.path.isdir(ROOT):
    sys.exit(f'no such folder: {ROOT}')
# Classes of iOS, Google and Lottie, which a dump of Spotify does not have.
SYSTEM = re.compile(r'^(UI|_UI|CA|NS|AV|MP|CL|SK|WK|AS|PH|MK|CN|EK|SF|LA|GK|HK|UN|BG|INS?|CK|LP|QL|PK|ST|AK|MTL|CI|CG|AR|RP|TK|CS|VN|SB)[A-Z_]'
                    r'|^MAMusic|^Lottie\.|^__|^OS_|^NW|^BS|^FB|^GAD|^Firebase|^APM')


def dump(path):
    classes = {}
    for line in open(path, errors='replace'):
        if m := re.match(r'\s*@interface (\S+)', line):
            classes.setdefault(m.group(1), set())
        elif m := re.search(r'([-+])\[(\S+) ([^\]]+)\]', line):
            classes.setdefault(m.group(2), set()).add(m.group(1) + m.group(3))
    if not classes:
        sys.exit(f'{path} names no class: is it the output of dyld_info -objc?')
    return classes


old, new = dump(sys.argv[1]), dump(sys.argv[2])
hooks, lookups = collections.defaultdict(set), collections.defaultdict(set)
for folder, _, names in os.walk(ROOT):
    for name in names:
        if not name.endswith(('.x', '.xm', '.m', '.mm')):
            continue
        path = os.path.join(folder, name)
        file, source, cls = os.path.relpath(path, ROOT), open(path, errors='replace').read(), None
        for line in source.split('\n'):
            if m := re.match(r'\s*%hook\s+(\S+)', line):
                cls = m.group(1)
                hooks[cls, file]
            elif re.match(r'\s*%end', line):
                cls = None
            elif cls and (m := re.match(r'\s*([-+])\s*\([^)]*\)\s*(.+?)\s*\{', line)):
                parts = re.findall(r'(\w+)\s*:', m.group(2))
                hooks[cls, file].add(m.group(1) + (''.join(p + ':' for p in parts) or re.match(r'\w+', m.group(2)).group()))
        for m in re.finditer(r'(?:NSClassFromString\(@|objc_getClass\()"([^"]+)"', source):
            lookups[m.group(1)].add(file)
        for m in re.finditer(r'SGRequireClasses\(@\[(.*?)\]\)', source, re.S):
            for cls in re.findall(r'@"([^"]+)"', m.group(1)):
                lookups[cls].add(file)

found = {title: [] for title in ('class gone in the new version', 'method gone in the new version',
                                 'class in neither version', 'method in neither version (it may be inherited)')}
gone, method_gone, neither, method_neither = found.values()
hooked = set()
for (cls, file), methods in sorted(hooks.items()):
    if SYSTEM.search(cls):
        continue
    hooked.add(cls)
    if cls not in new:
        (gone if cls in old else neither).append(f'{cls}  [{file}] hook')
        continue
    for method in sorted(methods - new[cls]):
        (method_gone if method in old.get(cls, ()) else method_neither).append(f'{cls} {method}  [{file}]')
for cls, files in sorted(lookups.items()):
    if cls not in hooked and cls not in new and not SYSTEM.search(cls):
        (gone if cls in old else neither).append(f'{cls}  [{", ".join(sorted(files))}] lookup')
for title, lines in found.items():
    print(f'== {title}: {len(lines)}')
    for line in lines:
        print('  ', line)
