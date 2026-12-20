"""Allocate branch-reachable, disjoint space in verified executable padding."""
from patch_native_restrictions import branch, layout, text_tail_padding


class CaveAllocator:
    def __init__(self, data, header_reserve=0x1000):
        end, first, segments, _ = layout(data)
        _, self.vm, _, self.fileoff, self.filesize, protection = next(
            segment for segment in segments if segment[0] == b'__TEXT')
        if protection & 5 != 5:
            raise ValueError('Text is not executable and readable')
        tail_start, tail_end = text_tail_padding(data)
        # Leave space for load commands inserted by the IPA build.
        self.regions = [(end + header_reserve, first), (tail_start, tail_end)]
        self.data = data
        self.allocations = []

    def allocate(self, entry, size, displaced_length=4):
        if size <= 0 or displaced_length <= 0 or displaced_length % 4:
            raise ValueError('Invalid trampoline size or displaced instruction length')
        size = (size + 3) & ~3
        for start, end in self.regions:
            position = (start + 15) & ~15
            while position + size <= end:
                address = self.vm + position - self.fileoff
                try:
                    branch(entry, address)
                    # The return branch may appear anywhere in the allocated block.
                    branch(address + size - 4, entry + displaced_length)
                    branch(address, entry + displaced_length)
                except ValueError:
                    position += 16
                    continue
                if any(position < other_end and position + size > other_start
                       for other_start, other_end in self.allocations):
                    position += 16
                    continue
                if any(self.data[position:position + size]):
                    position += 16
                    continue
                self.allocations.append((position, position + size))
                return address
        raise ValueError(f'No verified branch-reachable padding for {entry:#x} ({size} bytes)')
