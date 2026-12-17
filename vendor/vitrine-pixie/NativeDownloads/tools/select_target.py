"""Select a Pixie target profile by the IPA executable's UUID."""
import json
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
from zipfile import ZipFile

from patch_native_restrictions import layout
from target_patterns import scan, scan_context, scan_similar, find_import_stubs, related_candidates, setter_candidates, setter_initial_field_offsets, setter_limit_fields, reservation_fields, reservation_flag_offsets, manager_vtable_candidates, provider_candidates, request_failure_callback, request_function_candidates, cache_key_candidates, stream_key_candidates, offline_success_layout, cache_storage_profile, stream_success_layout

root = Path(__file__).resolve().parents[1]
NO_PROFILE = 3
# Check only, saving the chosen profile so a later build need not scan again.
profile_out = None
if sys.argv[2:3] == ["--profile-out"] and len(sys.argv) == 4:
    profile_out = Path(sys.argv.pop())
    sys.argv.pop()
ipa = Path(sys.argv[1])
with ZipFile(ipa) as archive:
    executable = next(name for name in archive.namelist()
                      if name.startswith("Payload/") and name.endswith(".app/Spotify"))
    app = executable.removesuffix("Spotify")
    archive_info = archive.read(app + "Info.plist")
    info = plistlib.loads(archive_info)
    version = info["CFBundleShortVersionString"]
    build = str(info.get("CFBundleVersion", ""))
    if not build:
        raise SystemExit("The input IPA has no Spotify CFBundleVersion; Pixie cannot validate its target build.")
    binary = archive.read(executable)
    uuid = layout(binary)[3].hex()

matches = []
for path in sorted((root / "targets").glob("spotify-*.json")):
    profile = json.loads(path.read_text())
    if profile.get("uuid", "").lower() == uuid and profile.get("spotify_version") == version:
        matches.append(path)
if len(matches) == 0:
    from discover_target import discover
    try:
        candidate = discover(binary, version, build)
    except ValueError as error:
        print(f"Automatic target discovery failed: {error}", file=sys.stderr)
    else:
        print("Discovered target; unavailable diagnostics: " +
              ", ".join(candidate["diagnostic_limitations"]), file=sys.stderr)
        if len(sys.argv) == 2:
            if profile_out:
                profile_out.write_text(json.dumps(candidate))
            print(f"discovered:{uuid}")
            raise SystemExit(0)
        with tempfile.TemporaryDirectory(prefix="pixie-target-") as directory:
            path = Path(directory) / "target.json"
            path.write_text(json.dumps(candidate))
            env = dict(os.environ, PIXIE_TARGET_PROFILE=str(path))
            raise SystemExit(subprocess.run([sys.executable, str(root / "tools/build_vitrine_9190.py"),
                                             *sys.argv[1:]], env=env).returncode)
if len(matches) != 1:
    print(f"No unique Pixie target for Spotify {version}, executable UUID {uuid}.", file=sys.stderr)
    setters = setter_candidates(binary)
    print("Restriction setter candidates from paired max_tracks references:", file=sys.stderr)
    for entry, refs in setters:
        fields = setter_initial_field_offsets(binary, entry)
        offsets = ", ".join(f"{name}={hex(value)}" for name, value in fields.items())
        print(f"  {hex(entry)} (references {', '.join(map(hex, refs))}; {offsets})", file=sys.stderr)
        try:
            layout_fields = setter_limit_fields(binary, entry)
            print("    decoded limits: " + ", ".join(
                f"{name}={hex(value)}" for name, value in layout_fields.items()), file=sys.stderr)
        except ValueError as error:
            print(f"    layout unresolved: {error}", file=sys.stderr)
    if not setters:
        print("  none", file=sys.stderr)
    cache_keys = cache_key_candidates(binary)
    print("Cache-key function candidates: " + (", ".join(
        f"{hex(item['entry'])} (owner field {hex(item['owner_field'])})" for item in cache_keys) or "none"),
        file=sys.stderr)
    stream_keys = stream_key_candidates(binary)
    print("Stream-key function candidates: " + (", ".join(
        f"{hex(item['entry'])} (latency reference {hex(item['latency_reference'])})"
        for item in stream_keys) or "none"), file=sys.stderr)
    if len(stream_keys) == 1:
        try:
            stream_layout = stream_success_layout(binary, stream_keys[0]["entry"])
            print("Stream layout guards: " + ", ".join(guard["offset"] for guard in stream_layout), file=sys.stderr)
        except ValueError as error:
            print(f"Stream layout unresolved: {error}", file=sys.stderr)
    providers = provider_candidates(binary)
    print("Provider candidates: " + (", ".join(
        f"{hex(item['provider'])} (mapping {hex(item['mapping'])}, vtable {hex(item['vtable'])})"
        for item in providers) or "none"), file=sys.stderr)
    dlsym = find_import_stubs(binary, b"_dlsym")
    print("dlsym import stubs: " + (", ".join(map(hex, dlsym)) or "none"), file=sys.stderr)
    for path in sorted((root / "targets").glob("spotify-*.json")):
        profile = json.loads(path.read_text())
        print(f"Instruction matches from {path.name}:", file=sys.stderr)
        exact = scan(binary, profile)
        windows = exact.get("key_request_window", [])
        if len(windows) == 1:
            try:
                print(f"Request failure callback: {hex(request_failure_callback(binary, windows[0]))}", file=sys.stderr)
                entries = request_function_candidates(binary, windows[0])
                print("Request function candidates: " + (", ".join(map(hex, entries)) or "none"), file=sys.stderr)
            except ValueError as error:
                print(f"Request callback unresolved: {error}", file=sys.stderr)
        for name, addresses in exact.items():
            locations = ", ".join(hex(address) for address in addresses[:5])
            suffix = f" (showing 5 of {len(addresses)})" if len(addresses) > 5 else ""
            print(f"  {name}: {locations or 'none'}{suffix}", file=sys.stderr)
    for path in sorted((root / "targets").glob("patterns-*.json")):
        catalog = json.loads(path.read_text())
        qualifier = ' (diagnostic only)' if catalog.get('diagnostic_only') else ''
        print(f"Context matches from {path.name}{qualifier}:", file=sys.stderr)
        context = scan_context(binary, catalog)
        if len(cache_keys) == 1 and 'cache_storage_owner_body' in context:
            try:
                storage = cache_storage_profile(binary, catalog, cache_keys[0]["owner_field"])
                print(f"Cache-storage guard: {storage['guard_offset']}, callers {', '.join(storage['caller_offsets'])}", file=sys.stderr)
            except ValueError as error:
                print(f"Cache-storage layout unresolved: {error}", file=sys.stderr)
        for label, key in (("Cache cipher", "export_cache_cipher_body"),
                           ("Apple cache cipher", "export_cache_cipher_apple_body")):
            hits = context.get(key, [])
            if len(hits) == 1:
                print(f"{label} candidate: {hex(hits[0])}", file=sys.stderr)
        successes = context.get("trace_success_body", [])
        if len(successes) == 1:
            print(f"Success callback body candidate: {hex(successes[0])}", file=sys.stderr)
            try:
                layout_info = offline_success_layout(binary, successes[0])
                print(f"Offline success descriptor field: {layout_info['owner_descriptor']}", file=sys.stderr)
            except ValueError as error:
                print(f"Offline success layout unresolved: {error}", file=sys.stderr)
        unseal = context.get("export_unseal_body", [])
        if len(unseal) == 1:
            print(f"Media unseal boundaries: guard={hex(unseal[0])}, observation={hex(unseal[0] + 8)}",
                  file=sys.stderr)
        blobs = context.get("export_blob_body", [])
        if len(blobs) == 1:
            print(f"Media record boundaries: blob={hex(blobs[0])}, caller={hex(blobs[0] + 0x60)}, record={hex(blobs[0] + 0x90)}",
                  file=sys.stderr)
        reservations = context.get("reservation_check", [])
        if len(setters) == 1 and len(reservations) == 1:
            try:
                limits = setter_limit_fields(binary, setters[0][0])
                counters = reservation_fields(binary, reservations[0], limits)
                tables = manager_vtable_candidates(binary, setters[0][0], reservations[0] - 0x7c)
                print("Manager vtable candidates: " + (", ".join(
                    f"{hex(table['address'])} (setter slot {table['setter_slot']}, reservation slot {table['reservation_slot']})"
                    for table in tables) or "none"), file=sys.stderr)
                flags = reservation_flag_offsets(binary, reservations[0])
                print("Reservation limit flags: " + ", ".join(
                    f"{name}={hex(value)}" for name, value in flags.items()), file=sys.stderr)
                print("Validated reservation counter candidates: " + ", ".join(
                    f"{name}={hex(value)}" for name, value in counters.items()), file=sys.stderr)
            except ValueError as error:
                print(f"Reservation layout unresolved: {error}", file=sys.stderr)
        for name, addresses in context.items():
            locations = ", ".join(hex(address) for address in addresses[:5])
            suffix = f" (showing 5 of {len(addresses)})" if len(addresses) > 5 else ""
            print(f"  {name}: {locations or 'none'}{suffix}", file=sys.stderr)
        unresolved = {name for name, addresses in context.items() if len(addresses) != 1}
        print("Similar instruction windows (matching ARM64 instructions):", file=sys.stderr)
        similar = scan_similar(binary, catalog, unresolved)
        lengths = {entry["name"]: len(bytes.fromhex(entry["bytes"])) // 4 for entry in catalog["signatures"]}
        for name, candidates in similar.items():
            formatted = ", ".join(f"{hex(address)} ({score}/{lengths[name]})" for score, address in candidates)
            print(f"  {name}: {formatted or 'none'}", file=sys.stderr)
        print("Candidate pairs retaining reference displacement:", file=sys.stderr)
        for (first, second), pairs in related_candidates(context, similar).items():
            formatted = ", ".join(f"{hex(a)} / {hex(b)}" for a, b in pairs[:5])
            print(f"  {first} / {second}: {formatted or 'none'}", file=sys.stderr)
    # Exit code 3 means only "this executable has no profile and discovery found none"; a crash
    # exits 1, so scripts/pipeline.sh can tell the two apart.
    print("A verified target profile is required before applying Pixie.", file=sys.stderr)
    raise SystemExit(NO_PROFILE)
selected = json.loads(matches[0].read_text())
if str(selected.get("spotify_build", "")) != build:
    raise SystemExit("Spotify bundle build does not match the selected Pixie target profile.")
if len(sys.argv) == 2:
    if profile_out:
        profile_out.write_text(matches[0].read_text())
    print(matches[0])
else:
    env = dict(os.environ, PIXIE_TARGET_PROFILE=str(matches[0]))
    os.execve(sys.executable, [sys.executable, str(root / "tools/build_vitrine_9190.py"), *sys.argv[1:]], env)
