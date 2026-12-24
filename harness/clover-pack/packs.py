"""Makes the packs main.m imports. The shaders are a few words that only look like Metal."""
import json, struct, sys, zipfile
from pathlib import Path

out = Path(sys.argv[1]); out.mkdir(parents=True)
MSL = 'vertex x fragment y'


def shader(id, name, kind=None, images=(), msl=MSL, **extra):
    manifest = {'images': [{'file': f, 'slot': i} for i, f in enumerate(images)]} if images else {}
    if kind: manifest['kind'] = kind
    return json.dumps({'shader': {'id': id, 'name': name, 'manifest': manifest, 'msl': msl, **extra}})


def style(id):
    return json.dumps({'style': {'id': id, 'name': id, 'engine': 1, 'css': 'b{}', 'fonts': ['Made Up']}})


def pack(name, files, how=zipfile.ZIP_DEFLATED):
    with zipfile.ZipFile(out / name, 'w', how) as z:
        for path, data in files.items(): z.writestr(path, data)


whole = {
    'My Pack/Player/a.json': shader('id-a', 'Aurora'),
    'My Pack/Player/b.json': shader('id-b', 'Brick', images=['wall.webp']),
    'My Pack/Player/id-b/wall.webp': b'picture',
    'My Pack/Lyrics/shader.json': shader('id-c', 'Chalk', 'lyrics'),
    'My Pack/Lyrics/d.json': shader('id-d', 'Dust'),              # no kind: the folder says it
    'My Pack/LockScreen/e.json': style('card-e'),
    'My Pack/Fonts/made-up/MadeUp-Regular.ttf': b'font',
    'My Pack/Fonts/made-up/OFL.txt': b'license',
    'My Pack/.DS_Store': b'x', 'My Pack/Player/.hidden.json': b'x',
    '__MACOSX/My Pack/Player/._a.json': b'x',
}
pack('whole.zip', whole)
pack('stored.zip', whole, zipfile.ZIP_STORED)
pack('flat.zip', {'a.json': shader('id-a', 'Aurora 2'), 'x/shader.json': shader('id-x', 'X'), 'y/shader.json': shader('id-y', 'Y')})
pack('partly.zip', {'Player/a.json': shader('id-a', 'Aurora'), 'Player/broken.json': '{', 'TabBar/t.json': shader('id-t', 'Tab', 'tabbar'),
                    'Player/noimage.json': shader('id-n', 'N', images=['gone.webp']), 'Player/up.json': shader('id-u', 'U', images=['../a.json'])})
pack('nothing.zip', {'readme.json': '[]', 'notes.txt': 'hello'})
pack('escape.zip', {'../../Player/a.json': shader('id-a', 'A'), '/Player/b.json': shader('id-b', 'B'), 'Fonts/../../f.ttf': b'f',
                    'Player/ok.json': shader('../id', 'Fine', images=['i.webp']), 'Player/ok/i.webp': b'i'})
pack('big.zip', {'Player/big.json': shader('id-big', 'Big', msl=MSL + ' ' * (9 << 20)), 'Player/a.json': shader('id-a', 'Aurora')})
pack('many.zip', {f'P/Player/{i}.json': shader(f'id-{i}', f'Shader {i}', msl=MSL + ' ' * 60000) for i in range(300)})
pack('slash.zip', {'Player/s.json': shader('/', 'Slash', images=['i.webp']), 'Player/s/i.webp': b'i'})
pack('same-id.zip', {'Player/p.json': shader('same', 'P', images=['p.webp']), 'Player/same/p.webp': b'p',
                     'Lyrics/l.json': shader('same', 'L', 'lyrics', images=['l.webp']), 'Lyrics/same/l.webp': b'l'})
pack('no-id.zip', {'Player/x.json': shader(None, 'Px', 'player'), 'Lyrics/x.json': shader(None, 'Lx', 'lyrics'),
                   'More/Lyrics/x.json': shader(None, 'Ly')})
pack('odd-id.zip', {'Player/foo.json': shader('foo.json', 'Foo', images=['i.webp']), 'Player/foo/i.webp': b'i',
                    'Player/zoo.json': shader('id-z', 'Zoo')})
pack('twice.zip', {'Player/1.json': shader('id-1', 'One'), 'Player/2.json': shader('id-1', 'One again')})
# Names as a Mac stores them (an accent of its own) and as older Windows tools do (code page 437, without the UTF-8 flag).
pack('accents.zip', {'Player/a.json': shader('id-a', 'Mac', images=['caf\u00e9.webp']), 'Player/a/cafe\u0301.webp': b'i',
                     'Player/caf@.json': shader('id-b', 'Windows')})
names = (out / 'accents.zip').read_bytes()
(out / 'accents.zip').write_bytes(names.replace(b'caf@.json', b'caf\x82.json'))
pack('fonts.zip', {'Player/a.json': shader('id-a', 'Aurora'), 'notes.json': '{"about": "the pack"}', 'Fonts/x/metadata.json': '{}',
                   **{f'Fonts/f{i}/F{i}.ttf': b'font' for i in range(8)}, 'Fonts/x/' + 'n' * 300 + '.ttf': b'font'})
picture = bytes(16 << 20)
pack('bomb.zip', {'Player/i.webp': picture, **{f'Player/{i:02}.json': shader(f'id-{i}', f'S{i}', images=['i.webp']) for i in range(40)}})
pack('heavy.zip', {f'Player/{i}.json': shader(f'id-{i}', f'S{i}', msl=MSL + ' ' * (7 << 20)) for i in range(12)})
for half in 'ab':
    pack(f'half-{half}.zip', {f'Player/{i}.json': shader(f'{half}-{i}', f'S{i}', msl=MSL + ' ' * (7 << 20)) for i in range(5)})
draft = {'manifest.json': '{}', 'shader.wgsl': 'fn chroma() {}'}
pack('draft.zip', draft)
pack('draft-extra.zip', {**{'d/' + k: v for k, v in draft.items()}, 'd/package.json': '{}'})

data = (out / 'whole.zip').read_bytes()
(out / 'cut.zip').write_bytes(data[:len(data) // 2])
broken = bytearray((out / 'stored.zip').read_bytes()); broken[broken.index(MSL.encode())] ^= 1
(out / 'damaged.zip').write_bytes(broken)
# Every byte of the directory changed in turn: main.m reads each of them and must not crash.
end = data.rindex(b'PK\5\6'); start, = struct.unpack_from('<I', data, end + 16)
for i in range(start, len(data)):
    b = bytearray(data); b[i] = 0xff if b[i] != 0xff else 0
    (out / f'fuzz-{i}.zip').write_bytes(b)
