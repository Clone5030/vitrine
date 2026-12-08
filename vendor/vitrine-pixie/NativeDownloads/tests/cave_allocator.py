"""Exercise allocation in the real Mach-O padding of supplied executables."""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'tools'))
from cave_allocator import CaveAllocator
from patch_native_restrictions import branch, layout, patch_at


def check(path, setter, entries):
    data = Path(path).read_bytes()
    _, _, segments, _ = layout(data)
    _, vm, _, fileoff, _, _ = next(s for s in segments if s[0] == b'__TEXT')
    allocator = CaveAllocator(data)
    cave = allocator.allocate(setter, 48, 16)
    original = data[fileoff + setter - vm:fileoff + setter - vm + 16]
    patched, _ = patch_at(data, setter, cave, original)
    assert patched != data
    try:
        patch_at(data, setter, cave, b'\x00\x00\x00\x00' + original[4:])
    except ValueError:
        pass
    else:
        raise AssertionError('Unreplayable setter instruction was accepted')
    for entry, size, displaced in entries:
        address = allocator.allocate(entry, size, displaced)
        branch(entry, address)
        branch(address + ((size + 3) & ~3) - 4, entry + displaced)
    intervals = sorted(allocator.allocations)
    assert all(left[1] <= right[0] for left, right in zip(intervals, intervals[1:]))
    try:
        allocator.allocate(vm + 0x20000000, 16)
    except ValueError:
        pass
    else:
        raise AssertionError('Unreachable entry was accepted')


if __name__ == '__main__':
    if len(sys.argv) != 3:
        raise SystemExit('usage: cave_allocator.py <9.2.2 executable> <9.2.4 executable>')
    check(sys.argv[1], 0x1098eb350,
          [(address, 240 if i == 0 else 252 if i < 3 else 408 if i < 9 else 396,
            4 if i in (0, 9, 10, 11) else 16) for i, address in enumerate([
              0x1098d06e4, 0x1098d0a10, 0x1098d0a98, 0x1092c36e8,
              0x109ee7bcc, 0x10936b554, 0x10936b8a8, 0x1098d054c,
              0x10993139c, 0x109361888, 0x10993142c, 0x109362d60])])
    check(sys.argv[2], 0x104dc5bec,
          [(address, 240 if i == 0 else 252 if i < 3 else 408 if i < 9 else 396,
            4 if i in (0, 9, 10, 11) else 16) for i, address in enumerate([
              0x10643c460, 0x105af1cc0, 0x108b4a318, 0x103764128,
              0x109406844, 0x102e35c7c, 0x100492484, 0x10643c2c8,
              0x105fbd35c, 0x1053ad598, 0x105fbd3ec, 0x1064eca88])])
    print('Both supplied executable layouts passed')
