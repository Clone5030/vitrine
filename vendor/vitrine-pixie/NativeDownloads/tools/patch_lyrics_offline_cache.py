"""Read Spotify's offline lyrics from its SQLite table afresh, any version (from EeveeSpotifyReincarnated, GPL).

Spotify's lyrics repository looks in its in-memory cache before its offline data source, and rows written into
lyrics_offline.sqlite3 from outside do not clear that cache. In the branch the repository takes when it is offline,
this patch skips only the cache lookup, so the repository reads the SQLite row. It also makes the viewer's
isLyricsOfflineEnabled check read true at that one place, so the stored row shows without Spotify's offline-lyrics
flag. The flag itself stays as the server sends it.

The branch is located by its instruction shape, not by address or UUID. Two layouts are known:

    ldrb wA, [xB, #net]       ; repository network state (1 = offline)
    <any>
    cmp  wA, #1
    b.ne online
  layout "mov" (Spotify 9.1.90 to 9.2.2):
    add  xC, xD, #0x10        ; <- ENTRY: the cache lookup starts here
    mov  x8, xC
    bl   cache getter
    mov  x0, xC
    bl   optional check
  layout "add" (Spotify 9.2.4):
    add  x8, xD, #imm         ; <- ENTRY
    bl   cache getter
    add  x0, xD, #imm
    bl   optional check
  both:
    cmp  w0, #1
    b.ne ...
    ldr  x8, [xE, #slot]      ; <- DESTINATION: the isLyricsOfflineEnabled check
    ldrb w8, [x8, #flag]      ; becomes mov w8, #1
    cmp  w8, #1
    b.ne ...

Exactly one match is required; otherwise nothing changes and the report says why. Checked on Spotify 9.1.90,
9.2.2 and 9.2.4; Eevee also checked 9.1.92, 9.1.98 and 9.2.0. Absent from 9.1.76 and 9.1.86.
"""
import argparse
import json
import struct
from pathlib import Path

from macho_text import _text_section, _uuid

VIEWER_ENABLED = 0x52800028  # mov w8, #1, followed by the original cmp/b.ne


# Each decoder returns its operands, or None when the word is another instruction.
def _ldrb(word):
    return ((word >> 10) & 0xFFF, (word >> 5) & 31, word & 31) if (word & 0xFFC00000) == 0x39400000 else None


def _ldr_x(word):
    return (((word >> 10) & 0xFFF) * 8, (word >> 5) & 31, word & 31) if (word & 0xFFC00000) == 0xF9400000 else None


def _cmp_one(word):
    return (word >> 5) & 31 if (word & 0xFFFFFC1F) == 0x7100041F else None


def _b_ne(word):
    return (word & 0xFF00001F) == 0x54000001


def _add_x(word):
    """add xD, xN, #imm (unshifted): (imm, n, d)."""
    return ((word >> 10) & 0xFFF, (word >> 5) & 31, word & 31) if (word & 0xFFC00000) == 0x91000000 else None


def _mov_x(word):
    return ((word >> 16) & 31, word & 31) if (word & 0xFFE0FFE0) == 0xAA0003E0 else None


def _bl(word):
    return (word & 0xFC000000) == 0x94000000


def branch(source, destination):
    delta = destination - source
    if delta % 4 or not -(1 << 27) <= delta < (1 << 27):
        raise ValueError("Branch target out of range")
    return 0x14000000 | ((delta >> 2) & 0x3FFFFFF)


ENTRY = 4


def _lookup_mov(words, patched):
    """The cache lookup of layout "mov"; True when it matches. A patched entry keeps only the movs."""
    if patched:
        base = _mov_x(words[ENTRY + 1])
        base = base and base[0]
    else:
        cache = _add_x(words[ENTRY])
        base = cache[2] if cache and cache[0] == 0x10 else None
    return (base is not None and _mov_x(words[ENTRY + 1]) == (base, 8) and _bl(words[ENTRY + 2])
            and _mov_x(words[ENTRY + 3]) == (base, 0) and _bl(words[ENTRY + 4]))


def _lookup_add(words, patched):
    """The cache lookup of layout "add"; True when it matches."""
    second = _add_x(words[ENTRY + 2])
    if second is None or second[2] != 0 or not _bl(words[ENTRY + 1]) or not _bl(words[ENTRY + 3]):
        return False
    return patched or _add_x(words[ENTRY]) == (second[0], second[1], 8)


# name, lookup matcher, instructions in the lookup
LAYOUTS = (("mov", _lookup_mov, 5), ("add", _lookup_add, 4))


def _shape(words, lookup, size, patched=False):
    """Fields of a match at the start of `words`, or None. `patched`: the entry is our jump and the flag our mov."""
    first = _ldrb(words[0])
    if first is None or _cmp_one(words[2]) != first[2] or not _b_ne(words[3]):
        return None
    destination = ENTRY + size + 2
    if patched and words[ENTRY] != branch(0, (destination - ENTRY) * 4):
        return None
    if not lookup(words, patched):
        return None
    if _cmp_one(words[ENTRY + size]) != 0 or not _b_ne(words[ENTRY + size + 1]):
        return None
    slot, flag = _ldr_x(words[destination]), _ldrb(words[destination + 1])
    if slot is None or slot[2] != 8:
        return None
    if patched:
        if words[destination + 1] != VIEWER_ENABLED:
            return None
    elif flag is None or flag[1:] != (8, 8):
        return None
    if _cmp_one(words[destination + 2]) != 8 or not _b_ne(words[destination + 3]):
        return None
    return {"destination_index": destination, "network_state_offset": hex(first[0]),
            "offline_flag_offset": hex(flag[0]) if flag and not patched else None}


def find(data):
    """Return (matches, already_patched_entries); (None, None) if not arm64 Mach-O.
    A match is (entry address, entry file offset, layout name, fields)."""
    section = _text_section(data)
    if section is None:
        return None, None
    address, length, fileoff = section
    count = length // 4
    words = struct.unpack_from("<%dI" % count, data, fileoff)
    longest = max(ENTRY + size + 6 for _, _, size in LAYOUTS)
    matches, patched = [], []
    for index in range(count - longest + 1):
        if not _b_ne(words[index + 3]):  # cheap filter before decoding the window
            continue
        window = words[index:index + longest]
        entry = address + (index + ENTRY) * 4
        for name, lookup, size in LAYOUTS:
            found = _shape(window, lookup, size)
            if found:
                matches.append((entry, fileoff + (index + ENTRY) * 4, name, found))
            elif _shape(window, lookup, size, patched=True):
                patched.append(entry)
    return matches, patched


def patch(data, spotify_version=None):
    """Patch the unique offline cache lookup. An unknown shape never raises: the executable is returned unchanged
    with the reason. Raises only for an executable that already carries this patch (the builder must start clean)."""
    report = {"applied": False, "spotify_version": spotify_version}
    matches, patched = find(data)
    if matches is None:
        report["reason"] = "not a thin arm64 Mach-O with __TEXT,__text"
        return data, report
    report["uuid"] = _uuid(data)
    if patched:
        raise ValueError("Native offline lyrics cache branch is already patched")
    if len(matches) != 1:
        report["reason"] = ("offline lyrics cache branch not found in this Spotify version" if not matches
                            else "offline lyrics cache branch is ambiguous (%d matches)" % len(matches))
        report["candidates"] = [hex(entry) for entry, _, _, _ in matches]
        return data, report
    entry, offset, layout, fields = matches[0]
    steps = fields.pop("destination_index") - ENTRY
    destination = entry + steps * 4
    result = bytearray(data)
    old = bytes(result[offset:offset + 4])
    struct.pack_into("<I", result, offset, branch(entry, destination))
    flag_offset = offset + (steps + 1) * 4
    old_flag = bytes(result[flag_offset:flag_offset + 4])
    struct.pack_into("<I", result, flag_offset, VIEWER_ENABLED)
    report.update({"applied": True, "layout": layout, "entry": hex(entry), "destination": hex(destination),
                   "file_offset": offset, "old_bytes": old.hex(), "new_bytes": result[offset:offset + 4].hex(),
                   "viewer_flag_file_offset": flag_offset, "old_flag_bytes": old_flag.hex(), **fields,
                   "scope": "offline native lyrics fetch skips memory cache and reads native SQLite"})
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
