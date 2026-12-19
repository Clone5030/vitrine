"""Compare a diagnostic pattern catalog with an unmodified Spotify executable."""
import argparse
import json
from pathlib import Path

from patch_native_restrictions import layout
from target_patterns import scan_context, scan_similar


def compare(data, catalog):
    _, _, segments, uuid = layout(data)
    _, vm, _, offset, size, protection = next(s for s in segments if s[0] == b'__TEXT')
    if not protection & 4:
        raise ValueError('Text is not executable')
    names = {s['name'] for s in catalog['signatures']}
    if len(names) != len(catalog['signatures']):
        raise ValueError('Pattern names must be unique')
    if any(len(bytes.fromhex(s['bytes'])) % 4 for s in catalog['signatures']):
        raise ValueError('Pattern length must contain whole ARM64 instructions')
    exact = scan_context(data, catalog)
    similar = scan_similar(data, catalog, names)
    result = []
    for signature in catalog['signatures']:
        name = signature['name']
        pattern, mask = bytes.fromhex(signature['bytes']), bytes.fromhex(signature['mask'])
        candidates = []
        for score, address in similar[name]:
            start = address - signature['offset']
            if not vm <= start or start + len(pattern) > vm + size:
                raise ValueError('Candidate outside executable text')
            actual = data[offset + start - vm:offset + start - vm + len(pattern)]
            changes = []
            for i in range(0, len(pattern), 4):
                if any((actual[i+j] & mask[i+j]) != (pattern[i+j] & mask[i+j]) for j in range(4)):
                    changes.append({'relative_offset': i - signature['offset'],
                                    'reference': pattern[i:i+4].hex(), 'candidate': actual[i:i+4].hex(),
                                    'mask': mask[i:i+4].hex()})
            candidates.append({'address': hex(address), 'matched_instructions': score,
                               'total_instructions': len(pattern) // 4, 'changes': changes})
        result.append({'name': name, 'reference': signature['reference'],
                       'exact': [hex(address) for address in exact[name]], 'similar': candidates})
    return {'reference_uuid': catalog['reference_uuid'], 'candidate_uuid': uuid.hex(),
            'diagnostic_only': True, 'patterns': result}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('catalog', type=Path)
    parser.add_argument('executable', type=Path)
    parser.add_argument('--output', type=Path, help='write JSON to this path instead of stdout')
    args = parser.parse_args()
    report = compare(args.executable.read_bytes(), json.loads(args.catalog.read_text()))
    output = json.dumps(report, indent=2) + '\n'
    if args.output:
        args.output.write_text(output)
    else:
        print(output, end='')
