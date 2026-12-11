"""Find candidate native patch locations from a verified target's instruction bytes.

These candidates are diagnostics. A matching sequence alone cannot establish the
ABI, data layout, or relationships between the independent patch sites.
"""
from patch_native_restrictions import layout

SIGNATURES = (
    ("setter", "setter_original"),
    ("key_request_window", "window_original"),
    ("provider", "provider_head"),
    ("mapping", "mapping_original"),
)

def scan(data, profile):
    _, _, segments, _ = layout(data)
    text = next(segment for segment in segments if segment[0] == b"__TEXT")
    _, vm, _, file_offset, file_size, protection = text
    if protection & 4 == 0:
        raise ValueError("The __TEXT segment is not executable")
    result = {}
    for name, key in SIGNATURES:
        pattern = bytes.fromhex(profile["native"][key])
        if len(pattern) < 16:
            raise ValueError(f"Signature {name} is too short")
        addresses = []
        cursor = file_offset
        end = file_offset + file_size
        while True:
            found = data.find(pattern, cursor, end)
            if found < 0:
                break
            if (found - file_offset) % 4 == 0:
                addresses.append(vm + found - file_offset)
            cursor = found + 1
        result[name] = addresses
    return result


def scan_context(data, catalog):
    """Locate aligned masked ARM64 context windows in file-backed executable text."""
    _, _, segments, _ = layout(data)
    _, vm, _, file_offset, file_size, protection = next(
        segment for segment in segments if segment[0] == b"__TEXT")
    if protection & 4 == 0:
        raise ValueError("The __TEXT segment is not executable")
    end = file_offset + file_size
    result = {}
    for signature in catalog["signatures"]:
        pattern = bytes.fromhex(signature["bytes"])
        mask = bytes.fromhex(signature["mask"])
        point = signature["offset"]
        if len(pattern) != len(mask) or len(pattern) < 32 or point % 4 or point >= len(pattern):
            raise ValueError(f"Invalid pattern for {signature['name']}")
        # Find the longest unmasked run to avoid a byte-by-byte scan of the image.
        runs = []
        start = None
        for i, byte in enumerate(mask + b"\0"):
            if byte == 255 and start is None:
                start = i
            elif byte != 255 and start is not None:
                runs.append((start, i))
                start = None
        if not runs:
            raise ValueError(f"Pattern {signature['name']} has no anchor")
        anchor_start, anchor_end = max(runs, key=lambda run: run[1] - run[0])
        anchor = pattern[anchor_start:anchor_end]
        if len(anchor) < 8:
            raise ValueError(f"Pattern {signature['name']} has a short anchor")
        addresses = []
        cursor = file_offset + anchor_start
        while True:
            hit = data.find(anchor, cursor, end)
            if hit < 0:
                break
            window = hit - anchor_start
            if window >= file_offset and window + len(pattern) <= end and (window - file_offset) % 4 == 0:
                actual = data[window:window + len(pattern)]
                if all((a & m) == (b & m) for a, b, m in zip(actual, pattern, mask)):
                    addresses.append(vm + window - file_offset + point)
            cursor = hit + 1
        result[signature["name"]] = addresses
    return result


def scan_similar(data, catalog, names):
    """Rank instruction windows sharing an unchanged anchor; results require review."""
    _, _, segments, _ = layout(data)
    _, vm, _, file_offset, file_size, protection = next(
        segment for segment in segments if segment[0] == b"__TEXT")
    if protection & 4 == 0:
        raise ValueError("The __TEXT segment is not executable")
    end = file_offset + file_size
    result = {}
    for signature in catalog["signatures"]:
        if signature["name"] not in names:
            continue
        pattern = bytes.fromhex(signature["bytes"])
        mask = bytes.fromhex(signature["mask"])
        runs = []
        start = None
        for i, byte in enumerate(mask + b"\0"):
            if byte == 255 and start is None:
                start = i
            elif byte != 255 and start is not None:
                if i - start >= 12:
                    runs.append((start, i))
                start = None
        # Use several independent runs, allowing changes elsewhere in the window.
        runs = sorted(runs, key=lambda run: run[1] - run[0], reverse=True)[:4]
        windows = set()
        for anchor_start, anchor_end in runs:
            anchor = pattern[anchor_start:anchor_end]
            cursor = file_offset + anchor_start
            while True:
                hit = data.find(anchor, cursor, end)
                if hit < 0:
                    break
                window = hit - anchor_start
                if window >= file_offset and window + len(pattern) <= end and (window - file_offset) % 4 == 0:
                    windows.add(window)
                cursor = hit + 1
        scored = []
        for window in windows:
            actual = data[window:window + len(pattern)]
            matches = sum(all((actual[i+j] & mask[i+j]) == (pattern[i+j] & mask[i+j]) for j in range(4))
                          for i in range(0, len(pattern), 4))
            if matches >= 16:
                scored.append((matches, vm + window - file_offset + signature["offset"]))
        result[signature["name"]] = sorted(scored, key=lambda candidate: (-candidate[0], candidate[1]))[:5]
    return result


def find_import_stubs(data, symbol):
    """Resolve a Mach-O indirect symbol table to executable stub addresses."""
    import struct

    layout(data)  # Validate the load-command bounds first.
    cursor = 32
    symtab = dysym = None
    stubs = []
    for _ in range(struct.unpack_from("<I", data, 16)[0]):
        command, length = struct.unpack_from("<II", data, cursor)
        if command == 2 and length >= 24:
            symtab = struct.unpack_from("<IIII", data, cursor + 8)
        elif command == 0xB and length >= 80:
            dysym = struct.unpack_from("<18I", data, cursor + 8)
        elif command == 0x19 and length >= 72:
            count = struct.unpack_from("<I", data, cursor + 64)[0]
            if 72 + count * 80 > length:
                raise ValueError("Invalid Mach-O section table")
            for index in range(count):
                section = cursor + 72 + index * 80
                if data[section:section + 16].split(b"\0")[0] == b"__stubs":
                    address, size = struct.unpack_from("<QQ", data, section + 32)
                    first, width = struct.unpack_from("<II", data, section + 68)
                    if width == 0 or size % width:
                        raise ValueError("Invalid Mach-O stub section")
                    stubs.append((address, size // width, first, width))
        cursor += length
    if not symtab or not dysym or not stubs:
        raise ValueError("Missing symbol or stub table")
    symbol_offset, count, string_offset, string_size = symtab
    indirect_offset, indirect_count = dysym[12:14]
    if symbol_offset + 16 * count > len(data) or string_offset + string_size > len(data):
        raise ValueError("Invalid symbol table bounds")
    if indirect_offset + 4 * indirect_count > len(data):
        raise ValueError("Invalid indirect symbol table bounds")
    matches = []
    for address, length, first, width in stubs:
        if first + length > indirect_count:
            raise ValueError("Stub section exceeds indirect symbol table")
        for i in range(length):
            index = struct.unpack_from("<I", data, indirect_offset + 4 * (first + i))[0]
            if index >= count:
                continue
            string_index = struct.unpack_from("<I", data, symbol_offset + 16 * index)[0]
            if string_index >= string_size:
                raise ValueError("Invalid symbol string offset")
            start = string_offset + string_index
            stop = data.find(b"\0", start, string_offset + string_size)
            if stop < 0:
                raise ValueError("Unterminated symbol")
            if data[start:stop] == symbol:
                matches.append(address + i * width)
    return matches


def related_candidates(context, similar):
    """Report candidate pairs retaining a measured reference displacement."""
    relations = (
        ("trace_Success", "ExportLayout_0", 0x10),
        ("export_UnsealedMediaKey", "export_unseal_guard", -8),
        ("export_MediaKeyBlob", "export_unseal_caller", 0x60),
        ("export_MediaKeyBlob", "export_MediaRecord", 0x90),
    )
    def addresses(name):
        return set(context.get(name, ())) | {address for _, address in similar.get(name, ())}
    return {
        (first, second): [(a, b) for a in sorted(addresses(first))
                          for b in sorted(addresses(second)) if b - a == delta]
        for first, second, delta in relations
    }


def find_string_references(data, value):
    """Find adjacent ADRP/ADD references to an exact NUL-terminated string."""
    import struct

    _, _, segments, _ = layout(data)
    references = []
    text = next(segment for segment in segments if segment[0] == b"__TEXT")
    _, text_vm, _, text_offset, text_size, protection = text
    if protection & 4 == 0:
        raise ValueError("The __TEXT segment is not executable")
    needles = set()
    needle = value + b"\0"
    for _, vm, _, offset, size, _ in segments:
        cursor = offset
        end = offset + size
        while True:
            found = data.find(needle, cursor, end)
            if found < 0:
                break
            needles.add(vm + found - offset)
            cursor = found + 1
    if not needles:
        return references
    cursor = text_offset + 7
    end = text_offset + text_size
    while True:
        # The high byte of a 64-bit ADD immediate is 0x91.
        hit = data.find(b"\x91", cursor, end)
        if hit < 0:
            break
        cursor = hit + 1
        add_at = hit - 3
        if (add_at - text_offset) % 4 or add_at < text_offset + 4:
            continue
        add = struct.unpack_from("<I", data, add_at)[0]
        if add & 0xffc00000 != 0x91000000:
            continue
        register = (add >> 5) & 31
        adrp = struct.unpack_from("<I", data, add_at - 4)[0]
        if adrp & 0x9f00001f != 0x90000000 | register:
            continue
        pc = text_vm + add_at - 4 - text_offset
        immediate = ((adrp >> 29) & 3) | (((adrp >> 5) & 0x7ffff) << 2)
        if immediate & (1 << 20):
            immediate -= 1 << 21
        target = (pc & ~0xfff) + (immediate << 12) + ((add >> 10) & 0xfff)
        if target in needles:
            references.append(pc)
    return references



def setter_candidates(data):
    """Find guarded setter-entry candidates before paired max_tracks references."""
    import struct

    _, _, segments, _ = layout(data)
    _, vm, _, offset, size, _ = next(segment for segment in segments if segment[0] == b"__TEXT")
    refs = find_string_references(data, b"max_tracks")
    candidates = []
    for ref in refs:
        if ref + 0xa0 not in refs:
            continue
        # The 9.1.90 setter's prologue moves LR to x6, calls a stack helper,
        # restores LR, then saves x29/x30. Verify the branch opcode separately.
        begin = max(offset, offset + ref - vm - 512)
        end = offset + ref - vm
        for start in range(begin + ((offset - begin) % 4), end - 15, 4):
            first, branch, third, fourth = struct.unpack_from("<4I", data, start)
            if first == 0xaa1e03e6 and branch & 0xfc000000 == 0x94000000 and third == 0xaa0603fe and fourth == 0xa9117bfd:
                candidates.append((vm + start - offset, [ref, ref + 0xa0]))
    return candidates


def setter_initial_field_offsets(data, entry):
    """Read the first 64-bit and 32-bit unsigned loads based on the setter's x0."""
    import struct

    _, _, segments, _ = layout(data)
    _, vm, _, offset, size, _ = next(segment for segment in segments if segment[0] == b"__TEXT")
    start = offset + entry - vm
    if start < offset or start + 96 > offset + size:
        raise ValueError("Setter candidate outside executable text")
    fields = {}
    for (word,) in struct.iter_unpack("<I", data[start:start + 96]):
        if (word >> 5) & 31 != 0:
            continue
        opcode = word & 0xffc00000
        if opcode == 0xf9400000 and "first_64_bit_load" not in fields:
            fields["first_64_bit_load"] = ((word >> 10) & 0xfff) * 8
        elif opcode == 0xb9400000 and "first_32_bit_load" not in fields:
            fields["first_32_bit_load"] = ((word >> 10) & 0xfff) * 4
    return fields


def setter_limit_fields(data, entry):
    """Decode the five guarded limit loads in the candidate setter's compare block."""
    import struct

    _, _, segments, _ = layout(data)
    _, vm, _, offset, size, _ = next(segment for segment in segments if segment[0] == b"__TEXT")
    start = offset + entry - vm
    if start < offset or start + 0x68 > offset + size:
        raise ValueError("Setter compare block outside executable text")
    # The reference compare block reads x0 first, then the saved manager in x19.
    specs = (
        ("music_duration", 0x30, 0xf9400008, 8),
        ("music_tracks", 0x34, 0xb9400019, 4),
        ("episode_duration", 0x44, 0xf9400268, 8),
        ("episode_count", 0x54, 0xb9400268, 4),
        ("abp_duration", 0x64, 0xf9400268, 8),
    )
    fields = {}
    for name, instruction_offset, expected, scale in specs:
        word = struct.unpack_from("<I", data, start + instruction_offset)[0]
        if word & 0xffc003ff != expected:
            raise ValueError(f"Setter load structure changed at {name}")
        fields[name] = ((word >> 10) & 0xfff) * scale
    tracks = fields["music_tracks"]
    if (fields["music_duration"], fields["episode_count"],
        fields["episode_duration"], fields["abp_duration"]) != (
            tracks + 8, tracks + 16, tracks + 24, tracks + 32):
        raise ValueError("Setter fields do not follow the verified layout")
    return fields


def reservation_fields(data, address, setter_fields):
    """Decode paired counter checks and verify both referenced setter limits."""
    import struct

    _, _, segments, _ = layout(data)
    _, vm, _, offset, size, _ = next(segment for segment in segments if segment[0] == b"__TEXT")
    start = offset + address - vm
    if start - 32 < offset or start + 32 > offset + size:
        raise ValueError("Reservation check outside executable text")
    def word(relative):
        return struct.unpack_from("<I", data, start + relative)[0]
    def field(relative, expected):
        value = word(relative)
        if value & 0xffc003ff != expected:
            raise ValueError("Reservation check instruction changed")
        return ((value >> 10) & 0xfff) * 4
    episodes = field(-32, 0xb9400268)
    episode_limit = field(-28, 0xb9400269)
    tracks = field(0, 0xb9400268)
    track_limit = field(4, 0xb9400269)
    episode_store = field(-8, 0xb9000268)
    track_store = field(24, 0xb9000268)
    if word(-24) != 0x6b09011f or word(8) != 0x6b09011f:
        raise ValueError("Reservation comparison changed")
    if word(-12) != 0x11000508 or word(20) != 0x11000508:
        raise ValueError("Reservation increment changed")
    if (episode_limit != setter_fields["episode_count"] or track_limit != setter_fields["music_tracks"]
            or episode_store != episodes or track_store != tracks or episodes != tracks + 4):
        raise ValueError("Reservation fields do not match the setter")
    return {"tracks": tracks, "episodes": episodes}


def manager_vtable_candidates(data, setter, reservation_entry):
    """Locate tables containing both identified methods and a two-word header."""
    import struct

    _, _, segments, _ = layout(data)
    text = next(segment for segment in segments if segment[0] == b"__TEXT")
    _, text_vm, _, _, text_size, _ = text
    candidates = []
    if reservation_entry + 0x7c >= text_vm + text_size:
        raise ValueError("Reservation entry outside executable text")
    _, _, _, text_file_offset, _, _ = text
    entry_offset = text_file_offset + reservation_entry - text_vm
    expected_entry = bytes.fromhex("ff4301d1f65702a9f44f03a9fd7b04a9fd030191")
    if entry_offset < text_file_offset or data[entry_offset:entry_offset + len(expected_entry)] != expected_entry:
        raise ValueError("Reservation function entry changed")
    target = setter - text_vm
    reservation = reservation_entry - text_vm
    if not 0 <= target < text_size or not 0 <= reservation < text_size:
        raise ValueError("Manager methods are outside executable text")
    for name, vm, _, offset, size, _ in segments:
        if name != b"__DATA_CONST":
            continue
        end = offset + size
        cursor = offset
        needle = struct.pack("<I", target & 0xffffffff)
        while True:
            hit = data.find(needle, cursor, end)
            if hit < 0:
                break
            cursor = hit + 4
            if hit % 8 or hit + 8 > end:
                continue
            value = struct.unpack_from("<Q", data, hit)[0]
            if value & 0xfffffffff != target or value >> 63:
                continue
            # A matching second method must be nearby in the same table.
            for other in range(hit + 8, min(hit + 1024, end - 7), 8):
                pointer = struct.unpack_from("<Q", data, other)[0]
                if pointer >> 63 or pointer & 0xfffffffff != reservation:
                    continue
                header = hit - 8
                while header - 8 >= offset and hit - header <= 4096:
                    if (struct.unpack_from("<Q", data, header)[0] == 0
                            and struct.unpack_from("<Q", data, header - 8)[0] == 0):
                        table = header + 8
                        first = struct.unpack_from("<Q", data, table)[0]
                        if not first >> 63 and 0 < first & 0xfffffffff < text_size:
                            candidates.append({"address": vm + table - offset,
                                               "setter_slot": (hit - table) // 8,
                                               "reservation_slot": (other - table) // 8})
                        break
                    header -= 8
    return candidates


def provider_candidates(data):
    """Locate the mode-mapping routine and its vtable entry from guarded code."""
    import struct

    _, _, segments, _ = layout(data)
    _, text_vm, _, text_offset, text_size, _ = next(s for s in segments if s[0] == b"__TEXT")
    data_segment = next(s for s in segments if s[0] == b"__DATA_CONST")
    _, data_vm, _, data_offset, data_size, _ = data_segment
    mapping = bytes.fromhex("f60301aa5f080071480080520815881a5f000071")
    prologue = bytes.fromhex("ff0306d1fc6f12a9fa6713a9f85f14a9f65715a9f44f16a9fd7b17a9fdc30591")
    candidates = []
    cursor = text_offset
    end = text_offset + text_size
    while True:
        hit = data.find(mapping, cursor, end)
        if hit < 0:
            break
        cursor = hit + 4
        if (hit - text_offset) % 4 or hit + 24 > end:
            continue
        last = struct.unpack_from("<I", data, hit + 20)[0]
        if last & 0xffffffe0 != 0x1a9f1500:
            continue
        entry = data.rfind(prologue, max(text_offset, hit - 512), hit)
        if entry < 0 or (entry - text_offset) % 4:
            continue
        address = text_vm + entry - text_offset
        needle = struct.pack("<I", address - text_vm)
        position = data_offset
        while True:
            pointer = data.find(needle, position, data_offset + data_size)
            if pointer < 0:
                break
            position = pointer + 4
            if pointer % 8 or pointer < data_offset + 32 or pointer + 8 > data_offset + data_size:
                continue
            word = struct.unpack_from("<Q", data, pointer)[0]
            if word >> 63 or word & 0xfffffffff != address - text_vm:
                continue
            if data[pointer - 32:pointer - 16] != b"\0" * 16:
                continue
            candidates.append({"provider": address, "mapping": text_vm + hit - text_offset,
                               "vtable": data_vm + pointer - data_offset - 16})
    return candidates


def request_failure_callback(data, window):
    """Resolve the failure callback placed in the guarded request closure."""
    import struct

    _, _, segments, _ = layout(data)
    _, vm, _, offset, size, _ = next(segment for segment in segments if segment[0] == b"__TEXT")
    at = offset + window - vm - 0x20
    if at < offset or at + 0x38 > offset + size:
        raise ValueError("Request callback window outside executable text")
    adrp, add, pair, load, method = struct.unpack_from("<5I", data, at)
    if (adrp & 0x9f00001f != 0x90000008 or add & 0xffc003ff != 0x91000108
            or pair != 0xa90423e9 or load != 0xf94002e8 or method != 0xf9400909):
        raise ValueError("Request callback closure changed")
    immediate = ((adrp >> 29) & 3) | (((adrp >> 5) & 0x7ffff) << 2)
    if immediate & (1 << 20):
        immediate -= 1 << 21
    pc = vm + at - offset
    address = (pc & ~0xfff) + (immediate << 12) + ((add >> 10) & 0xfff)
    if not vm <= address < vm + size or address % 4:
        raise ValueError("Failure callback outside executable text")
    return address


def request_function_candidates(data, window):
    """Locate guarded function entries preceding the native request call."""
    _, _, segments, _ = layout(data)
    _, vm, _, offset, size, protection = next(s for s in segments if s[0] == b"__TEXT")
    if protection & 4 == 0 or not vm <= window < vm + size:
        raise ValueError("Request window outside executable text")
    request_failure_callback(data, window)
    prologue = bytes.fromhex(
        "ff4305d1fc6f0fa9fa6710a9f85f11a9"
        "f65712a9f44f13a9fd7b14a9fd030591"
    )
    end = offset + window - vm
    begin = max(offset, end - 0x800)
    cursor = begin
    entries = []
    while True:
        hit = data.find(prologue, cursor, end)
        if hit < 0:
            break
        if (hit - offset) % 4 == 0:
            entries.append(vm + hit - offset)
        cursor = hit + 4
    return entries


def cache_key_candidates(data):
    """Find the cache-key copy function and decode its owner field."""
    import struct

    _, _, segments, _ = layout(data)
    _, vm, _, offset, size, protection = next(s for s in segments if s[0] == b"__TEXT")
    if protection & 4 == 0:
        raise ValueError("Cache-key search requires executable text")
    prefix = bytes.fromhex("ff0301d1fd7b03a9fdc30091e20308aa")
    copy = bytes.fromhex(
        "2000c03de043813c281040b9e82700b928504039e8a30039"
        "ffa70039282c4079e8570079e003009181058052"
    )
    result = []
    cursor = offset
    end = offset + size
    while True:
        hit = data.find(copy, cursor, end)
        if hit < 0:
            break
        cursor = hit + 4
        if (hit - offset) % 4 or hit + len(copy) + 8 > end:
            continue
        for prelude_size in (0x20, 0x24):
            entry = hit - prelude_size
            if entry < offset or data[entry:entry + len(prefix)] != prefix:
                continue
            words = struct.unpack_from("<" + "I" * ((prelude_size - 0x10) // 4), data, entry + 0x10)
            if prelude_size == 0x20:
                owner_load, save_vector, length_load, save_length = words
                if (owner_load & 0xffc003ff != 0x3dc00000 or save_vector != 0x3d8003e0
                        or length_load & 0xffc003ff != 0xb9400008 or save_length != 0xb90013e8):
                    continue
                owner = ((owner_load >> 10) & 0xfff) * 16
                length_field = ((length_load >> 10) & 0xfff) * 4
            else:
                length_load, save_length, owner_add, load_vector, save_vector = words
                if (length_load & 0xffc003ff != 0xb9400008 or save_length != 0xb90013e8
                        or owner_add & 0xffc003ff != 0x91000008
                        or load_vector != 0x3dc00100 or save_vector != 0x3d8003e0):
                    continue
                owner = (owner_add >> 10) & 0xfff
                length_field = ((length_load >> 10) & 0xfff) * 4
            if length_field != owner + 16:
                continue
            call, restore = struct.unpack_from("<II", data, hit + len(copy))
            if call & 0xfc000000 != 0x94000000 or restore != 0xa9437bfd:
                continue
            result.append({"entry": vm + entry - offset, "owner_field": owner})
    return result


def stream_key_candidates(data):
    """Find the stream-key handler via its latency label and guarded entry."""
    import struct

    _, _, segments, _ = layout(data)
    _, vm, _, offset, size, protection = next(s for s in segments if s[0] == b"__TEXT")
    if protection & 4 == 0:
        raise ValueError("Stream-key search requires executable text")
    prefix = bytes.fromhex(
        "ff0302d1f65705a9f44f06a9fd7b07a9fdc30191f40301aa"
    )
    result = []
    for reference in find_string_references(data, b"ms_key_latency"):
        entry = reference - 0x38
        start = offset + entry - vm
        if start < offset or start + 0x48 > offset + size:
            continue
        if data[start:start + len(prefix)] != prefix:
            continue
        call = struct.unpack_from("<I", data, start + 0x18)[0]
        test = struct.unpack_from("<I", data, start + 0x1c)[0]
        load = struct.unpack_from("<I", data, start + 0x30)[0]
        branch = struct.unpack_from("<I", data, start + 0x34)[0]
        if (call & 0xfc000000 != 0x94000000 or test & 0xff00001f != 0x37000000
                or load != 0xf9435675 or branch & 0xff00001f != 0xb4000015):
            continue
        result.append({"entry": entry, "latency_reference": reference})
    return result


def reservation_flag_offsets(data, address):
    """Decode the two one-byte flags read and set by the reservation checks."""
    import struct

    _, _, segments, _ = layout(data)
    _, vm, _, offset, size, protection = next(s for s in segments if s[0] == b"__TEXT")
    start = offset + address - vm
    if protection & 4 == 0 or start < offset or start + 0x50 > offset + size:
        raise ValueError("Reservation flags outside executable text")

    def flag(load_offset, store_offset):
        load = struct.unpack_from("<I", data, start + load_offset)[0]
        store = struct.unpack_from("<I", data, start + store_offset)[0]
        if load & 0xffc003ff != 0x39400268 or store & 0xffc003ff != 0x39000268:
            raise ValueError("Reservation flag instructions changed")
        read_offset = (load >> 10) & 0xfff
        if read_offset != (store >> 10) & 0xfff:
            raise ValueError("Reservation flag load and store disagree")
        return read_offset

    episode = flag(0x24, 0x30)
    track = flag(0x40, 0x4c)
    if episode != track + 1:
        raise ValueError("Reservation flags are not adjacent")
    return {"track_limit_flag": track, "episode_limit_flag": episode}


def cache_map_profile(data):
    """Build the cache-map guard from one unambiguous cache-key function."""
    candidates = cache_key_candidates(data)
    if len(candidates) != 1:
        raise ValueError(f"Expected one cache-key function, found {len(candidates)}")
    candidate = candidates[0]
    _, _, segments, _ = layout(data)
    _, vm, _, offset, size, _ = next(s for s in segments if s[0] == b"__TEXT")
    start = offset + candidate["entry"] - vm + 0x10
    if start < offset or start + 20 > offset + size:
        raise ValueError("Cache-map guard outside executable text")
    return {
        "guard_offset": hex(candidate["entry"] - vm + 0x10),
        "guard": data[start:start + 20].hex(),
        "owner_field": hex(candidate["owner_field"]),
    }


def descriptor_access(data, vm, offset, size, address, argument):
    """Verify a short, straight-line ARM64 descriptor call and one outlined helper."""
    import struct

    owner = ('owner',)
    callback_result = ('callback_result',)
    regs = {0: owner, 1: callback_result, 19: owner, argument + 1: callback_result}
    loads = set()
    helper_guard = None

    def word(pc):
        if pc % 4 or not vm <= pc <= vm + size - 4:
            raise ValueError('Descriptor access outside executable text')
        return struct.unpack_from('<I', data, offset + pc - vm)[0]

    def step(insn):
        if insn == 0xd503201f:  # nop
            return
        if insn & 0xffe0ffe0 == 0xaa0003e0:  # mov xD, xM
            dst, src = insn & 31, (insn >> 16) & 31
            if dst >= 18 or src not in regs:
                raise ValueError('Unsupported descriptor register flow')
            regs[dst] = regs[src]
            return
        dst, src = insn & 31, (insn >> 5) & 31
        if dst >= 18 or src == 31 or src not in regs:
            raise ValueError('Unsupported descriptor register flow')
        if insn & 0xffc00000 == 0xf9400000:
            regs[dst] = ('load', regs[src], ((insn >> 10) & 0xfff) * 8)
            if regs[dst] in loads:
                raise ValueError('Repeated descriptor memory load')
            loads.add(regs[dst])
        elif insn & 0xffc00000 == 0x91000000:
            regs[dst] = ('add', regs[src], (insn >> 10) & 0xfff)
        else:
            raise ValueError('Unsupported descriptor instruction')

    pc = address
    for _ in range(10):
        insn = word(pc)
        if insn & 0xfffffc1f == 0xd63f0000:  # blr
            method = regs.get((insn >> 5) & 31)
            obj = ('load', owner, 0x18)
            if regs.get(0) != obj or method != ('load', ('load', obj, 0), 0x10):
                raise ValueError('Descriptor receiver or method flow changed')
            value = regs.get(argument)
            if (not isinstance(value, tuple) or len(value) != 3 or value[0] != 'add'
                    or value[2] != 4 or not isinstance(value[1], tuple)
                    or len(value[1]) != 3 or value[1][:2] != ('load', owner)
                    or value[1][2] == 0x18 or (argument == 2 and value[1][2] == 0x28)):
                raise ValueError('Descriptor argument flow changed')
            if argument == 2 and regs.get(1) != ('load', owner, 0x28):
                raise ValueError('Descriptor companion argument changed')
            if regs.get(argument + 1) != callback_result:
                raise ValueError('Callback result argument changed')
            used = set()
            def collect(expr):
                if isinstance(expr, tuple) and len(expr) == 3:
                    if expr[0] == 'load':
                        used.add(expr)
                    collect(expr[1])
            for expr in (regs[0], method, value, regs.get(1)):
                collect(expr)
            if not loads <= used:
                raise ValueError('Unverified descriptor memory load')
            end = pc + 4
            guard = {'offset': hex(address - vm),
                     'bytes': data[offset + address - vm:offset + end - vm].hex()}
            return value[1][2], guard, helper_guard
        if insn & 0xfc000000 == 0x94000000:  # bl, at most one leaf helper
            if helper_guard is not None:
                raise ValueError('Multiple descriptor helpers')
            displacement = insn & 0x03ffffff
            if displacement & 0x02000000:
                displacement -= 0x04000000
            helper = pc + displacement * 4
            for n in range(10):
                instruction = word(helper + n * 4)
                if instruction == 0xd65f03c0:  # ret
                    end = helper + (n + 1) * 4
                    helper_guard = {'offset': hex(helper - vm),
                                    'bytes': data[offset + helper - vm:offset + end - vm].hex()}
                    break
                step(instruction)
            else:
                raise ValueError('Descriptor helper too long')
        else:
            step(insn)
        pc += 4
    raise ValueError('Descriptor access too long')


def offline_success_layout(data, success):
    """Decode the direct callback target and its guarded descriptor field."""
    import struct

    _, _, segments, _ = layout(data)
    _, vm, _, offset, size, protection = next(s for s in segments if s[0] == b"__TEXT")
    start = offset + success - vm
    if protection & 4 == 0 or start < offset or start + 0x48 > offset + size:
        raise ValueError("Success callback outside executable text")
    code = data[start:start + 0x48]
    prologue = bytes.fromhex("ff4301d1f44f03a9fd7b04a9fd030191")
    body = bytes.fromhex("130040f92000c03de003803d20c0c03ce0c3803c688640f8000540f9ff2300b9e1030091")
    if code[:16] != prologue or code[16:52] != body:
        raise ValueError("Success callback layout changed")
    call = struct.unpack_from("<I", code, 0x34)[0]
    if call & 0xfc000000 != 0x94000000:
        raise ValueError("Success callback call changed")
    displacement = call & 0x03ffffff
    if displacement & 0x02000000:
        displacement -= 0x04000000
    target = success + 0x34 + 4 * displacement
    target_start = offset + target - vm
    if target_start < offset or target_start + 0x3c > offset + size:
        raise ValueError("Success callback target outside executable text")
    target_code = data[target_start:target_start + 0x3c]
    prefix = bytes.fromhex("f44fbea9fd7b01a9fd430091")
    suffix = bytes.fromhex("f30300aa282040b91f090071")
    if target_code[:12] != prefix or target_code[16:28] != suffix:
        raise ValueError("Success callback target entry changed")
    arguments = {bytes.fromhex('e20301aa'): 1, bytes.fromhex('e30301aa'): 2}
    argument = arguments.get(bytes(target_code[12:16]))
    if argument is None:
        raise ValueError("Success callback target entry changed")
    field, guard, helper = descriptor_access(data, vm, offset, size, target + 0x24, argument)
    branch_eq, branch_nz = struct.unpack_from('<II', target_code, 0x1c)
    if branch_eq & 0xff00001f != 0x54000000 or branch_nz & 0xff00001f != 0x35000008:
        raise ValueError('Success callback target branches changed')
    def branch_destination(instruction, pc):
        immediate = (instruction >> 5) & 0x7ffff
        if immediate & (1 << 18):
            immediate -= 1 << 19
        return pc + immediate * 4
    destinations = (branch_destination(branch_eq, target + 0x1c),
                    branch_destination(branch_nz, target + 0x20))
    end = target + 0x24 + len(bytes.fromhex(guard['bytes']))
    if (destinations[0] == destinations[1] or
            any(not end <= dest < min(target + 0x100, vm + size) for dest in destinations)):
        raise ValueError('Success callback branch targets changed')
    result = {
        "owner_descriptor": hex(field),
        "guard0": {"offset": hex(success - vm + 0x10), "bytes": code[0x10:0x38].hex()},
        "guard1": guard,
        "entry_guard": {"offset": hex(target - vm), "bytes": target_code[:0x24].hex()},
    }
    if helper:
        result['helper_guard'] = helper
    return result


def cache_storage_profile(data, catalog, owner_field):
    """Resolve the storage guard and its two structurally equivalent callers."""
    import struct

    matches = scan_context(data, {"signatures": [
        item for item in catalog["signatures"] if item["name"] == "cache_storage_owner_body"
    ]})
    candidates = matches.get("cache_storage_owner_body", [])
    if len(candidates) != 1:
        raise ValueError(f"Expected one cache-storage body, found {len(candidates)}")
    address = candidates[0]
    _, _, segments, _ = layout(data)
    _, vm, _, offset, size, _ = next(s for s in segments if s[0] == b"__TEXT")
    start = offset + address - vm
    if start < offset or start + 104 > offset + size:
        raise ValueError("Cache-storage guard outside executable text")
    guard = data[start:start + 104]
    owner_add = struct.unpack_from("<I", guard, 0x60)[0]
    if owner_add & 0xffc003ff != 0x91000261 or ((owner_add >> 10) & 0xfff) != owner_field:
        raise ValueError("Cache-storage owner field does not match cache-key owner")

    def branch_target(relative):
        instruction = struct.unpack_from("<I", guard, relative)[0]
        if instruction & 0xfc000000 != 0x94000000:
            raise ValueError("Cache-storage call changed")
        displacement = instruction & 0x03ffffff
        if displacement & 0x02000000:
            displacement -= 0x04000000
        target = address + relative + displacement * 4
        if not vm <= target < vm + size:
            raise ValueError("Cache-storage call outside executable text")
        return target

    if branch_target(0x18) != branch_target(0x24) or branch_target(0x1c) != branch_target(0x28):
        raise ValueError("Cache-storage caller pairs disagree")
    return {
        "guard_offset": hex(address - vm),
        "guard": guard.hex(),
        "caller_offsets": [hex(address - vm + 0x20), hex(address - vm + 0x2c)],
    }


def stream_success_layout(data, entry):
    """Resolve the stream handler's two outlined field-access helpers."""
    import struct

    _, _, segments, _ = layout(data)
    _, vm, _, offset, size, protection = next(s for s in segments if s[0] == b"__TEXT")
    if protection & 4 == 0:
        raise ValueError("Stream handler text is not executable")

    def instruction(address):
        if address % 4 or not vm <= address <= vm + size - 4:
            raise ValueError("Stream handler branch outside executable text")
        return struct.unpack_from("<I", data, offset + address - vm)[0]

    def target(address, opcode):
        value = instruction(address)
        if value & 0xfc000000 != opcode:
            raise ValueError("Stream handler branch changed")
        displacement = value & 0x03ffffff
        if displacement & 0x02000000:
            displacement -= 0x04000000
        return address + displacement * 4

    prefix = bytes.fromhex("ff0302d1f65705a9f44f06a9fd7b07a9fdc30191f40301aa")
    start = offset + entry - vm
    if start < offset or start + len(prefix) > offset + size or data[start:start + len(prefix)] != prefix:
        raise ValueError("Stream handler entry changed")

    def resolve(call):
        address = target(call, 0x94000000)
        visited = set()
        for _ in range(4):
            if address in visited:
                raise ValueError("Cycle in outlined stream helper")
            visited.add(address)
            if instruction(address) & 0xfc000000 != 0x14000000:
                return address
            address = target(address, 0x14000000)
        raise ValueError("Outlined stream helper chain too long")

    first = resolve(entry + 0x18)
    second = resolve(entry + 0x20)
    if tuple(instruction(first + i * 4) for i in range(3)) != (0xf9400015, 0xaa1503e0, 0xf8420413):
        raise ValueError("Stream callback capture layout changed")
    if (instruction(second), instruction(second + 4)) != (0x910022a0, 0x91024261):
        raise ValueError("Stream callback key destination changed")
    if instruction(second + 8) & 0xfc000000 != 0x14000000:
        raise ValueError("Stream callback destination branch changed")

    return [
        {"offset": hex(address - vm),
         "bytes": data[offset + address - vm:offset + address - vm + 12].hex()}
        for address in (first, second)
    ]
