#!/usr/bin/env python3
"""Disassembles [start, stop) of a Spotify binary, each call of an objc_msgSend stub with its selector's name.

    dis.py <binary> <start> <stop>          # addresses as dyld_info -objc prints them, 0x109776338
"""
import re
import struct
import subprocess
import sys

if len(sys.argv) != 4:
    sys.exit(__doc__)
BINARY, START, STOP = sys.argv[1:]
BASE = 0x100000000
data = open(BINARY, 'rb').read()


def run(*command):
    return subprocess.run(command, capture_output=True, text=True, check=True).stdout


SEGMENTS = [(int(vm, 16), int(offset), int(size)) for vm, offset, size in
            re.findall(r'vmaddr 0x([0-9a-f]+)\n\s+vmsize 0x[0-9a-f]+\n\s+fileoff (\d+)\n\s+filesize (\d+)', run('otool', '-l', BINARY))]


def offset(address):
    return next((address - vm + file for vm, file, size in SEGMENTS if vm <= address < vm + size), None)


def selector(stub):
    """The selector of the stub `adrp x1, page; ldr x1, [x1, #offset]`, None when the code there is something else."""
    at = offset(stub)
    if at is None:
        return None
    adrp, ldr = struct.unpack_from('<II', data, at)
    if adrp & 0x9f00001f != 0x90000001 or ldr & 0xffc003ff != 0xf9400021:
        return None
    pages = (adrp >> 29 & 3) | (adrp >> 5 & 0x7ffff) << 2
    pages -= (pages & 1 << 20) << 1
    pointer, = struct.unpack_from('<Q', data, offset((stub & ~0xfff) + (pages << 12) + (ldr >> 10 & 0xfff) * 8))
    # A chained fixup: a pointer into this binary has its offset in the low 36 bits, one into another library the top bit.
    if pointer >> 63:
        return None
    name = offset(BASE + (pointer & 0xfffffffff))
    return data[name:data.index(b'\0', name)].decode('latin-1')


# Xcode's: /usr/bin/objdump ignores --start-address on this binary.
objdump = run('xcrun', '-f', 'llvm-objdump').strip()
for line in run(objdump, '-d', '--no-show-raw-insn', f'--start-address={START}', f'--stop-address={STOP}', BINARY).splitlines():
    if not re.match(r'\s*[0-9a-f]+:', line):
        continue
    line = re.sub(r' <[^>]*>', '', line)
    if m := re.search(r'\bbl?\s+(0x[0-9a-f]+)$', line):
        if name := selector(int(m.group(1), 16)):
            line += f' [{name}]'
    print(line)
