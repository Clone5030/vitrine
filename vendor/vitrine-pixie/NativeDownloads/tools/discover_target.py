"""Construct a target from independently checked native code relationships.

Unverified diagnostics are disabled, rather than borrowing another build's
structure offsets. The patchers still verify all bytes when applying a profile.
"""
import copy
import json
from pathlib import Path

from cave_allocator import CaveAllocator
from patch_native_restrictions import layout
from target_patterns import (scan, scan_context, setter_candidates, setter_limit_fields,
    reservation_fields, reservation_flag_offsets, manager_vtable_candidates,
    provider_candidates, find_import_stubs, request_failure_callback,
    request_function_candidates, cache_key_candidates, stream_key_candidates,
    cache_map_profile, cache_storage_profile, offline_success_layout, stream_success_layout)

ROOT = Path(__file__).resolve().parents[1]
BASE = json.loads((ROOT / 'targets/spotify-9.1.90.json').read_text())
CATALOG = json.loads((ROOT / 'targets/patterns-9.1.90.json').read_text())


def one(label, candidates):
    if len(candidates) != 1:
        raise ValueError(f'{label}: expected one candidate, found {len(candidates)}')
    return candidates[0]


def discover(data, version, build):
    # Imported here to avoid compiling assembly until discovery is requested.
    import patch_native_trace as trace
    import patch_export14 as export
    import patch_key_request_mode as key_mode

    _, _, segments, uuid = layout(data)
    if not uuid:
        raise ValueError('Executable UUID missing')
    _, vm, _, fileoff, size, protection = one('text segment', [s for s in segments if s[0] == b'__TEXT'])
    if vm != int(BASE['preferred_address'], 16) or protection & 5 != 5:
        raise ValueError('Unsupported preferred address or text permissions')

    def code(address, length):
        if address < vm or address + length > vm + size:
            raise ValueError(f'Code outside text: {address:#x}')
        return data[fileoff + address - vm:fileoff + address - vm + length].hex()

    exact, context = scan(data, BASE), scan_context(data, CATALOG)
    setter = one('restriction setter', setter_candidates(data))[0]
    limits = setter_limit_fields(data, setter)
    reservation = one('reservation check', context['reservation_check'])
    counters = reservation_fields(data, reservation, limits)
    reservation_flag_offsets(data, reservation)
    if counters['tracks'] + 8 != limits['music_tracks']:
        raise ValueError('Reservation and limit fields are not contiguous')
    table = one('manager vtable', manager_vtable_candidates(data, setter, reservation - 0x7c))
    provider = one('key provider', provider_candidates(data))
    window = one('key request window', exact['key_request_window'])
    request = one('key request function', request_function_candidates(data, window))
    success = one('success callback', context['trace_success_body'])
    failure = request_failure_callback(data, window)
    cache = one('cache-key function', cache_key_candidates(data))['entry']
    stream = one('stream-key function', stream_key_candidates(data))['entry']
    blob = one('media-key blob', context['export_blob_body'])
    unseal = one('unseal body', context['export_unseal_body'])
    dlsym = one('dlsym import stub', find_import_stubs(data, b'_dlsym'))
    success_layout = offline_success_layout(data, success)
    stream_layout = stream_success_layout(data, stream)
    profile = copy.deepcopy(BASE)
    profile.update(id=f'discovered-spotify-{version}-{uuid.hex()}', spotify_version=version,
                   spotify_build=str(build), uuid=uuid.hex())
    native = profile['native']
    native.update(setter=hex(setter), setter_original=code(setter, 16),
                  manager_vtable=hex(table['address']), window=hex(window),
                  window_original=code(window, 24), call_site=hex(window + 12),
                  provider=hex(provider['provider']), provider_head=code(provider['provider'], 48),
                  mapping=hex(provider['mapping']), mapping_original=code(provider['mapping'], 24),
                  dlsym_stub=hex(dlsym), dlsym_stub_head=code(dlsym, 12), render_callback='0x0')
    profile['manager_layout'] = {'reservation_counters': hex(counters['tracks']),
                                 'queue_flags': '0x0', 'key_provider': '0x0'}
    profile['diagnostic_limitations'] = ['queue flags', 'audio source graph', 'test-only provider lookup']
    profile['cache_map'] = cache_map_profile(data)
    profile['cache_storage'] = cache_storage_profile(data, CATALOG, int(profile['cache_map']['owner_field'], 16))
    profile['export_layout'] = {'owner_descriptor': success_layout['owner_descriptor'],
                                'guards': [success_layout['guard0'], success_layout['guard1'], *stream_layout]}
    if 'helper_guard' in success_layout:
        profile['export_layout']['helper_guard'] = success_layout['helper_guard']
    profile['export_layout']['entry_guard'] = success_layout['entry_guard']
    allocator = CaveAllocator(data)
    native['setter_cave'] = hex(allocator.allocate(setter, 48, 16))
    # The current build uses a fixed key mode, but the generated validation
    # header still needs a reachable, non-overlapping selector location.
    native['selector_cave'] = hex(allocator.allocate(window + 12, len(key_mode._compiled_template()), 4))
    for point, address in zip(profile['trace_points'], [window + 12, success, failure]):
        length = 4 if point['kind'] == 0 else 16
        if point['kind'] != 0 and code(address, length) != point['original']:
            raise ValueError(f'{point["name"]} callback instructions cannot be replayed')
        point['address'] = hex(address)
        point['original'] = '02008052' if point['kind'] == 0 else code(address, length)
        point['cave'] = hex(allocator.allocate(address, len(trace.template(point['kind'])) + (0 if point['kind'] == 0 else length), length))
    addresses = [cache, stream, one('cache cipher', context['export_cache_cipher_body']),
                 one('Apple cache cipher', context['export_cache_cipher_apple_body']), request, blob,
                 one('media context', context['export_MediaContext']), blob + 0x90, unseal + 8]
    for point, address in zip(profile['export_patch']['points'], addresses):
        length = len(bytes.fromhex(point['original']))
        actual = code(address, length)
        if actual != export.REPLAY_INSTRUCTIONS.get(point['kind']):
            raise ValueError(f'{point["name"]} displaced instructions changed')
        point.update(entry=hex(address), original=actual,
                     cave=hex(allocator.allocate(address, len(export.template(point['kind'])) + length, length)))
    profile['export_patch'].update(guard_offset=hex(unseal - vm), guard=code(unseal, 12),
                                   caller_offset=hex(blob + 0x60 - vm), caller=code(blob + 0x60, 24))
    return profile
