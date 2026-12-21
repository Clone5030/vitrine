"""Turn the core's Offline Backup switch on by default, any version.

Vitrine (AdNetwork.x) sets core-offline.offline_playable_cache in the remote configuration, but the core reads a fetched
configuration only at its next launch: the first launch of a fresh install runs on the built-in default (off),
so Offline access cannot be turned on until a relaunch. This patch makes the built-in default on.

The default is located by shape, not by address or UUID:

    "core-offline\\0offline_playable_cache\\0"      the flag's scope and name strings
    fragment:  adrp x3 ; add x3, x3, name ...     an outlined fragment that loads the name (and the scope) and returns
    call site: bl fragment ; bl H                 H = movz w5, #0 ; b T   (T registers or reads a bool flag)
    twin:      H1 = movz w5, #1 ; b T             an existing default-true twin of H for the same T

Every call site's `bl H` becomes `bl H1`. Every call site must have that shape and a twin, otherwise nothing
changes and the report says why. The nearest twin in branch range is used. Verified on Spotify 9.2.2 and 9.2.6
(two call sites: registration and read).

Spotify 9.2.10 loads the name inline and shares the default with another flag of the same lengths:

    block: adrp x1 ; add x1, scope ; adrp x3 ; add x3, name ; b tail
    tail:  movz w2, #len(scope) ; movz w4, #len(name) ; movz w5, #0 ; b T     (also used by always_allow_key_cache)

and has no default-true twin, so each block's `b tail` goes to a copy of its tail with `movz w5, #1`, written to
padding. Verified on 9.2.10 (two blocks: registration and read).
"""
import argparse
import json
import re
import struct
from array import array
from pathlib import Path

from cave_allocator import CaveAllocator
from macho_text import _commands, _text_section, _uuid

LC_SEGMENT_64 = 0x19
SCOPE = b"core-offline"
NAME = SCOPE + b"\0offline_playable_cache\0"   # 9.2.10 has no zero byte before the scope
NAME_OFFSET = len(SCOPE) + 1
MOVZ_W5_0 = 0x52800005
MOVZ_W5_1 = 0x52800025
RET = 0xD65F03C0


def _segments(data):
    for cmd, offset in _commands(data):
        if cmd == LC_SEGMENT_64:
            vmaddr, vmsize, fileoff, filesize = struct.unpack_from("<QQQQ", data, offset + 24)
            if filesize:
                yield vmaddr, fileoff, filesize


def _address(data, fileoff):
    for vmaddr, start, size in _segments(data):
        if start <= fileoff < start + size:
            return vmaddr + fileoff - start
    return None


def _branch_target(word, pc):
    """Destination of b/bl at pc, or None for another instruction."""
    if (word & 0x7C000000) != 0x14000000:
        return None
    delta = word & 0x3FFFFFF
    if delta & (1 << 25):
        delta -= 1 << 26
    return pc + delta * 4


def _bl(source, destination):
    delta = destination - source
    if delta % 4 or not -(1 << 27) <= delta < (1 << 27):
        raise ValueError("Branch target out of range")
    return 0x94000000 | ((delta >> 2) & 0x3FFFFFF)


def _adrp_page(word, pc):
    """(register, page) of an adrp, or None."""
    if (word & 0x9F000000) != 0x90000000:
        return None
    imm = ((word >> 5) & 0x7FFFF) << 2 | (word >> 29) & 3
    if imm & (1 << 20):
        imm -= 1 << 21
    return word & 31, (pc & ~0xFFF) + (imm << 12)


def _name_loads(data, words, base, length, fileoff, name):
    """Word indexes of every add x3, x3, #lo12(name) that has its adrp x3 within the 3 words before."""
    add = struct.pack("<I", 0x91000063 | ((name & 0xFFF) << 10))
    loads = []
    for match in re.finditer(re.escape(add), data[fileoff:fileoff + length]):
        index = match.start() // 4
        if not match.start() % 4 and any(
                index >= back and _adrp_page(words[index - back], base + (index - back) * 4) == (3, name & ~0xFFF)
                for back in range(1, 4)):
            loads.append(index)
    return loads


def _find_tails(words, base, loads):
    """9.2.10: every name load is followed by `b tail`, tail = movz w2 ; movz w4 ; movz w5, #0 ; b T, with the scope's
    and the name's lengths. Returns (sites, reason); a site is (branch_index, tail_address, tail words)."""
    lengths = (0x52800002 | len(SCOPE) << 5, 0x52800004 | (len(NAME) - NAME_OFFSET - 1) << 5)
    sites = []
    for index in loads:
        branch = index + 1
        tail = _branch_target(words[branch], base + branch * 4) if branch < len(words) else None
        if tail is None or words[branch] & 0xFC000000 != 0x14000000:
            return [], "the name load at %s is not followed by a branch" % hex(base + index * 4)
        first = (tail - base) // 4
        body = tuple(words[first:first + 4])
        if len(body) != 4 or body[:3] != lengths + (MOVZ_W5_0,) or body[3] & 0xFC000000 != 0x14000000:
            return [], "the default tail at %s has another shape" % hex(tail)
        sites.append((branch, tail, body))
    return sites, None


def _patch_tails(data, sites, base, fileoff):
    """Point each block's `b tail` at a copy of its tail in padding that passes 1 instead of 0."""
    caves = CaveAllocator(data)
    result = bytearray(data)
    copies = {}
    patched = []
    for branch, tail, body in sites:
        address = base + branch * 4
        if tail not in copies:
            cave = caves.allocate(address, 16)
            target = _branch_target(body[3], tail + 12)
            words = (body[0], body[1], MOVZ_W5_1, 0x14000000 | (_bl(cave + 12, target) & 0x3FFFFFF))
            offset = cave - caves.vm + caves.fileoff
            result[offset:offset + 16] = struct.pack("<4I", *words)
            copies[tail] = cave
        cave = copies[tail]
        offset = fileoff + branch * 4
        old = bytes(result[offset:offset + 4])
        result[offset:offset + 4] = struct.pack("<I", 0x14000000 | (_bl(address, cave) & 0x3FFFFFF))
        patched.append({"file_offset": offset, "address": hex(address), "from": hex(tail), "to": hex(cave),
                        "old_bytes": old.hex(), "new_bytes": result[offset:offset + 4].hex()})
    return bytes(result), patched


def find(data):
    """Returns (sites, reason). Each site: (call_file_offset, call_address, twin_address, helper_address)."""
    text = _text_section(data)
    if not text:
        return None, "not a thin arm64 Mach-O with __TEXT,__text"
    base, length, fileoff = text
    words = array("I", data[fileoff:fileoff + length - length % 4])
    def word_at(address):
        index = (address - base) // 4
        return words[index] if 0 <= index < len(words) else None

    position = data.find(NAME)
    if position < 0 or data.find(NAME, position + 1) >= 0:
        return [], "the flag's name is missing or not unique"
    name = _address(data, position + NAME_OFFSET)
    loads = _name_loads(data, words, base, length, fileoff, name)
    fragments = []
    for index in loads:
        start = index
        while start > 0 and index - start < 8 and words[start - 1] != RET:
            start -= 1
        if words[start - 1] == RET:
            fragments.append(base + start * 4)
    calls = [i for i, word in enumerate(words) if (word & 0xFC000000) == 0x94000000
             and _branch_target(word, base + i * 4) in fragments] if len(fragments) == 1 else []
    if not calls:
        tails, reason = _find_tails(words, base, loads) if loads else ([], "the flag's name is never loaded")
        if tails:
            return ("tails", tails, base, fileoff), None
        return [], "no called fragment (%d fragments) and %s" % (len(fragments), reason)
    twins = {}
    sites = []
    for index in calls:
        address = base + (index + 1) * 4
        helper = _branch_target(words[index + 1], address)
        if helper is None or (words[index + 1] & 0xFC000000) != 0x94000000 or word_at(helper) != MOVZ_W5_0:
            return [], "a call site at %s has another shape" % hex(address)
        target = _branch_target(word_at(helper + 4), helper + 4)
        if target is None or (word_at(helper + 4) & 0xFC000000) != 0x14000000:
            return [], "the default helper at %s has another shape" % hex(helper)
        if target not in twins:
            twins[target] = [base + i * 4 for i in range(len(words) - 1)
                             if words[i] == MOVZ_W5_1 and (words[i + 1] & 0xFC000000) == 0x14000000
                             and _branch_target(words[i + 1], base + (i + 1) * 4) == target]
        # Any twin does the same; the nearest one keeps the bl in range (Spotify 9.2.6's first twin is 149 MiB away).
        reachable = [twin for twin in twins[target] if -(1 << 27) <= twin - address < (1 << 27)]
        if not reachable:
            return [], "no default-true twin for %s within branch range" % hex(target)
        sites.append((fileoff + (index + 1) * 4, address, min(reachable, key=lambda twin: abs(twin - address)), helper))
    return sites, None


def patch(data):
    """Point every call site of the flag's default at its default-true twin. An unknown shape never raises: the
    executable is returned unchanged with the reason."""
    report = {"applied": False}
    sites, reason = find(data)
    if sites is None or not sites:
        report["reason"] = reason
        return data, report
    report["uuid"] = _uuid(data)
    result = bytearray(data)
    patched = []
    if sites[0] == "tails":
        try:
            result, patched = _patch_tails(data, *sites[1:])
        except ValueError as error:
            report["reason"] = str(error)
            return data, report
        sites = []
    for offset, address, twin, helper in sites:
        old = bytes(result[offset:offset + 4])
        result[offset:offset + 4] = struct.pack("<I", _bl(address, twin))
        patched.append({"file_offset": offset, "address": hex(address), "from": hex(helper), "to": hex(twin),
                        "old_bytes": old.hex(), "new_bytes": result[offset:offset + 4].hex()})
    report.update({"applied": True, "sites": patched, "scope": "core-offline.offline_playable_cache defaults to on"})
    return bytes(result), report


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("executable", type=Path, help="decrypted Spotify executable")
    parser.add_argument("--output", type=Path, help="write the patched executable here")
    args = parser.parse_args()
    patched, report = patch(args.executable.read_bytes())
    if args.output and report["applied"]:
        args.output.write_bytes(patched)
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
