"""Opt-in monolithic GLB. The bulk consists of 12 real embedded PNGs, not padding."""
import json
import os
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import zlib
import zipfile


def chunk(tag, data):
    return struct.pack('>I', len(data))+tag+data+struct.pack('>I', zlib.crc32(data,zlib.crc32(tag)))


def texture(i):
    n=4096
    row=b'\0'+bytes((40+i*6,(110 if i<12 else 50)+i*10,230-i*9))*n
    return (b'\x89PNG\r\n\x1a\n'+chunk(b'IHDR',struct.pack('>IIBBBBB',n,n,8,2,0,0,0))
            +chunk(b'IDAT',zlib.compress(row*n,0))+chunk(b'IEND',b''))


def write_test(folder, count):
    raw=(folder/'car.glb').read_bytes()
    end=20+struct.unpack_from('<I',raw,12)[0]
    doc=json.loads(raw[20:end])
    doc.update(images=[],textures=[],materials=[],meshes=[dict(primitives=[])])
    doc['accessors']=doc['accessors'][:1]
    binary=raw[end+8:]
    doc['accessors'].append(dict(bufferView=2,componentType=5126,count=8,type='VEC2'))
    doc['bufferViews'].append(dict(buffer=0,byteOffset=len(binary),byteLength=64))
    binary+=struct.pack('<16f',*([0,0,1,0,0,1,1,1]*2))
    png_len=len(texture(0))
    length=len(binary)
    for i in range(12):
        doc['accessors'].append(dict(bufferView=1,byteOffset=6*i,componentType=5123,count=3,type='SCALAR'))
        doc['meshes'][0]['primitives'].append(dict(attributes=dict(POSITION=0,TEXCOORD_0=1),indices=2+i,material=i))
        doc['materials'].append(dict(name='Panel'+str(i),pbrMetallicRoughness=dict(baseColorTexture=dict(index=i))))
        doc['textures'].append(dict(source=i))
        doc['images'].append(dict(bufferView=len(doc['bufferViews']),mimeType='image/png'))
        doc['bufferViews'].append(dict(buffer=0,byteOffset=length,byteLength=png_len))
        length+=png_len+(-png_len%4)
    for i in range(12,count):
        doc['materials'][i-12]['emissiveTexture']=dict(index=i)
        doc['textures'].append(dict(source=i))
        doc['images'].append(dict(bufferView=len(doc['bufferViews']),mimeType='image/png'))
        doc['bufferViews'].append(dict(buffer=0,byteOffset=length,byteLength=png_len))
        length+=png_len+(-png_len%4)
    doc['buffers'][0]['byteLength']=length
    hdr=json.dumps(doc).encode()
    hdr+=b' '*(-len(hdr)%4)
    path=folder/'texture-test.glb'
    with path.open('wb') as f:
        f.write(struct.pack('<4sIII4s',b'glTF',2,28+len(hdr)+length,len(hdr),b'JSON'))
        f.write(hdr+struct.pack('<I4s',length,b'BIN\0')+binary)
        for i in range(count):
            data=texture(i)
            assert len(data)==png_len
            f.write(data)
            f.write(bytes(-png_len%4))
    print("GLB",path.stat().st_size,"bytes,",count,"PNGs at 4096x4096",flush=True)
    return path


if __name__=='__main__':
    with tempfile.TemporaryDirectory(dir=Path(sys.argv[1] if len(sys.argv)>1 else '.').resolve()) as temp:
        subprocess.run([sys.executable,'tests/fixtures.py',temp],check=True)
        path=write_test(Path(temp),20 if '--gigabyte' in sys.argv else 12)
        if '--zip' in sys.argv:
            with zipfile.ZipFile(path.with_suffix('.zip'),'w',compression=zipfile.ZIP_STORED) as archive:
                archive.write(path,path.name)
            path=path.with_suffix('.zip')
        env=dict(os.environ,XDG_DATA_HOME=str(path.parent/'user'))
        result=subprocess.run(['godot','--headless','--script','tests/check_import.gd','--',str(path)],
                              env=env,timeout=240,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
        print(result.stdout)
        if result.returncode or 'surfaces=12 albedo=12' not in result.stdout or 'ERROR:' in result.stdout:
            raise SystemExit(1)
