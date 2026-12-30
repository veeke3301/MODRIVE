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


def png(side=1, wide=False):
    width = 8192 if wide and side == 256 else side
    color = b'\x12\xe0\x08' if wide else b'\x90\x46\x43'
    return (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', width, side, 8, 2, 0, 0, 0))
            + chunk(b'IDAT', zlib.compress((b'\x00'+color*width)*side)) + chunk(b'IEND', b''))


def glb(w, h, d, rig=False, padding=0, wide=False, **extra):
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
    if rig:
        def add(data_bytes):
            nonlocal data
            doc["bufferViews"].append(dict(buffer=0, byteLength=len(data_bytes), byteOffset=len(data)))
            data += data_bytes + bytes(-len(data_bytes) % 4)
            return len(doc["bufferViews"])-1

        prim = doc["meshes"][0]["primitives"][0]
        prim["attributes"].update(JOINTS_0=2, WEIGHTS_0=3, TEXCOORD_0=6)
        doc["accessors"].extend([
            dict(bufferView=add(bytes(32)), componentType=5121, count=8, type="VEC4"),
            dict(bufferView=add(struct.pack('<4f', 1, 0, 0, 0)*8), componentType=5126, count=8, type="VEC4"),
            dict(bufferView=add(struct.pack('<2f', 0, 1)), componentType=5126, count=2, type="SCALAR", min=[0], max=[1]),
            dict(bufferView=add(struct.pack('<6f', 0, 0, 0, 0, 1, 0)), componentType=5126, count=2, type="VEC3"),
            dict(bufferView=add(struct.pack('<2f', .5, .5)*8), componentType=5126, count=8, type="VEC2")])
        doc.update(nodes=[dict(mesh=0, skin=0), dict(name="joint")], scenes=[dict(nodes=[0, 1])],
                   skins=[dict(joints=[1])], animations=[dict(samplers=[dict(input=4, output=5)],
                   channels=[dict(sampler=0, target=dict(node=1, path="translation"))])],
                   images=[dict(bufferView=add(png(n, wide)), mimeType="image/png") for n in (256, 64)],
                   textures=[dict(source=i) for i in range(2)])
        doc["materials"][0].update(pbrMetallicRoughness=dict(baseColorTexture=dict(index=0)),
                                   emissiveTexture=dict(index=1), emissiveFactor=[1, 1, 1])
    data += bytes(padding)
    doc["buffers"][0]["byteLength"] = len(data)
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
(OUT/'rig.glb').write_bytes(glb(.9, 1.25, 2, rig=True))
(OUT/'centimetres.glb').write_bytes(glb(90, 125, 200))
(OUT/'millimetres.glb').write_bytes(glb(900, 1250, 2000))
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
    # Like some exported DDS files, the BC1 chain ends at 4x4.
    header = struct.pack('<7I', 124, 0xa1007, 16, 16, 128, 0, 3) + bytes(44)
    header += struct.pack('<II4s', 32, 4, b'DXT1') + bytes(20)
    return b'DDS ' + header + struct.pack('<I', 0x401008) + bytes(16) + struct.pack('<HHI', 0x07e0, 0, 0)*21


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
package('partial.zip', {beam+'body.dae':dae(['abc'],.9,1.25),beam+'idle.sfxBlend2D.json':'{}',beam+'basic.pc':'{"parts":{"exhaust":"missing_exhaust"}}',
        beam+'main.materials.json':'{"a":{"mapTo":"paint","Stages":[{"baseColorMap":"no-paint.dds"}]}}'})
package('two_cars.zip',{'vehicles/a/a.dae':b'','vehicles/b/b.dae':b''})

# A legitimate high ratio, an invalid signature, damaged CRC and dishonest sizes.
package("uniform.zip", {"compressed.glb": glb(.9, 1.25, 2, rig=True, wide=True, padding=17*1048576)})
with zipfile.ZipFile(OUT/"uniform.zip") as archive:
    member = archive.infolist()[0]
    assert member.file_size > 500*member.compress_size
for name, offset1, offset2, value in [("bad_crc", 14, 16, 0), ("bad_length", 22, 24, 48)]:
    data = bytearray((OUT/"uniform.zip").read_bytes())
    for i in (offset1, data.index(b"PK\x01\x02")+offset2):
        struct.pack_into("<I", data, i, value)
    (OUT/(name+".zip")).write_bytes(data)
package("twins.zip", {
    beam+"body.dae": dae(["rim"], 10, 30).replace('meter="1"', 'meter="0.01"'),
    beam+"body.jbeam": ('{"wheels":{"slotType":"main" /* optional commas */ "flexbodies":['
                        '["rim", [], "", {"pos":{"x":-0.8}}] // left\n'
                        '["rim", [], "", {"pos":{"x":0.8}}]]}}')})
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

# A generated JBeam package with paint, two wheel placements and an engine event.
def idle_wav():
    raw = struct.pack('<4f', 0.0, -0.5, 0.5, 0.0)
    return (b'RIFF'+struct.pack('<I', len(raw)+36)+b'WAVEfmt '+
            struct.pack('<IHHIIHH',16,3,1,44100,176400,4,32)+b'data'+struct.pack('<I',len(raw))+raw)

sample = 'art/sound/engine/mock/idle.wav'
def mock_beam(rejected):
    cam = '$=unsafe()' if rejected else '$=0.32 + ($dashCamX or 0)'
    path = 'file:///engine.wav' if rejected else sample
    return {
        beam+'vehicle.dae': dae(['shell','axle'], .25, 1.4),
        beam+'info.json': json.dumps({'default_pc':'family','paints':{
            'Lake':{'baseColor':[.02,.08,.64,2],'metallic':.46,'roughness':.39}}}),
        beam+'info_family.json':json.dumps({'defaultPaintName2':'Lake'}),
        beam+'family.pc':json.dumps({'parts':{},'vars':{'$dashCamX':.04}}),
        beam+'frame.jbeam':json.dumps({'frame':{'slotType':'main',
            'flexbodies':[['shell',[]], ['axle',['wheel_FL'],[],{'pos':{'x':.8}}],
                          ['axle',['wheel_FR'],[],{'pos':{'x':-.8}}]],
            'camerasInternal':[['dash',cam,-.2,1.1]]}}),
        beam+'body.materials.json':json.dumps({'base':{'mapTo':'paint','Stages':[
            {'instanceDiffuse':True,'colorPaletteMap':'mask.dds','diffuseColor':[1,1,1,1]}]}}),
        beam+'mask.dds':dds(),sample:idle_wav(),
        'art/sound/blends/motor.sfxBlend2D.json':json.dumps({
            'eventName':'event:>Engine>fixture','samples':[[[path,890]]]})}

package('configured.zip',mock_beam(False))
package('unavailable_optional.zip',mock_beam(True))

# Distinguish the referenced KN5 from an identically named file outside lods/.
layout = {
    vehicle+'DATA/LODS.INI':'\ufeff[ LOD_0 ]\n FILE = "Lods\\HIGH.kn5" ; main',
    vehicle+'DATA/car.ini':'[GRAPHICS]\nDRIVEREYES=-.25,1.08,-.05',
    vehicle+'UI/ui_car.json':json.dumps({'name':'Workshop Touring'}),
    vehicle+'lods/high.KN5':kn5(),vehicle+'high.kn5':bytes(65536),
    vehicle+'skins/red/paint.png':png(4),vehicle+'skins/Default/PAINT.PNG':png(8)}
package('ac_skin.zip',layout)
package('ac_many.zip',{**layout, 'export/content/cars/second/second.kn5':kn5()})
package('ac_bad_path.zip',{**layout, vehicle+'DATA/LODS.INI':'[LOD_0]\nFILE=../other.kn5'})
package('ac_manyskins.zip',{k:v for k,v in {**layout,vehicle+'skins/blue/paint.png':png(16)}.items()
                           if 'Default' not in k})
package('ac_external.zip',{vehicle+'main.kn5':kn5().replace(b'paint.png',b'other.png',1),
                           vehicle+'texture/paint.png':png(32)})

# Static GLB variants sharing geometry, including parent-only part names.
def topology(mode, indices=None):
    nodes=[dict(name='WHEEL_LF', children=[1]),dict(name='piece',mesh=0)]
    primitive=dict(attributes={'POSITION':0}, mode=mode, material=0)
    if indices is not None:
        primitive['indices']=1
    model=glb(.5,1.25,2, nodes=nodes,meshes=[dict(primitives=[primitive])])
    end=struct.unpack_from('<I',model,12)[0]+20
    hdr=json.loads(model[20:end])
    binary=model[end+8:]
    if indices is not None:
        hdr['accessors'][1]['count']=len(indices)
        binary=binary[:96]+struct.pack('<%dH'%len(indices),*indices)+binary[96+2*len(indices):]
    j=json.dumps(hdr).encode()
    j+=bytes([32])*(-len(j)%4)
    return (struct.pack('<4sIII4s',b'glTF',2,28+len(j)+len(binary),len(j),b'JSON')+j
            +struct.pack('<I4s',len(binary),b'BIN\0')+binary)

(OUT/'strip.glb').write_bytes(topology(5,[0,1,2,3,3,4,4,5,6,7]))
(OUT/'fan.glb').write_bytes(topology(6))
(OUT/'bad_index.glb').write_bytes(topology(4,[0,1,8]))
(OUT/'bad_strip.glb').write_bytes(topology(5,[0,1,2,65535]))
(OUT/'bad_fan.glb').write_bytes(topology(6,[1,1,2,1]))
(OUT/'groups.glb').write_bytes(glb(.4,.6,.7, nodes=[
    dict(name='body',children=[1,3]), dict(name='WHEEL_RF',children=[2]),
    dict(name='hub',mesh=0,translation=[.5,0,-1]),
    dict(name='Cockpit',children=[4]),dict(name='seat',mesh=0,translation=[0,0,1])]))
(OUT/'explicit_triangles.glb').write_bytes(topology(4,[0,1,2]))

# Distances in metres. Only the test process generates these environments.
def composite(pieces, paints):
    materials=[dict(name=key,pbrMetallicRoughness=dict(baseColorFactor=[*rgb,1],metallicFactor=0,roughnessFactor=.8))
               for key,rgb in paints.items()]
    meshes=[dict(primitives=[dict(attributes={'POSITION':0},indices=1,material=i)]) for i in range(len(paints))]
    nodes=[dict(name=name,mesh=list(paints).index(mat),translation=xyz,scale=scale) for name,mat,xyz,scale in pieces]
    return glb(.5,1,.5,materials=materials,meshes=meshes,nodes=nodes,scenes=[{'nodes':list(range(len(nodes)))}])

sand={'Sand':[.73,.45,.22],'Asphalt':[.11,.12,.13],'Stripe':[1,.81,.43],'Rock':[.44,.22,.11]}
parts=[('Basin','Sand',[0,108,0],[6000,2,20000])]
for i in range(100):
    parts.append(('Highway_%d'%i,'Asphalt',[125,110,9900-i*200],[18,.5,200]))
    parts.append(('Mesa_%d'%i,'Rock',[65 if i%2 else 183,110,9930-i*200],[45,10+i%13,135]))
    for x in (117.2,132.8):
        parts.append(('Edge','Stripe',[x,110.5,9900-i*200],[.12,.025,200]))
    for j in range(6):
        parts.append(('Line','Stripe',[125,110.5,9980-i*200-32*j],[.15,.02,12]))
desert=composite(parts,sand)
(OUT/'desert_highway.glb').write_bytes(desert)
mod('desert','map',{'scene.glb':desert})
mod('sky','map',{'scene.glb':glb(20,.1,80)},scale=2,spawn=[0,4999,10])
cabin=composite([('Dashboard','Trim',[10,3.8,20],[1.75,.32,.38]),
                 ('Floor','Seat',[10,3,20.8],[1.8,.07,2.1]),
                 ('SteeringWheel','Seat',[9.63,3.97,20.3],[.33,.23,.09]),
                 ('Seat','Trim',[9.62,3.2,21.4],[.57,.96,.2]),
                 ('Pillar_L','Seat',[9.18,3.92,20.1],[.08,.83,.08]),
                 ('Pillar_R','Seat',[10.82,3.92,20.1],[.08,.83,.08])],
                 {'Seat':[.04,.05,.06],'Trim':[.08,.15,.23]})
mod('cockpit','interior',{'scene.glb':cabin})

package('collection.zip',{
    **layout, beam+'main.dae':dae(['chassis'],.9,1.25),beam+'info.json':'{"Name":"Sprint"}',
    beam+'track.pc':'{}',beam+'rally.pc':'{}',beam+'rally.png':png(8),
    beam+'info_rally.json':'{"Configuration":"Snow"}',
    beam+'parts.jbeam':'{"support":{"group":["a",,"b"]}}',
    'vehicles/second/body.dae':dae(['roadster'],.9,1.25),
    'desert_highway.glb':desert, 'cabin.glb':cabin})
package('bundle.zip', {a+'/'+b:c for a in ('seat','field') for b,c in
        [(x.filename,zipfile.ZipFile(OUT/(a+'.zip')).read(x)) for x in zipfile.ZipFile(OUT/(a+'.zip')).infolist()]})

# Level metadata alone must never produce an installed vehicle or an empty world.
package('unbuilt_level.zip', {'outer/levels/prairie/info.json':'{"title":"Prairie"}',
                               'outer/levels/prairie/art/props/sign.dae':dae(['sign'], .7,1.2)})

# A miniature original TER, with an empty cell, a driving surface and an elevated bridge.
side = 129
heights = struct.pack("<H", 256)*side**2
layers = bytearray(side**2)
layers[0] = 255
ter = struct.pack("<BI", 9, side)+heights+layers+struct.pack("<IB", 1, 4)+b"Sand"
folder = "nested/levels/mesa/"
scene = [{"class":"TerrainBlock","terrainFile":"road.ter","squareSize":4,"position":[-256,-256,0]},
         {"class":"SpawnSphere","name":"spawn_default","position":[0,0,500]},
         {"class":"DecalRoad","material":"asphalt","nodes":[[0,60,8,7],[0,-160,8,7]]},
         {"class":"MeshRoad","topMaterial":"bridge","nodes":[[40,-5,9,5,1],[40,20,9,5,1]]},
         {"class":"TSStatic","shapeName":"sign.dae","position":[25,0,8]}]
sign = dae(["sign"], .25, 1.5).replace('<node name="sign">','<node id="template" name="sign">')
start = sign.index('<node id="template"')
end = sign.index('</node>', start)+7
sign = (sign[:start]+'<node><instance_node url="#template"/></node>'+sign[end:]).replace(
    '<scene>', '<library_nodes>'+sign[start:end]+'</library_nodes><scene>')+"\r\n"
package("mesa.zip", {folder+"road.ter":ter, folder+"info.json":'{"title":"Mesa"}',
        folder+"sign.dae":sign, folder+"items.level.json":"\n".join(map(json.dumps,scene))})
package("bad_ter.zip", {folder+"road.ter":ter[:12]})


# A tiny original, uncompressed v31 object with a separate collision mesh.
# Test data uses only MessagePack fixed values and binary vectors.
def test_cdae():
    def vec(size, data=b''):
        assert len(data) % size == 0
        return bytes((len(data)//size, size, 0xc4, len(data))) + data

    objects = b''.join(struct.pack('<6i', i, 1, i, -1, -1, -1) for i in range(2))
    bounds = bytes((0x96, 0, 0, 0, 2, 1, 1))
    center = bytes((0x93, 1, 0, 0))
    body = bytes((0, 0, 2, 2)) + center + bounds
    body += b''.join(vec(s, objects if i == 1 else b'') for i, s in enumerate(
        (20, 24, 4, 4, 4, 4, 8, 12, 8, 12, 4, 12, 12, 8, 12, 8, 12, 8, 52)))
    body += b'\x02\xa4leaf\xa7Colmesh\x02'
    for span in (2, 1):
        body += b'\x00\x01\x01\xff' + bounds + center + b'\x02'
        body += vec(12, struct.pack('<9f', 0, 0, 0, span, 0, 0, 0, 1, 0))
        body += vec(8, struct.pack('<6f', 0, 0, 1, 0, 0, 1)) + vec(8)
        body += vec(4, bytes((50, 150, 100, 255))*3)
        body += vec(12, struct.pack('<3f', 0, 0, 1)*3) + vec(1)
        body += vec(12, struct.pack('<3I', 0, 3, 0)) + vec(4, struct.pack('<3I', 0, 1, 2))
        body += vec(16) + b'\x03\x00'
    body += b'\x00\x01\xa4leaf' + bytes(6)
    meta = b'\x82\xabcompression\xc2\xa8bodysize\xcd' + struct.pack('>H', len(body))
    return struct.pack('<II', 31, len(meta)) + meta + body


shape = test_cdae()
(OUT / "shape-v31.bin").write_bytes(shape)
tree = json.dumps(dict(type='tree', pos=[4, 4, 8], scale=1.5))
package('forest.zip', {
    folder+'road.ter': ter,
    folder+'items.level.json': '\n'.join(map(json.dumps, scene[:2]+[{'class': 'Forest'}])),
    folder+'art/forest/managedItemData.json': json.dumps({
        'tree': {'shapeFile': '/levels/mesa/tree.dae'}, 'missing': {'shapeFile': 'absent.dae'}}),
    folder+'tree.cdae': shape, folder+'broken.cdae': shape[:-2],
    folder+'forest/tree.forest4.json': '\r\n'.join([tree]*4097+['{}', '{"type":"tree","pos":[900,900,0]}', tree]),
    folder+'forest/missing.forest4.json': tree})
# Drive the signed APK on an identifiable test terrain after importing a car.
package('device_map.zip', {
    folder+'road.ter': ter, folder+'items.level.json': '\n'.join(map(json.dumps, scene[:2])),
    folder+'main.materials.json': json.dumps({'Sand': {'class': 'TerrainMaterial',
        'internalName': 'Sand', 'baseColorFactor': [0.85, 0.012, 0.75, 1]}})})

# A miniature +Z-forward vehicle with named front and rear groups.
(OUT/'small_gt.glb').write_bytes(glb(.4,.55,.72, scenes=[dict(nodes=[0,1])],
    nodes=[dict(name='wheel_FL', mesh=0, translation=[0,0,.2]),
           dict(name='wheel_RL', mesh=0, translation=[0,0,-.2])]))

# Old material syntax is data only. Screen the declaration and ignore any command.
package("classic.zip", {
    beam+"body.dae":dae(["chassis"],.9,1.25),beam+"paint.dds":dds(),
    beam+"info.json":'{"default_pc":"custom"}',
    beam+"custom.pc":"{}",beam+"Stock.pc":'{"colors":[[0.25,0.5,0.75,1.4]]}',
    beam+"materials.cs":'''singleton Material(old)
{
  mapTo = "paint";
  diffuseMap[0] = "vehicles/common/null.dds";
  diffuseMap[2] = "vehicles/example/paint.png";
  instanceDiffuse[2] = true;
  translucent = "1";
  translucentBlendOp = "None";
  unknown("ignored");
};'''})
