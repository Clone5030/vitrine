#!/usr/bin/env python3
"""Fails when a change adds one of the mistakes that were made here more than once (AGENTS.md, "Rules and what enforces them").

    scripts/check-mistakes.py tweak/Sources
    scripts/check-mistakes.py tweak/Sources --fixed     # takes what is fixed off the list of known cases

The cases that were there when a rule came are in scripts/known-mistakes.txt, one line for each rule and file. That list
only gets shorter: a case that is not in it fails, and so does an entry whose case is gone, or it would let a new one in. What must break a rule says so at the end of its line, once a maintainer has agreed, and fails again after the date:
    // allowed <rule> until 2027-03-01: <why>, <who agreed>

Diagnostics/ is left out, as in check-traps.sh: its code runs only in builds made for debugging.
"""
import collections
import datetime
import pathlib
import plistlib
import re
import sys

TOKEN = re.compile(r'//[^\n]*|/\*.*?\*/|"(?:[^"\\\n]|\\.)*"|\'(?:[^\'\\\n]|\\.)*\'', re.S)
ALLOWED = re.compile(r'//\s*allowed (\w+) until (\d{4}-\d\d-\d\d): \S.*, \S')


class Source:
    """A file as it is (text), and with its comments and the insides of its strings blanked (code), place for place."""

    def __init__(self, path, name):
        self.name, self.text = name, path.read_text(encoding='utf-8', errors='replace')
        self.lines = self.text.split('\n')
        self.code = TOKEN.sub(self.blank, self.text)

    @staticmethod
    def blank(match):
        token = match.group()
        if token[0] == '/':
            return re.sub(r'[^\n]', ' ', token)
        return token[0] + ' ' * (len(token) - 2) + token[-1]

    def line(self, at):
        return self.code.count('\n', 0, at) + 1

    def comment_above(self, line):
        """The comment lines right above a line, as one text."""
        above = []
        while line > 1 and self.lines[line - 2].lstrip().startswith('//'):
            above.insert(0, self.lines[line - 2].strip(' \t/'))
            line -= 1
        return ' '.join(above)

    def rest_of_block(self, at):
        """The code from `at` to the end of the block it is in."""
        depth = 0
        for match in re.finditer(r'[{}]', self.code[at:]):
            depth += 1 if match.group() == '{' else -1
            if depth < 0:
                return self.code[at:at + match.start()]
        return self.code[at:]


# --- weak
def conditions(code):
    """What stands in the brackets of each `if` and `while`."""
    for match in re.finditer(r'\b(?:if|while)\s*\(', code):
        depth, at = 1, match.end()
        while depth and at < len(code):
            depth += {'(': 1, ')': -1}.get(code[at], 0)
            at += 1
        yield code[match.end():at]


def weak(source):
    """A weak pointer handed to a strong one may be nil, and an ivar read through nil crashes (a message to nil does not).
    Not seen: a test that does not cover the read, as in `if (me) [me go]; me->_x`, and a weak property of another file."""
    code = source.code
    names = [(name, 0) for name in re.findall(r'@property\s*\([^)]*\bweak\b[^)]*\)[^;]*?(\w+)\s*;', code)]
    names += [('_' + name, 0) for name, _ in names]
    if not names and '__weak' not in code:
        return
    for match in re.finditer(r'__weak\b([^;{}]*)', code):
        # Without what is in brackets, each name stands before a "=", a comma or the end.
        plain, inner = match.group(1), None
        while plain != inner:
            plain, inner = re.sub(r'\([^()]*\)|\[[^][]*\]|<[^<>]*>', ' ', plain), plain
        # One with a value is a local, unless it is static, and is known from there to the end of its function.
        local = '=' in plain and not re.search(r'\bstatic\s*$', code[max(0, match.start() - 20):match.start()])
        names += [(name, match.start() if local else 0) for name in re.findall(r'(\w+)\s*(?==|,|$)', re.sub(r'=[^,]*', '=', plain))]
    for match in re.finditer(r'(?<![\w.>])(\w+)\s*=\s*(?:\([^()]*\)\s*)?(?:self(?:->|\.))?(\w+)\s*;', code):
        name, held = match.groups()
        function = code.rfind('\n}', 0, match.start())
        known = {n for n, at in names if not at or function < at < match.start()}
        if held not in known or name in known:
            continue
        block = source.rest_of_block(match.end())
        read = re.search(rf'(?<![\w.>]){name}\s*->', block)
        if not read:
            continue
        before = block[:read.start()]
        tested = (rf'!\s*{name}\b|(?<![\w.>]){name}(?:\.\w+)*\s*(?:&&|\|\||\?|==|!=)'
                  rf'|(?:&&|\|\||\b(?:if|while)\s*\()\s*{name}(?:\.\w+)*\s*\)')
        # `now = [page entry]; if (!now) return;` is a test too: a message to nil answers nil.
        through = [m for m in re.findall(rf'(\w+)\s*=\s*\[{name}\s', before) if re.search(rf'!\s*{m}\b', before)]
        asked = any(f'[{name} ' in condition for condition in conditions(before))
        if not re.search(tested, before) and not through and not asked:
            yield match.end() + read.start(), name, (
                f'`{name}` was weak and may be nil here, and reading an ivar of nil crashes: '
                f'`if (!{name}) return;` before it, or read a property')


# --- english
SHOWN = re.compile(r'\.(?:accessibility(?:Label|Hint|Value)|largeContentTitle|title|subtitle|text|placeholder|message)\s*=(?!=)'
                   r'|\b(?:(?:action|menu|command|alertController)WithTitle|contextualActionWithStyle:\s*\w+\s+title|message'
                   r'|set(?:Title|Text|Message|Placeholder|LargeContentTitle|Accessibility(?:Label|Hint|Value))):'
                   r'|\bUIAccessibilityCustomAction\s+alloc\]\s*initWithName:|\bSGShowNotice\(|\bUIAccessibilityPostNotification\([^,;]*,')
# Names that are the same in every language.
NAMES = re.compile(r'\b(?:Vitrine|Spotify|SponsorBlock|Liquid Glass|GraphicEQ|DJ|Apple (?:Music|Intelligence)|Karaoke|Genius|FLAC|ALAC'
                   r'|k?Hz|kbps|dB|ms|min|[KMG]B)\b(?!\')')
NO_TEXT = re.compile(r'(?:https?:|spotify:|_Tt|<)\S*|\w+\.\.\.|[a-z0-9_-]+(?:[._][A-Za-z0-9_-]+)*|\w+(?:\.\w+)+|_?[A-Z]+[a-z]\w*[A-Z]\w*'
                     r'|(?:%[\d$.*+-]*l*[@a-zA-Z%]|[\W\d_]|\\u[0-9a-fA-F]{4}|\b[A-Za-z]{1,2}\b)*')


def shown_literals(code, at):
    """The strings that the value starting at `at` can be: its own, not those handed to a call in it."""
    inside, opaque = [], 0
    while at < len(code):
        char = code[at]
        if char == '"':
            end = code.find('"', at + 1)
            if end < 0:
                return
            if not opaque:
                yield at + 1, end
            at = end
        elif char in '([{':
            call = (char == '(' and re.search(r'\w\s*$', code[max(0, at - 40):at])
                    or char == '[' and not re.match(r'\[\s*NSString\s+(?:localizedS|s)tringWithFormat:', code[at:at + 60]) or char == '{')
            inside.append(bool(call))
            opaque += bool(call)
        elif char in ')]}':
            if not inside:
                return
            opaque -= inside.pop()
        elif not inside and (char == ';' or re.match(r'\s\w+:(?!:)', code[at:at + 40]) and not code[:at].rstrip().endswith('?')):
            return
        at += 1


# Text of the settings pages: the kit translates it as it draws it, and check-languages.py holds it to a line in the tables.
DRAWN_LATER = re.compile(r'\.(?:title|subtitle|message)\s*=')


def english(source, translated):
    """Text that is shown or spoken and does not go through SGL stays English in every language."""
    seen = set()   # `a.accessibilityLabel = a.largeContentTitle = @"…"` is one text
    for match in SHOWN.finditer(source.code):
        later = DRAWN_LATER.match(match.group())
        for start, end in shown_literals(source.code, match.end()):
            text = source.text[start:end]
            if not NO_TEXT.fullmatch(text) and not NO_TEXT.fullmatch(NAMES.sub('', text)) and not (later and text in translated) and start not in seen:
                seen.add(start)
                yield start, text[:40].strip(), (f'"{text}" is shown or spoken in English in every language: SGL(@"…") (Core/SGLanguage.h), '
                                    'with a line in each table of Core/Languages/')


# --- direction
DIRECTION = re.compile(r'RightToLeft|LayoutDirection|semanticContent|\brtl\b|mirrored', re.I)


def direction(source):
    """What is laid out or found by x alone is on the wrong side in Arabic and Hebrew: UIKit mirrors no frame set by hand."""
    code = source.code
    if not re.search(r'CGRectMake|origin\.x|CGRectGetM', code) or DIRECTION.search(code):
        return
    for match in re.finditer(r'(?:\.frame\s*=|\bsetFrame:|\binitWithFrame:)\s*(?:CGRectIntegral\()?CGRectMake\(\s*([^,()]+),([^;]*)', code):
        x, rest = match.group(1).strip(), match.group(2)
        if not re.fullmatch(r'k[A-Z]\w*|(?!0*(?:\.0*)?f?$)[\d.]+f?|(?!\w*(?:center|mid)X$)\w*[a-z]X', x):
            continue
        # The same inset on both sides is the same mirrored: `width - 2 * kInset`, there or where the width got its value.
        inset = re.escape(x)
        both = rf'-\s*2(?:\.0*)?\s*\*\s*{inset}\s*[,;)]|-\s*{inset}\s*\*\s*2(?:\.0*)?\s*[,;)]|-\s*{inset}\s*-\s*{inset}\s*[,;)]'
        if x[0].isdigit():
            both += rf'|-\s*{2 * float(x.rstrip("f")):g}(?:\.0*)?f?\s*[,;)]'
            if re.match(rf'\s*{inset}\s*,\s*([\d.]+)\s*,\s*\1\s*\)', rest):   # a square in the middle of a square
                continue
        width = re.match(r'[^,]*,\s*(\w+)\s*,', rest)
        given = re.findall(rf'\b{width.group(1)}\s*=[^;]*;', code[:match.start()])[-1:] if width else []
        if not re.search(both, ''.join([rest.split(',', 1)[-1], *given])):
            yield match.start(), f'x {x}', (
                f'this frame starts {x} from the left in every language, and nothing in the file asks for the direction: where '
                'effectiveUserInterfaceLayoutDirection is right to left, x is width - x - its own width (Settings/SGPictureCell.m)')
    for match in re.finditer(r'origin\.x\)?\s*compare:|CGRectGetM(?:in|id|ax)X\([^;()]*\)\)?\s*(?:compare:|<=?\s*(?:middle|half)\b)', code):
        yield match.start(), 'order', (
            'left is not first in Arabic and Hebrew, and nothing in the file asks for the direction: turn the order round where '
            'effectiveUserInterfaceLayoutDirection is right to left (Settings/SGRestartBar.m)')


# --- repeats
def repeats(source):
    """A timer that repeats and a display link wake the phone until something stops them, so each says why it must."""
    code = source.code
    for match in re.finditer(r'imerWithTimeInterval:|\binitWithFireDate:|\bdisplayLinkWith|\bdispatch_source_set_timer\s*\(', code):
        kind = match.group()
        if kind.startswith(('imer', 'init')):
            often = re.search(r'\brepeats:\s*(\w+)', code[match.end():])
            if not often or often.group(1) in ('NO', 'false', '0'):
                continue
        elif kind.startswith('dispatch'):
            call = code[match.end():code.index(';', match.end())]
            while re.search(r'\([^()]*\)', call.rstrip(')')):
                call = re.sub(r'\([^()]*\)', '', call)
            every = call.split(',')[2].strip() if call.count(',') > 1 else ''
            if every == 'DISPATCH_TIME_FOREVER':
                continue
        start = max(code.rfind(';', 0, match.start()), code.rfind('{', 0, match.start()), code.rfind('}', 0, match.start())) + 1
        start += len(code[start:]) - len(code[start:].lstrip())
        name = re.match(r'\s*([\w.>-]+)', code[match.end():]) if kind.startswith('dispatch') else re.search(r'([\w.>-]+)\s*=\s*\[+[^=]*$', code[start:match.start()])
        if re.search(r'\brepeats: \S.*; ends \S', source.comment_above(source.line(start))):
            continue
        yield match.start(), name.group(1) if name else 'no name', (
            'a repeating timer or a display link says on the line before it why no event will do and what ends it: '
            '`// repeats: <why no notification, observer or completion tells it>; ends <when>`. If one does, use that, '
            'and it ends when the song pauses, the view leaves its window or Spotify leaves the front')


# --- symbol
# What macOS itself says each SF Symbol came with, so the list is as new as the Mac. Elsewhere there is none, and the rule sees nothing.
GLYPHS = pathlib.Path('/System/Library/CoreServices/CoreGlyphs.bundle/Contents/Resources/name_availability.plist')
OLDEST_IOS = (16, 1)   # Spotify 9.1.78's own (AGENTS.md)


def version(text):
    return tuple(int(part) for part in text.split('.'))


def symbols():
    """The iOS each SF Symbol came with, by its name."""
    if not GLYPHS.exists():
        return {}
    listed = plistlib.loads(GLYPHS.read_bytes())
    return {name: version(listed['year_to_release'][year]['iOS']) for name, year in listed['symbols'].items()}


def symbol(source, came):
    """UIKit draws nothing for a symbol the iPhone's iOS lacks. A name without a dot is a word too, and counts only on a line that speaks
    of a symbol, an image, a glyph or an icon. Not seen: a name put together at run time, or one that came after this Mac's macOS and
    does not stand in `systemImageNamed:` itself."""
    if not came:
        return
    for match in re.finditer(r'"([a-z0-9]+(?:\.[a-z0-9]+)*)"', source.text):
        name, at = match.group(1), match.start()
        if source.code[at] != '"':   # in a comment
            continue
        line = source.lines[source.line(at) - 1]
        if name not in came:
            if not re.search(r'systemImageNamed:\s*@$', source.text[:at]):
                continue
            message = f'"{name}" is no SF Symbol this Mac knows: misspelled, or newer than its macOS'
        elif came[name] <= OLDEST_IOS or '.' not in name and not re.search(r'[sS]ymbol|[iI]mage|[gG]lyph|[iI]con', line):
            continue
        else:
            message = f'the SF Symbol "{name}" came with iOS {".".join(map(str, came[name]))}, and before it nothing is drawn'
            if any(version(gate) >= came[name] for gate in re.findall(r'available\(iOS (\d+(?:\.\d+)*)', line)):
                continue
        start = max(source.code.rfind(mark, 0, at) for mark in ';{}') + 1
        start += len(source.code[start:]) - len(source.code[start:].lstrip())
        if re.search(r'// symbol: \S', line) or re.search(r'\bsymbol: \S', source.comment_above(source.line(start))):
            continue
        yield at, name, message + ('. Use one that iOS 16.1 has, or say on the line before why it is never asked for there: '
                                   '`// symbol: <why>`')


# --- account
def account(sources):
    """What the mod keeps of one account's listening is kept with SGAccount(), or the next account is shown it."""
    prefs = next(s for s in sources if s.name == 'Core/SGPrefs.m')
    listed = re.search(r'\baccounts = @\[(.*?)\];', prefs.text, re.S)
    if not listed:
        sys.exit('check-mistakes: cannot find the accounts list in SGPrefsKeyIsInstallState (Core/SGPrefs.m)')
    named = [(at, m.group(1)) for m in re.finditer(r'@"([^"]+)"', listed.group(1)) for at in [listed.start(1) + m.start()]]
    # The macro or constant that holds each key.
    holds = re.compile(r'(\w+)\s*=?\s*@"(' + '|'.join(re.escape(key) for _, key in named) + ')[^"]*"')
    held = {(key, name, s) for s in sources if s is not prefs and any(key in s.text for _, key in named)
            for name, key in holds.findall(s.text)}
    for at, key in named:
        # A name from a header is used everywhere, one from a source file only there.
        users = [s for s in sources if any(where is s or where.name.endswith('.h') and name in s.text and re.search(rf'\b{name}\b', s.code)
                                           for of, name, where in held if of == key) and not s.name.endswith('.h')]
        if not any(re.search('[aA]ccount', s.code) for s in users):
            yield prefs, at, key, (
                f'"{key}" is one account\'s, and no code that uses it knows which one is signed in: keep SGAccount() '
                '(Shared/Player/SGAccount.h) with it and drop it when that differs, as Shared/Player/GoBack.x does')


def main():
    if len(sys.argv) not in (2, 3) or sys.argv[2:] not in ([], ['--fixed']):
        sys.exit(__doc__)
    root = pathlib.Path(sys.argv[1])
    listed = pathlib.Path(__file__).parent / 'known-mistakes.txt'
    known = collections.defaultdict(collections.Counter)
    for line in listed.read_text(encoding='utf-8').splitlines():
        if line and not line.startswith('#'):
            rule, name, cases = line.split(' ', 2)
            known[rule, name].update(cases.split(' | '))

    sources = [Source(p, str(p.relative_to(root))) for p in sorted(root.rglob('*'))
               if p.suffix in ('.m', '.x', '.h', '.inc') and p.relative_to(root).parts[0] != 'Diagnostics' and p.parent.name != 'Languages']
    table = (root / 'Core' / 'Languages' / 'de.m').read_text(encoding='utf-8')
    translated = set(re.findall(r'^\s*"((?:[^"\\]|\\.)*)", "', table, re.M))
    found = [('english', s, *case) for s in sources for case in english(s, translated)]
    came = symbols()
    swift = [Source(p, str(p.relative_to(root))) for p in sorted(root.rglob('*.swift'))]
    found += [('symbol', s, *case) for s in sources + swift for case in symbol(s, came)]
    found += [(rule.__name__, s, *case) for rule in (weak, direction, repeats) for s in sources for case in rule(s)]
    found += [('account', *case) for case in account(sources)]

    errors, today = [], datetime.date.today().isoformat()
    for rule, source, at, case, message in found:
        line = source.line(at)
        allowed = ALLOWED.search(source.lines[line - 1])
        if allowed and allowed.group(1) == rule and allowed.group(2) >= today:
            continue
        if allowed and allowed.group(1) == rule:
            message = f'allowed until {allowed.group(2)}, which has passed. {message}'
        elif known[rule, source.name][case] > 0:
            known[rule, source.name][case] -= 1
            continue
        errors.append(f'{source.name}:{line}: {message}')
    gone = {key: +cases for key, cases in known.items() if +cases}
    if gone and sys.argv[2:]:
        kept = []
        for line in listed.read_text(encoding='utf-8').splitlines():
            if line and not line.startswith('#'):
                rule, name, cases = line.split(' ', 2)
                left = collections.Counter(cases.split(' | ')) - gone.get((rule, name), collections.Counter())
                if not left:
                    continue
                line = f'{rule} {name} {" | ".join(left.elements())}'
            kept.append(line)
        listed.write_text('\n'.join(kept) + '\n', encoding='utf-8')
    elif gone:
        errors += [f'fixed, and still in the list of known cases: {rule} {name} {" | ".join(cases.elements())}'
                   for (rule, name), cases in gone.items()]
        errors.append('scripts/check-mistakes.py tweak/Sources --fixed takes them off')
    if errors:
        sys.exit('\n'.join(f'check-mistakes: {error}' for error in errors))
    print(f'check-mistakes: {len(sources)} files, {len(found)} known cases, none new'
          + ('' if came else '; SF Symbols not checked, as only a Mac lists them'))


if __name__ == '__main__':
    main()
