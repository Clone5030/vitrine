"""Generate or check the current native identity header."""
import argparse
from pixie_target import ROOT, target_header, cache_map_header, export_layout_header, cache_storage_header

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    headers = {"TargetProfile.h": target_header(), "NativeCacheMapProfile.h": cache_map_header(), "ExportLayout.h": export_layout_header(), "CacheStorageLayout.h": cache_storage_header()}
    for name, expected in headers.items():
        path = ROOT / "src/Generated" / name
        if args.check:
            if not path.is_file() or path.read_text() != expected:
                raise SystemExit(f"{name} is stale; run generate_target.py")
        else:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(expected)
    if args.check:
        print("PASS: current target identity headers")

if __name__ == "__main__":
    main()
