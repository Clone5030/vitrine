"""named.py <font> <out> <family, or "" for no names at all> <style> <PostScript name>: a copy of a font of this Mac under other names, so no font file has to be kept here."""
import struct
import sys

source, out, family, style, postscript = sys.argv[1:]
data = open(source, "rb").read()
count = struct.unpack(">H", data[4:6])[0]
tables = {}
for i in range(count):
    tag, _, offset, length = struct.unpack(">4sIII", data[12 + 16 * i:28 + 16 * i])
    tables[tag] = data[offset:offset + length]
names = {} if family == "" else {1: family, 2: style, 3: postscript + ";1", 4: f"{family} {style}", 5: "Version 1.0", 6: postscript}
records = strings = b""
for key, value in names.items():
    text = value.encode("utf-16-be")
    records += struct.pack(">6H", 3, 1, 0x409, key, len(text), len(strings))
    strings += text
tables[b"name"] = struct.pack(">3H", 0, len(names), 6 + len(records)) + records + strings
tables.pop(b"DSIG", None)


def checksum(table):
    table += b"\0" * (-len(table) % 4)
    return sum(struct.unpack(f">{len(table) // 4}I", table)) & 0xFFFFFFFF


power = 1
while power * 2 <= len(tables):
    power *= 2
head = data[:4] + struct.pack(">4H", len(tables), power * 16, power.bit_length() - 1, (len(tables) - power) * 16)
body = b""
for tag in sorted(tables):
    table = tables[tag]
    head += struct.pack(">4sIII", tag, checksum(table), 12 + 16 * len(tables) + len(body), len(table))
    body += table + b"\0" * (-len(table) % 4)
open(out, "wb").write(head + body)
