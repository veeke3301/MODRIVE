"""Generate disposable, licence-free glTF test meshes. No fixture is bundled in the game."""
import json
import struct
import sys
import zipfile
import zlib
from pathlib import Path

OUT = Path(sys.argv[1])
OUT.mkdir(exist_ok=True, parents=True)


def chunk(tag, data):
    return struct.pack('>I', len(data)) + tag + data + struct.pack('>I', zlib.crc32(tag+data))


def png():
    return (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', 1, 1, 8, 2, 0, 0, 0))
            + chunk(b'IDAT', zlib.compress(b'\x00\x90\x46\x43')) + chunk(b'IEND', b''))


def glb(w, h, d, **extra):
    pts = [(x*w, y*h, z*d) for y in (0, 1) for z in (-1, 1) for x in (-1, 1)]
    idx = [4, 6, 7, 4, 7, 5, 0, 1, 3, 0, 3, 2, 0, 2, 6, 0, 6, 4, 1, 5, 7, 1, 7, 3,
           0, 4, 5, 0, 5, 1, 2, 3, 7, 2, 7, 6]
    data = b''.join(struct.pack('<fff', *v) for v in pts) + struct.pack('<36H', *idx)
    doc = dict(asset=dict(version='2.0'), scene=0, scenes=[dict(nodes=[0])], nodes=[dict(mesh=0)],
               meshes=[dict(primitives=[dict(attributes={'POSITION': 0}, indices=1, material=0)])],
               materials=[dict(name='body')], buffers=[dict(byteLength=len(data))],
               bufferViews=[dict(buffer=0, byteLength=96), dict(buffer=0, byteOffset=96, byteLength=72)],
               accessors=[dict(bufferView=0, componentType=5126, count=8, type='VEC3',
                               min=[-w, 0, -d], max=[w, h, d]),
                          dict(bufferView=1, componentType=5123, count=36, type='SCALAR')])
    doc.update(extra)
    hdr = json.dumps(doc).encode()
    hdr += b' ' * (-len(hdr) % 4)
    return (struct.pack('<4sIII4s', b'glTF', 2, 28+len(hdr)+len(data), len(hdr), b'JSON') + hdr
            + struct.pack('<I4s', len(data), b'BIN\0') + data)


def package(filename, files):
    with zipfile.ZipFile(OUT/filename, 'w', compression=zipfile.ZIP_DEFLATED) as z:
        for path, data in files.items():
            z.writestr(path, data)


def mod(key, kind='car', files=None, **extra):
    meta = dict(id=key, type=kind, name=key.title(), schema=1, version='1.0', model='scene.glb')
    meta.update(extra)
    package(key+'.zip', {'mod.json': json.dumps(meta), **(files or {'scene.glb': car})})


car = glb(0.9, 1.25, 2.0)
(OUT/'car.glb').write_bytes(car)
(OUT/'broken.glb').write_bytes(car[:45])
(OUT/'url.glb').write_bytes(glb(1, 1, 1, images=[dict(uri='external.png')]))
(OUT/'loop.glb').write_bytes(glb(1, 1, 1, nodes=[dict(mesh=0, children=[0])]))
mod('copper', dependencies=['tones'], materials={'body': dict(albedo='tones:base.png', metallic=0.7)})
mod('tones', 'library', {'base.png': png()})
mod('missing', materials={'body': dict(albedo='unknown.png'), 'unknown': {}})
mod('field', 'map', {'scene.glb': glb(70, 0.1, 70)}, spawn=[0, 0.2, 10])
mod('seat', 'interior', offset=[0.1, 0.2, 0.3])
mod('bad_id', id='../oops')
mod('oversize', scale=300)
mod('bad_dep', dependencies=[0])
mod('bad_manifest', materials=[])
mod('missing_model', model='other.glb')
package('traversal.zip', {'../oops': b'X'})
package('foreign.zip', {'vehicles/a/car.jbeam': b'{}', 'levels/test/model.kn5': b'abc'})
package('invalid.zip', {'mod.json': b'[]'})
package('duplicate.zip', {'mod.json': b'{}', 'Mod.json': b'{}'})

# Wrappers from Android file managers, nested scheme 1 and ZIP64 local headers.
with zipfile.ZipFile(OUT/'wrapper.zip', 'w') as archive:
    archive.comment = b'export'
    with archive.open('export/mesh.GLB', 'w', force_zip64=True) as f:
        f.write(car)
package('nested.zip', {'outer/inner/mod.json': json.dumps(dict(id='nested', type='car',
        name='Nested', schema=1, version='1', model='sub/model.glb')), 'outer/inner/sub/model.glb': car})
with zipfile.ZipFile(OUT/'link.zip', 'w') as archive:
    entry = zipfile.ZipInfo('link.glb')
    entry.external_attr = 0o120777 << 16
    archive.writestr(entry, car)
package('ambiguous.zip', {'first.glb': car, 'second.glb': car})
package('mixed.zip', {'assets/mesh.glb': car, 'assets/readme.txt': b'b'*100000})
package('payload.zip', {'extra/large.bin': bytes(range(256))*2048})
