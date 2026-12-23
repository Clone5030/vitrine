#!/usr/bin/env python3
"""Makes the song match files that Vitrine DJ downloads by choice (Shared/VitrineDJ/SGDJMatch.h has the layout).

Embeat's Track2Vec (https://huggingface.co/GD-Studio/embeat-track2vec, code and weights MIT) gives a song 64 numbers, near
each other for songs that people put in the same playlists. Its songs are in order of how many playlists have them, so
a file of the first N holds the most common ones. The 280 MB of floats become 14.0 MB for 500,000 songs and 30.7 MB for all
1,093,603: the vectors are centered, turned to their main directions, rounded in steps of 0.045 and packed
direction by direction, and a song's id becomes 32 bits of its SHA-256.

    uv run --no-project --with numpy python -I song_match.py <folder with track2vec.wv and .vectors.npy> <songs> <out file>

It prints the size and the SHA-256 that SGDJMatches.m pins. Another numpy can turn a direction the other way round, which
changes the bytes and not the matches: upload the very file that was pinned.
"""
import hashlib
import pickle
import struct
import sys
import zlib

import numpy as np

STEP = 0.045


class KeyedVectors:
    pass


class Reader(pickle.Unpickler):
    """Reads the ids and nothing else: a pickle can run any code it names."""

    def find_class(self, module, name):
        if module.startswith('gensim'):
            return KeyedVectors
        if (module.split('.')[0], name) in {('numpy', 'dtype'), ('numpy', 'ndarray'), ('numpy', '_reconstruct'), ('numpy', 'scalar')}:
            return super().find_class(module.replace('numpy.core', 'numpy._core'), name)
        raise pickle.UnpicklingError(f'{module}.{name}')


def packed(column):
    """The bytes with a Huffman code, or as they are where that is no smaller."""
    raw = column.tobytes()
    coder = zlib.compressobj(9, zlib.DEFLATED, -15, 9, zlib.Z_HUFFMAN_ONLY)
    small = coder.compress(raw) + coder.flush()
    best = small if len(small) < len(raw) else raw
    return struct.pack('<I', len(best)) + best


def main():
    source, count, out = sys.argv[1], int(sys.argv[2]), sys.argv[3]
    with open(f'{source}/track2vec.wv', 'rb') as file:
        ids = Reader(file).load().__dict__['index_to_key'][:count]
    vectors = np.load(f'{source}/track2vec.wv.vectors.npy', allow_pickle=False, mmap_mode='r')[:count].astype(np.float32)
    vectors /= np.linalg.norm(vectors, axis=1, keepdims=True)
    middle = vectors.mean(0)
    _, turn = np.linalg.eigh(np.cov((vectors - middle)[::5].T))
    turn = turn[:, ::-1].astype(np.float32)
    with np.errstate(all='ignore'):   # numpy on a Mac reports divisions and overflows here that do not happen
        turned = (vectors - middle) @ turn
    if not np.isfinite(turned).all():
        sys.exit('song_match: a vector is not a number')
    steps = np.clip(np.round(turned / STEP), -127, 127).astype(np.int8)
    hashes = np.array([int.from_bytes(hashlib.sha256(i.encode()).digest()[:4], 'little') for i in ids], np.uint32)
    order = np.argsort(hashes, kind='stable')
    gaps = np.diff(hashes[order].astype(np.int64), prepend=0).astype(np.uint32)
    # Where the middle is after the turn. The turn itself is not needed: it changes no angle.
    data = b'VSM1' + struct.pack('<IIf', len(ids), 64, STEP) + (middle @ turn).astype('<f4').tobytes()
    data += b''.join(packed((gaps >> shift & 255).astype(np.uint8)) for shift in (0, 8, 16, 24))
    data += b''.join(packed(steps[order, k]) for k in range(64))
    with open(out, 'wb') as file:
        file.write(data)
    print(f'{len(ids)} songs, {len(data)} bytes, sha256 {hashlib.sha256(data).hexdigest()}')


if __name__ == '__main__':
    main()
