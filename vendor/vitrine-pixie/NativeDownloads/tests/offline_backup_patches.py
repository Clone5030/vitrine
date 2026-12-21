"""Integration check of the Offline access and Offline Backup default patches against supplied decrypted executables.

Usage: python3 offline_backup_patches.py <Spotify executable> [<Spotify executable> ...]
Both patches must apply to each executable once and refuse the patched one. Where the Offline Backup default goes
through copied tails (9.2.10), each copy must be its tail with the default 1. The binaries are not included here.
"""
from pathlib import Path
import struct
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'tools'))
import patch_offline_backup_default as backup
from patch_offline_access_default import patch as access


def word(data, address):
    for vmaddr, fileoff, size in backup._segments(data):
        if vmaddr <= address < vmaddr + size:
            return struct.unpack_from('<I', data, fileoff + address - vmaddr)[0]
    raise AssertionError(f'{address:#x} is not in the file')


def main():
    if len(sys.argv) < 2:
        raise SystemExit(__doc__)
    for path in sys.argv[1:]:
        original = Path(path).read_bytes()
        data, report = access(original)
        assert report['applied'], (path, report)
        assert not access(data)[1]['applied'], (path, 'access default patched twice')
        patched, report = backup.patch(data)
        assert report['applied'], (path, report)
        assert not backup.patch(patched)[1]['applied'], (path, 'backup default patched twice')
        for site in report['sites']:
            source, copy = int(site['from'], 16), int(site['to'], 16)
            if word(data, copy) != backup.MOVZ_W5_1:  # a copied tail, not an existing twin
                tail = [word(data, source + 4 * i) for i in range(4)]
                made = [word(patched, copy + 4 * i) for i in range(4)]
                assert made[:3] == tail[:2] + [backup.MOVZ_W5_1], (path, site)
                assert backup._branch_target(made[3], copy + 12) == backup._branch_target(tail[3], source + 12), site
        print(f'{path}: offline access and backup defaults patched ({len(report["sites"])} sites)')


if __name__ == '__main__':
    main()
