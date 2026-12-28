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
(OUT/'stride.glb').write_bytes(glb(1,1,1, bufferViews=[dict(buffer=0,byteLength=4),dict(buffer=0,byteLength=72)]))
(OUT/'bad_ref.glb').write_bytes(glb(1,1,1,nodes=[dict(mesh=9)]))
(OUT/'wrong_scene.glb').write_bytes(glb(1,1,1,scenes=[dict(nodes=[10000])]))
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

# Synthetic, self-contained files, without content extracted from commercial games.
def dds():
    # 4x4 solid BC1 block.
    header = struct.pack('<7I', 124, 0x81007, 4, 4, 8, 0, 0) + bytes(44)
    header += struct.pack('<II4s', 32, 4, b'DXT1') + bytes(20)
    return b'DDS ' + header + struct.pack('<I', 0x1000) + bytes(16) + struct.pack('<HHI', 0x07e0, 0, 0)


def dae(labels, w, h, z=0):
    base = ' '.join(f'{x*w} {y*2} {a*h}' for a in (0, 1) for y in (-1, 1) for x in (-1, 1))
    faces = [4,5,7,6, 0,2,3,1, 0,4,6,2, 1,3,7,5, 0,1,5,4, 2,6,7,3]
    refs = ' '.join(f'{v} {i%4}' for i, v in enumerate(faces))
    nodes = ''.join(f'<node name="{name}"><translate>0 0 {z}</translate><instance_geometry url="#Geo">'
                    '<bind_material><technique_common><instance_material symbol="body" target="#mat"/>'
                    '</technique_common></bind_material></instance_geometry></node>' for name in labels)
    return f'''<?xml version="1.0"?>
    <COLLADA xmlns="http://www.collada.org/2005/11/COLLADASchema" version="1.4.1">
    <asset><unit meter="1"/><up_axis>Z_UP</up_axis></asset>
    <library_materials><material id="mat" name="paint"/></library_materials>
    <library_geometries><geometry id="Geo"><mesh>
    <source id="xyz"><float_array count="24">{base}</float_array>
    <technique_common><accessor count="8" stride="3"/></technique_common></source>
    <source id="uv"><float_array count="8">0 0 1 0 1 1 0 1</float_array>
    <technique_common><accessor count="4" stride="2"/></technique_common></source>
    <vertices id="v"><input semantic="POSITION" source="#xyz"/></vertices>
    <polylist count="6" material="body"><input semantic="VERTEX" source="#v" offset="0"/>
    <input semantic="TEXCOORD" source="#uv" offset="1"/><vcount>4 4 4 4 4 4</vcount>
    <p>{refs}</p></polylist></mesh></geometry></library_geometries>
    <library_visual_scenes><visual_scene id="scene"><node>{nodes}</node></visual_scene></library_visual_scenes>
    <scene><instance_visual_scene url="#scene"/></scene></COLLADA>'''


def kn5(version=6):
    def u32(i):
        return struct.pack('<I', i)

    def string(s):
        return u32(len(s))+s.encode('ascii')

    data = b'sc6969'+u32(version)+(u32(0) if version == 6 else b'')
    data += u32(1)+u32(1)+string('paint.png')+u32(len(png()))+png()
    data += u32(1)+string('body')+string('ksPerPixel')+bytes(6)+u32(1)
    data += string('ksSpecularEXP')+struct.pack('<f', 6)+bytes(36)
    data += u32(1)+string('txDiffuse')+u32(0)+string('paint.png')
    data += u32(1)+string('ROOT')+u32(1)+b'\1'
    data += struct.pack('<16f', 1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1)
    data += u32(2)+string('COCKPIT_HR')+u32(0)+b'\1\1\1\0'
    pts = [(x*.9, y*1.25, z*2) for y in (0,1) for z in (-1,1) for x in (-1,1)]
    data += u32(len(pts))
    for (x,y,z) in pts:
        data += struct.pack('<11f',x,y,z, 0,1,0, (x+.9)/1.8,(z+2)/4, 1,0,0)
    return data+u32(36)+car[-72:]+bytes(16)+bytes(16)+b'\1'


beam = 'backup/vehicles/example/'
wav = b'RIFF'+struct.pack('<I', 36+2048)+b'WAVEfmt '+struct.pack('<IHHIIHH',16,1,1,22050,44100,2,16)
wav += b'data'+struct.pack('<I',2048)+bytes(2048)
package('beam.zip', {
    beam+'chassis.dae': dae(['body_a','body_b'], .9,.9),
    beam+'interior.dae': dae(['interior'], .7,.35,0),
    beam+'info.json': '{"default_pc":"touring"}',
    beam+'sport.pc': '{"parts":{"body":"b"}}',
    beam+'touring.pc': '{"parts":{"body":"a"}}',
    beam+'parts.jbeam': '''{ // example
    "inside":{"slotType":"main","flexbodies":[["interior",[],{"pos":{"z":0.9}}]]},
    "a":{"slotType":"body","flexbodies":[["mesh","[group]"],["body_a",[],{"pos":{"z":0.0}}],]},
    "b":{"slotType":"body","flexbodies":[["mesh","[group]"],["body_b",[]]]}}''',
    beam+'main.materials.json': json.dumps({'body': {'mapTo':'paint','Stages':[
        {'baseColorMap':'/vehicles/example/paint.dds','metallicFactor':.2,'roughnessFactor':.28}]}}),
    beam+'paint.dds': dds(), beam+'sounds/engine.wav': wav})
vehicle = 'export/content/cars/fixture/'
package('corsa.zip', {vehicle+'data/lods.ini':'[LOD_0]\nFILE=high.kn5\n[LOD_1]\nFILE=low.kn5',
    vehicle+'data/car.ini':'[GRAPHICS]\nDRIVEREYES=-0.34,1.1,0.18 ; test',
    vehicle+'high.kn5':kn5(),vehicle+'low.kn5':bytes(4096),vehicle+'collider.kn5':bytes(8192),
    vehicle+'data.acd':b'', vehicle+'sfx/vehicle.bank':b''})
(OUT/'direct.kn5').write_bytes(kn5(5))
(OUT/'direct.dae').write_text(dae(['body'], .9,1.25))
(OUT/'truncated.kn5').write_bytes(kn5()[:-1])
(OUT/'invalid.dae').write_text(dae(['body'],.9,1).replace('<p>4','<p>9999'))
(OUT/'unavailable.kn5').write_bytes(b'sc6969'+struct.pack('<II',6,1)+bytes(32))
package('partial.zip', {beam+'body.dae':dae(['abc'],.9,1.25),beam+'basic.pc':'{"parts":{"exhaust":"missing_exhaust"}}',
        beam+'main.materials.json':'{"a":{"mapTo":"paint","Stages":[{"baseColorMap":"no-paint.dds"}]}}'})
package('two_cars.zip',{'vehicles/a/a.dae':b'','vehicles/b/b.dae':b''})

# Reject excessive expansion and disagreeing local/central headers before extraction.
package("bomb.zip", {"compressed.glb": bytes(17*1048576)})
header = bytearray((OUT/"mixed.zip").read_bytes())
header[31] ^= 1
(OUT/"headers.zip").write_bytes(header)
# A valid UTF-8 declaration, plain triangles and a transform in millimetres.
tri = dae(["wheel_fl"], 900, 1250).replace('meter="1"','meter="0.001"')
tri = tri.replace('polylist count="6"', 'triangles count="12"').replace('</polylist>', '</triangles>')
tri = tri[:tri.index("<vcount>")] + "<p>" + " ".join(
    f"{idx} {j%4}" for j,idx in enumerate(struct.unpack("<36H", car[-72:]))) + tri[tri.index("</p>"):]
(OUT/"wheels.dae").write_text(tri)
