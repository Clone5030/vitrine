"""Pixie 1.5: make Spotify request offline keys with argument 0 ("mov w2, #0" at the offline key request call).

The call site is found by its surrounding code, on any Spotify version: tools/key_request_shapes.json lists
the known code windows. Exactly one of them must occur (4-byte aligned, in executable __TEXT); the call
site is at its declared distance from the window and must still be the original "mov w2, #1". No UUID,
version or absolute address is used. Nothing is added to the executable and nothing changes at runtime.
"""
import json
import struct
from pathlib import Path

from patch_native_restrictions import layout

SHAPES = Path(__file__).with_name("key_request_shapes.json")
MODE_ZERO = 0x52800002   # mov w2, #0
MODE_ONE = 0x52800022    # mov w2, #1


def shapes():
    """Each known window, plus the same window already carrying mov w2, #0 when the call site lies inside it."""
    out = []
    for s in json.loads(SHAPES.read_text())["shapes"]:
        window, delta = bytes.fromhex(s["window_original"]), int(s["call_site_delta"])
        out.append((window, delta))
        if 0 <= delta <= len(window) - 4 and struct.unpack_from("<I", window, delta)[0] == MODE_ONE:
            patched = bytearray(window)
            struct.pack_into("<I", patched, delta, MODE_ZERO)
            out.append((bytes(patched), delta))
    return out


def patch(data):
    """Write mov w2, #0 at the call site found by shape. An unknown shape never raises: the build continues."""
    _, _, segments, _ = layout(data)
    text = next(s for s in segments if s[0] == b'__TEXT')
    _, vm, _, fileoff, filesize, _ = text
    end = fileoff + filesize
    matches = []
    for pattern, delta in shapes():
        at = data.find(pattern, fileoff, end)
        while at >= 0:
            if at % 4 == 0:
                matches.append((at, delta))
            at = data.find(pattern, at + 1, end)
    if len(matches) != 1:
        return data, {"applied": False, "reason": "the key-request call-site shape is missing or ambiguous (%d)" % len(matches)}
    window, delta = matches[0]
    call_site = window + delta
    if call_site % 4 or not fileoff <= call_site <= end - 4:
        return data, {"applied": False, "reason": "the key-request call site is outside executable text"}
    old = struct.unpack_from("<I", data, call_site)[0]
    address = vm + call_site - fileoff
    if old == MODE_ZERO:
        return data, {"applied": True, "already_applied": True, "caller": hex(address)}
    if old != MODE_ONE:
        return data, {"applied": False, "reason": "unexpected instruction at the key-request call site: 0x%08x" % old}
    result = bytearray(data)
    struct.pack_into("<I", result, call_site, MODE_ZERO)
    return bytes(result), {"applied": True, "caller": hex(address), "caller_file_offset": call_site,
        "original_mode": 1, "initial_mode": 0, "native_callbacks_and_persistence_unchanged": True,
        "implementation": "direct mov w2, #0; call site located by code shape, no address or UUID"}


# The generic build and the targeted build use the same shape-located patch.
generic_static_patch = patch
