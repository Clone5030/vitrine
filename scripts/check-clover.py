#!/usr/bin/env python3
"""Fail when a built tweak no longer has what Clover (vendor/clover) looks up in it by name.

    scripts/check-clover.py tweak/.theos/obj/spotifyglass.dylib

Clover finds functions with dlsym, reads ivars and hooks classes by name, and quietly does without what is
missing. Functions, classes and strings are read from Clover's source, so a new one there is checked too.
Types that a header declares are checked by the compiler in vendor/clover/build.sh, not here.
"""
import re, subprocess, sys
from pathlib import Path

SOURCE = Path(__file__).resolve().parent.parent / 'vendor/clover/harness/shader-port/companion'

# Looked up, not in Vitrine, and Clover has another way: SOURCE.md says what each one costs.
ABSENT = {'SGRSpectrumReadWaveform', 'SGLyricsClipWriteWithLayout', 'SGLyricsClipWriteBackdrop',
          'SGRKaraokeReadsRightToLeft', 'spotifyglass.nowPlayingInfoDidChange', '_lyricWords'}
# Clover stands down when the tweak has these: they mean it is built in.
FORBIDDEN = {'SGShaderPortSection', 'SGShaderPortSections'}
OBJECT, BOOL, INTEGER, FLOAT = '@', 'B', 'q', 'd'
IVARS = {
    'SGRKaraokeView': {'_shown': OBJECT, '_lines': OBJECT, '_scroll': OBJECT, '_sample': OBJECT, '_plain': BOOL,
                       '_browsing': BOOL, '_sweepsEstimates': BOOL, '_focus': INTEGER, '_openBreak': INTEGER,
                       '_fontSize': FLOAT, '_margin': FLOAT, '_anchor': FLOAT},
    'SGRPlayerMotionView': {'_player': OBJECT},
    'SGRLandscapeLyricsController': {'_field': OBJECT, '_cover': OBJECT, '_lines': BOOL},
}
METHODS = {'SGRPlayerMotionView playFile:poster:', 'SGModPage initWithTitle:intro:sections:footer:',
           'SGModPage settingsSections', 'SGModPage replaceSettingsSections:', 'SGModPage refreshVisibility'}
# The page and the row Clover's own row is added to (Host.m, rootInit).
STRINGS = {'Vitrine', 'info.circle'}


def run(*command):
    return subprocess.run(command, check=True, capture_output=True, text=True).stdout


def ivars_of(dylib):
    """{class: {ivar: type}} from otool, whose class dump names a class before its ivars."""
    found, name = {}, None
    for line in run('otool', '-oV', dylib).splitlines():
        if m := re.match(r' {8}name +0x[0-9a-f]+ (\S+)$', line):
            name = m[1]
        elif m := re.match(r' {12}name +0x[0-9a-f]+ (\S+)$', line):
            ivar = m[1]
        elif (m := re.match(r' {12}type +0x[0-9a-f]+ (\S+)', line)) and name:
            found.setdefault(name, {})[ivar] = m[1]
    return found


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    dylib = sys.argv[1]
    clover = '\n'.join(p.read_text() for p in sorted(SOURCE.glob('*.[hm]')))
    functions = set(re.findall(r'\bX\((\w+)\)', clover)) | set(re.findall(r'ShaderHostSymbol\("(\w+)"\)', clover))
    classes = set(re.findall(r'NSClassFromString\(@"(SG\w+)"\)', clover))
    strings = set(re.findall(r'@"(spotifyglass\.(?!shaderport)[\w.]+)"', clover)) | STRINGS
    read = set(re.findall(r'(?:ShaderHost(?:Object|Integer|Float|Bool)|class_getInstanceVariable)\(\w+, "(\w+)"', clover))
    if len(functions) < 27 or not classes or not read:
        sys.exit('check-clover: cannot read the names out of ' + str(SOURCE))

    exported = {line.split()[-1][1:] for line in run('xcrun', 'nm', '-gU', dylib).splitlines() if line}
    objc = run('xcrun', 'dyld_info', '-objc', dylib)
    has_classes = set(re.findall(r'@interface (\w+) :', objc))
    has_methods = set(re.findall(r'-\[(\S+ [\w:]+)\]', objc))
    has_strings = set(run('strings', '-a', '-n', '4', dylib).splitlines())
    has_ivars = ivars_of(dylib)

    problems = [f'function {n}' for n in functions - FORBIDDEN - ABSENT - exported]
    problems += [f'class {n}' for n in classes - has_classes]
    problems += [f'method -[{n}]' for n in METHODS - has_methods]
    problems += [f'string "{n}"' for n in strings - ABSENT - has_strings]
    for cls, wanted in IVARS.items():
        for ivar, kind in wanted.items():
            actual = has_ivars.get(cls, {}).get(ivar)
            if not actual or not actual.startswith(kind):
                problems.append(f'ivar {cls}.{ivar} of type {kind}' + (f' (it is {actual})' if actual else ''))
    if problems:
        print('Clover needs these, and the tweak does not have them:', *sorted(problems), sep='\n  ', file=sys.stderr)
    unlisted = read - ABSENT - {i for wanted in IVARS.values() for i in wanted}
    if unlisted:
        print('Clover reads ivars that check-clover.py does not list:', *sorted(unlisted), sep='\n  ', file=sys.stderr)
    built_in = FORBIDDEN & exported
    if built_in:
        print('Clover stands down when the tweak has:', *sorted(built_in), sep='\n  ', file=sys.stderr)
    if problems or unlisted or built_in:
        sys.exit(1)
    print(f'    Clover: {len(functions - FORBIDDEN - ABSENT)} functions, {len(classes)} classes, {len(METHODS)} methods, '
          f'{sum(map(len, IVARS.values()))} ivars and {len(strings - ABSENT)} strings found in the tweak')


if __name__ == '__main__':
    main()
