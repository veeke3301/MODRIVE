"""Opt-in desktop stress test for a generated, densely sampled KN5 ellipsoid."""
import math
import os
import struct
import subprocess
import tempfile
import zipfile
from pathlib import Path

# 13,467,060 accessor elements, over the former 12 million ceiling.
SIDE, PARTS = 224, 30


def u32(value):
    return struct.pack('<I', value)


def label(text):
    return u32(len(text))+text.encode('ascii')


def construct(file):
    file.write(b'sc6969'+u32(5)+u32(0)+u32(1)+label('coating')+label('ksPerPixel')+bytes(14))
    file.write(u32(1)+label('body')+u32(PARTS)+b'\1')
    file.write(struct.pack('<16f', 1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1))
    faces = bytearray()
    for row in range(SIDE-1):
        for col in range(SIDE-1):
            a = row*SIDE+col
            b = a+SIDE
            faces += struct.pack('<6H', a,a+1,b,b,a+1,b+1)
    for part in range(PARTS):
        file.write(u32(2)+label(f'panel_{part}')+u32(0)+b'\1\1\1\0'+u32(SIDE**2))
        points = bytearray()
        for row in range(SIDE):
            v = (part+row/(SIDE-1))/PARTS
            lat = (v-.5)*math.pi*.998
            for col in range(SIDE):
                u = col/(SIDE-1)
                angle = u*math.tau
                x, y = math.cos(lat)*math.cos(angle), math.cos(lat)*math.sin(angle)
                z = math.sin(lat)
                points += struct.pack('<11f',.9*x,.65*(1+y),2*z,x/.9,y/.65,z/2,u,v,
                                      -math.sin(angle),math.cos(angle),0)
        file.write(points)
        file.write(u32(len(faces)//2)+faces+bytes(32)+b'\1')


with tempfile.TemporaryDirectory() as work:
    root = Path(work)
    with zipfile.ZipFile(root/'dense.zip','w',zipfile.ZIP_DEFLATED,compresslevel=1) as archive:
        with archive.open('content/cars/dense/dense.kn5','w') as stream:
            construct(stream)
        print('KN5 bytes',archive.infolist()[0].file_size,flush=True)
    subprocess.run(['godot','--headless','--script','tests/dense_geometry.gd','--',work,str(PARTS*(SIDE-1)**2*2)],
                   check=True, env={**os.environ,'XDG_DATA_HOME':work})
