"""Mach-O helpers shared by the Offline Backup patchers (from EeveeSpotifyReincarnated, GPL)."""
import struct

MH_MAGIC_64 = 0xFEEDFACF
LC_SEGMENT_64 = 0x19
LC_UUID = 0x1B


def _commands(data):
    ncmds = struct.unpack_from("<I", data, 16)[0]
    offset = 32
    for _ in range(ncmds):
        cmd, size = struct.unpack_from("<II", data, offset)
        yield cmd, offset
        offset += size


def _text_section(data):
    """(vmaddr, size, fileoff) of __TEXT,__text in a thin arm64 Mach-O, or None."""
    if len(data) < 32 or struct.unpack_from("<I", data, 0)[0] != MH_MAGIC_64:
        return None
    for cmd, offset in _commands(data):
        if cmd == LC_SEGMENT_64 and data[offset+8:offset+24].rstrip(b"\0") == b"__TEXT":
            nsects = struct.unpack_from("<I", data, offset + 64)[0]
            for index in range(nsects):
                section = offset + 72 + index * 80
                if data[section:section+16].rstrip(b"\0") == b"__text":
                    address, length, fileoff = struct.unpack_from("<QQI", data, section + 32)
                    if fileoff + length <= len(data):
                        return address, length, fileoff
    return None


def _uuid(data):
    for cmd, offset in _commands(data):
        if cmd == LC_UUID:
            return data[offset+8:offset+24].hex()
    return None


