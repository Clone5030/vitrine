#!/usr/bin/env python3
"""Write tweak/Sources/Shared/Lyrics/Rhymes.bin, how English words end, for Highlight rhymes (Shared/Lyrics/Rhymes.m).

Two words rhyme when they sound the same from their last stressed vowel on. The table holds that sound by
spelling: the shortest word endings that give every word of the CMU Pronouncing Dictionary its own sound, so
it is smaller than the words, and a word the dictionary lacks is read by its longest known ending.

    scripts/make-rhymes.py cmudict.dict

The dictionary is https://github.com/cmusphinx/cmudict (BSD, its notice is on Mod > Licenses). Of the
readings a word has, the first is used.

The file, little endian: the number of endings and of sounds (u32 each); each ending's FNV-1a hash, sorted (u32);
each ending's sound (u16, from 1); each sound's near sound (u16, by sound, 0 unused), which sounds that almost rhyme
(time, line) share.
"""
import collections, hashlib, re, struct, sys
from pathlib import Path

OUT = Path(__file__).resolve().parent.parent / 'tweak/Sources/Shared/Lyrics/Rhymes.bin'
SHA256 = '81917843c7f44ce2b094ac63873c2c7a4cf802040792c455ba3ca406891c3d22'   # the copy read 2026-12-21
CLASSES = {p: group[0] for group in (('M', 'N', 'NG'), ('P', 'T', 'K'), ('B', 'D', 'G'), ('F', 'TH', 'S', 'SH'),
                                     ('V', 'DH', 'Z', 'ZH')) for p in group}


def sound(phones):
    stressed = [i for i, p in enumerate(phones) if p[-1] in '12'] or [i for i, p in enumerate(phones) if p[-1] == '0']
    if not stressed: return None
    # The dictionary ends fire in AY ER and aspire in AY R, and flower and hour the same two ways.
    return tuple(re.sub('(AY|AW) ER', r'\1 R', ' '.join(p.rstrip('012') for p in phones[stressed[-1]:])).split())


def vowel(phone):
    return phone[0] in 'AEIOU'


# Consonants said alike count as one, and what is barely heard at the end goes: a plural's Z (day, days), and a
# T, D, S or Z after another consonant (time, minds).
def near(sound):
    ends = list(sound)
    while ends[-1] in ('T', 'D', 'S', 'Z') and not vowel(ends[-2]): ends.pop()
    if ends[-1] == 'Z': ends.pop()
    return tuple(CLASSES.get(p, p) for p in ends)


# Read from the last letter to the first, with a ^ for the start of the word, as Rhymes.m reads it.
def fnv(ending):
    h = 0x811C9DC5
    for letter in reversed(ending): h = (h ^ ord(letter)) * 0x01000193 & 0xFFFFFFFF
    return h


def lookup(endings, word):
    return next((endings[word[i:]] for i in range(len(word)) if word[i:] in endings), None)


def main():
    raw = Path(sys.argv[1]).read_bytes()
    if hashlib.sha256(raw).hexdigest() != SHA256: print('note: not the copy of the dictionary the last table came from')
    words = {}
    for entry in raw.decode().splitlines():
        word, *phones = entry.split('#')[0].split() or ['']
        if re.fullmatch(r"[a-z']+", word) and sound(phones): words['^' + word] = sound(phones)
    shared = collections.Counter(words.values())
    words = {word: s for word, s in words.items() if shared[s] > 1}   # the rest are mostly names, not worth endings

    # Shortest first, an ending is kept when most words with it sound otherwise than the ending kept inside it says.
    counts = collections.defaultdict(collections.Counter)
    for word, s in words.items():
        for i in range(len(word)): counts[word[i:]][s] += 1
    endings = {}
    for ending in sorted(counts, key=lambda e: (len(e), e)):
        inner = lookup(endings, ending[1:])
        most = max(counts[ending].values())
        if counts[ending][inner] < most: endings[ending] = min(s for s, n in counts[ending].items() if n == most)
    wrong = [w for w, s in words.items() if lookup(endings, w) != s]
    assert not wrong, wrong[:10]

    sounds = sorted(set(endings.values()))
    ids = {s: i + 1 for i, s in enumerate(sounds)}
    nears = {}
    near_ids = [0] + [nears.setdefault(near(s), len(nears) + 1) for s in sounds]
    table = sorted((fnv(e), ids[s]) for e, s in endings.items())
    assert len({h for h, _ in table}) == len(table) and len(near_ids) < 65536
    OUT.write_bytes(struct.pack(f'<II{len(table)}I{len(table)}H{len(near_ids)}H', len(table), len(near_ids),
                                *(h for h, _ in table), *(s for _, s in table), *near_ids))
    print(f'{OUT.name}: {sum(shared.values())} words, {len(table)} endings, {len(sounds)} sounds, {OUT.stat().st_size} bytes')


main()
