import json,sys,zipfile,struct,re
from pathlib import Path
import patch_export15 as export
from patch_native_restrictions import layout
profile=json.loads((Path(__file__).resolve().parents[1] / 'targets/spotify-9.1.90.json').read_text())
sites={k:int(profile['native'][k],16) for k in ('setter','window','provider','mapping','dlsym_stub','render_callback')}
for offset in (0x40, 0x80, 0xc0, 0x100, 0x140):
    sites[f'provider_body_{offset:x}'] = sites['provider'] + offset
sites.update({'trace_'+p['name']:int(p['address'],16) for p in profile['trace_points']})
sites.update({'export_'+p[0]:p[1] for p in export.POINTS})
generated = Path(__file__).resolve().parents[1] / 'src/Generated'
for path, expression in [
    (generated / 'ExportLayout.h', r'SAPExportLayoutOffset(\d+)=UINT64_C\(0x([0-9a-f]+)\)'),
    (generated / 'CacheStorageLayout.h', r'SAPCacheStorage(Owner)Offset=UINT64_C\(0x([0-9a-f]+)\)'),
    (Path(__file__).resolve().parents[1] / 'src/Export/NativeShareCreationGuard.h',
     r'SAPShare(Wrapper|Constructor)GuardOffset UINT64_C\(0x([0-9a-f]+)\)'),
]:
    for name, offset in re.findall(expression, path.read_text()):
        sites[path.stem + '_' + name] = 0x100000000 + int(offset, 16)
sites['cache_storage_owner_body'] = 0x1099bd66c
sites['export_cache_cipher_body'] = 0x1046ff01c
sites['export_cache_cipher_apple_body'] = 0x1003dfb38
sites['export_cache_key_body'] = 0x101daf0d0
sites['export_unseal_body'] = 0x103cc61f0
sites['trace_success_body'] = 0x106231e70
sites['export_blob_body'] = 0x1020fd560
sites['reservation_check'] = 0x104c60a78
sites['export_unseal_guard']=export.BASE+export.GUARD_OFFSET
sites['export_unseal_caller']=export.BASE+export.CALLER_OFFSET
with zipfile.ZipFile(sys.argv[1]) as z:
    name=next(n for n in z.namelist() if n.startswith('Payload/') and n.endswith('.app/Spotify'))
    data=z.read(name)
_,_,segments,uuid=layout(data)
_,vm,_,off,size,_=next(s for s in segments if s[0]==b'__TEXT')
if uuid.hex() != profile['uuid']:
    raise SystemExit('Reference executable UUID does not match the profile')
out=[]
for name,address in sites.items():
    point_offset = 48 if name == 'export_unseal_body' else 0 if name in ('export_blob_body', 'trace_success_body', 'export_cache_key_body', 'export_cache_cipher_body', 'export_cache_cipher_apple_body', 'cache_storage_owner_body') else 32
    length = 0x68 if name == 'cache_storage_owner_body' else 0x60 if name == 'export_cache_cipher_body' else 0x60 if name == 'export_cache_cipher_apple_body' else 0x94 if name == 'export_blob_body' else 0x48 if name == 'trace_success_body' else 0x58 if name in ('export_unseal_body', 'export_cache_key_body') else 96
    start=off+address-vm-point_offset
    window=data[start:start+length]
    mask=bytearray(b'\xff'*len(window))
    for i in range(0,len(window),4):
        word=struct.unpack_from('<I',window,i)[0]
        # The cache-storage owner and stack slots move between releases.
        if name == 'cache_storage_owner_body' and i in (0x04, 0x10, 0x60):
            if word & 0xffc003ff not in (0xf94003e0, 0xf94003e8, 0x91000261):
                raise ValueError("Unexpected cache-storage field access")
            struct.pack_into('<I',mask,i,0xffc003ff)
            continue
        # The cache-key owner moves within its containing object.
        if name == 'export_cache_key_body' and i in (0x10, 0x18):
            if word & 0xffc003ff not in (0x3dc00000, 0xb9400008):
                raise ValueError("Unexpected cache-key field load")
            struct.pack_into('<I',mask,i,0xffc003ff)
            continue
        # The unseal routine uses build-specific immediate constants.
        if name == 'export_unseal_body' and i in (0x14, 0x24, 0x28, 0x2c):
            if word & 0x7f800000 not in (0x52800000, 0x72800000):
                raise ValueError("Unexpected unseal immediate instruction")
            struct.pack_into('<I',mask,i,0xff80001f)
            continue
        # The reservation counters and limits move between Spotify builds.
        if name == 'reservation_check' and word & 0xffc00000 in (0xb9400000, 0xb9000000, 0x39400000, 0x39000000):
            struct.pack_into('<I',mask,i,0xffc003ff)
            continue
        # PC-relative instructions carry relocatable immediates. Keep their opcode only.
        if word & 0x7c000000 == 0x14000000:
            struct.pack_into('<I',mask,i,0xfc000000)
        elif word & 0x1f000000 == 0x10000000:
            struct.pack_into('<I',mask,i,0x9f00001f)
        elif word & 0xff000010 == 0x54000000:
            struct.pack_into('<I',mask,i,0xff00001f)
        elif word & 0x7e000000 in (0x34000000,0x36000000):
            struct.pack_into('<I',mask,i,0xff00001f)
        elif word & 0x3b000000 == 0x18000000:
            struct.pack_into('<I',mask,i,0xff00001f)
    out.append({'name':name,'reference':hex(address),'offset':point_offset,'bytes':window.hex(),'mask':mask.hex()})
(Path(__file__).resolve().parents[1] / 'targets/patterns-9.1.90.json').write_text(json.dumps({'reference_uuid':uuid.hex(),'signatures':out},indent=2)+'\n')
print('wrote',len(out),'signatures')
