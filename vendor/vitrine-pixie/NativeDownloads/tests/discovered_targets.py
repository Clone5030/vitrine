"""Integration check against supplied decrypted Spotify executables.

Usage: python3 discovered_targets.py <9.2.2 Spotify> <9.2.4 Spotify> [9.2.6 Spotify]
The proprietary binaries are not included in this repository.
"""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

TOOLS = Path(__file__).resolve().parents[1] / 'tools'
sys.path.insert(0, str(TOOLS))
from discover_target import discover
from target_patterns import scan_context, scan_similar


CHECK = r'''
from pathlib import Path
import sys
from patch_imports import patch as imports
from patch_native_restrictions import patch as restrictions, guard_header
from patch_key_request_mode import patch as key, key_header
from patch_native_trace import patch as trace, header as trace_header
from patch_export_port import patch as export
from patch_export14 import header as export_header
from patch_export15 import header as unseal_header
from patch_lyrics_offline_cache import patch as lyrics
from pixie_target import target_header, cache_map_header, cache_storage_header, export_layout_header
data = Path(sys.argv[1]).read_bytes()
assert '#define SAP_SPOTIFY_BUILD "test"' in target_header()
layout_header = export_layout_header()
assert '#define SAP_EXPORT_LAYOUT_HAS_ENTRY 1' in layout_header
assert 'SAPExportLayoutEntryCode[]' in layout_header
if sys.argv[2] == '9.2.6':
    assert '#define SAP_EXPORT_LAYOUT_HAS_HELPER 1' in layout_header
    assert 'SAPExportLayoutHelperCode[]' in layout_header
else:
    assert '#define SAP_EXPORT_LAYOUT_HAS_HELPER 0' in layout_header
for patch in (imports, restrictions, lambda x: key(x, runtime_selectable=False), trace, export):
    data, _ = patch(data)
# Offline lyrics: one match, two instructions changed, and a second run refuses the patched executable.
patched, report = lyrics(data)
assert report['applied'], report
assert sum(patched[i:i + 4] != data[i:i + 4] for i in range(0, len(data), 4)) == 2
try:
    lyrics(patched)
    raise AssertionError('offline lyrics patch applied twice')
except ValueError:
    pass
for header in (guard_header, key_header, trace_header, export_header, unseal_header,
               target_header, cache_map_header, cache_storage_header, export_layout_header):
    assert header()
'''


def main():
    if len(sys.argv) not in (3, 4):
        raise SystemExit(__doc__)
    with tempfile.TemporaryDirectory(prefix='pixie-discovery-test-') as temporary:
        for version, path in zip(('9.2.2', '9.2.4', '9.2.6'), sys.argv[1:]):
            profile = discover(Path(path).read_bytes(), version, 'test')
            catalog = json.loads((TOOLS.parent / f'targets/patterns-{version}.json').read_text())
            assert catalog['diagnostic_only'] and catalog['reference_uuid'] == profile['uuid']
            expected = {f'trace_{point["name"]}': int(point['address'], 16)
                        for point in profile['trace_points']}
            expected.update({f'export_{point["name"]}': int(point['entry'], 16)
                             for point in profile['export_patch']['points']})
            hits = scan_context(Path(path).read_bytes(), catalog)
            for signature in catalog['signatures']:
                name = signature['name']
                assert hits[name] == [expected[name]] == [int(signature['reference'], 16)], name
            if version == '9.2.6':
                previous = json.loads((TOOLS.parent / 'targets/patterns-9.2.4.json').read_text())
                names = {'trace_Success', 'export_CacheKey', 'export_StreamKey', 'export_CacheCipher',
                         'export_CacheCipherApple', 'export_MediaKeyPath', 'export_UnsealedMediaKey'}
                similar = scan_similar(Path(path).read_bytes(), previous, names)
                for name in names:
                    assert expected[name] in {address for _, address in similar[name]}, name
            target = Path(temporary) / (version + '.json')
            target.write_text(json.dumps(profile))
            environment = dict(os.environ, PIXIE_TARGET_PROFILE=str(target), PYTHONPATH=str(TOOLS))
            subprocess.run([sys.executable, '-c', CHECK, path, version], env=environment, check=True)
            print(f'{version}: discovered profile, all native patches and headers passed', flush=True)


if __name__ == '__main__':
    main()
