"""Generate diagnostic-only patterns from a known Spotify 9.2 reference executable."""
import json
import argparse
import struct
from pathlib import Path

from discover_target import discover
from patch_native_restrictions import layout
from target_patterns import scan_context

ROOT = Path(__file__).resolve().parents[1]
REFERENCES = {
    'bedf0071845d39bbb2d096f9a8095e66': ('9.2.2', '920202587'),
    'd7a6a3ae1b3a3f7c9f9029d39340d28e': ('9.2.4', '920402656'),
    'e6a02ac3684837989354259cb0f381e9': ('9.2.6', '920602785'),
}


def generate(data, profile=None):
    _, _, segments, uuid = layout(data)
    if profile is None:
        if uuid.hex() not in REFERENCES:
            raise ValueError('Unknown reference UUID; supply a reviewed profile and output path')
        version, build = REFERENCES[uuid.hex()]
        profile = discover(data, version, build)
    else:
        if profile.get('uuid', '').lower() != uuid.hex():
            raise ValueError('Profile UUID does not match executable')
        version, build = profile.get('spotify_version'), str(profile.get('spotify_build', ''))
        if not version or not build:
            raise ValueError('Profile must contain a version and build number')
    _, vm, _, offset, size, protection = next(s for s in segments if s[0] == b'__TEXT')
    if not protection & 4:
        raise ValueError('Reference text is not executable')
    points = [point for point in profile['trace_points'] if point['name'] in ('Success', 'Failure')]
    points += profile['export_patch']['points']
    for point in points:
        address = int(point.get('address', point.get('entry', '0')), 16)
        original = bytes.fromhex(point['original'])
        start = offset + address - vm
        if not original or address < vm or address + len(original) > vm + size or data[start:start + len(original)] != original:
            raise ValueError(f"{point['name']} original instructions do not match the executable")
    sites = {f'trace_{point["name"]}': int(point['address'], 16)
             for point in profile['trace_points'] if point['name'] in ('Success', 'Failure')}
    sites.update({f'export_{point["name"]}': int(point['entry'], 16)
                  for point in profile['export_patch']['points']
                  if point['name'] in ('CacheKey', 'StreamKey', 'CacheCipher', 'CacheCipherApple',
                                       'MediaKeyPath', 'MediaKeyBlob', 'MediaRecord', 'UnsealedMediaKey')})
    if len(sites) != 10 or len(points) != 11 or len({p['name'] for p in points}) != 11:
        raise ValueError('Profile must contain the expected unique trace and export points')
    signatures = []
    for name, address in sites.items():
        start = address - 32
        if start < vm or start + 96 > vm + size or start % 4:
            raise ValueError(f'{name} outside executable text')
        window = data[offset + start - vm:offset + start - vm + 96]
        mask = bytearray(b'\xff' * len(window))
        for i in range(0, len(window), 4):
            word = struct.unpack_from('<I', window, i)[0]
            if word & 0x7c000000 == 0x14000000:
                struct.pack_into('<I', mask, i, 0xfc000000)
            elif word & 0x1f000000 == 0x10000000:
                struct.pack_into('<I', mask, i, 0x9f00001f)
            elif word & 0xff000010 == 0x54000000:
                struct.pack_into('<I', mask, i, 0xff00001f)
            elif word & 0x7e000000 in (0x34000000, 0x36000000):
                struct.pack_into('<I', mask, i, 0xff00001f)
            elif word & 0x3b000000 == 0x18000000:
                struct.pack_into('<I', mask, i, 0xff00001f)
        signatures.append({'name': name, 'reference': hex(address), 'offset': 32,
                           'bytes': window.hex(), 'mask': mask.hex()})
    catalog = {'reference_uuid': uuid.hex(), 'reference_version': version,
               'reference_build': build, 'diagnostic_only': True, 'signatures': signatures}
    hits = scan_context(data, catalog)
    for signature in signatures:
        if hits[signature['name']] != [int(signature['reference'], 16)]:
            raise ValueError(f"{signature['name']} is not unique in the reference executable")
    return catalog


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('executable', type=Path, help='unmodified Spotify executable')
    parser.add_argument('--profile', type=Path, help='reviewed profile for an executable not in the known references')
    parser.add_argument('--output', type=Path, help='destination for the diagnostic catalog')
    args = parser.parse_args()
    if args.profile and not args.output:
        parser.error('--profile requires --output')
    profile = json.loads(args.profile.read_text()) if args.profile else None
    catalog = generate(args.executable.read_bytes(), profile)
    output = args.output or ROOT / f"targets/patterns-{catalog['reference_version']}.json"
    output.write_text(json.dumps(catalog, indent=2) + '\n')
    print(f"Wrote diagnostic-only catalog: {output}; matching instructions do not verify a profile.")
