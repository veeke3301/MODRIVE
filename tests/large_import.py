"""Opt-in local test. Needs 5 GiB free in the temporary directory."""
import os
import shutil
import struct
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

with tempfile.TemporaryDirectory() as work:
    root = Path(work)
    if shutil.disk_usage(root).free < 5 * 1024**3:
        raise SystemExit("Need 5 GiB free")
    subprocess.run([sys.executable, 'tests/fixtures.py', work], check=True)
    data = bytearray((root/'car.glb').read_bytes())
    size = 104 * 1024**2
    pos = 20 + struct.unpack_from('<I', data, 12)[0]
    length = size - pos - 8
    # Keep one small mesh, with a large, unreferenced binary tail.
    header = data[20:pos].rstrip()
    header = header.replace(b'"byteLength": 168', b'"byteLength": ' + str(length).encode())
    header += b' ' * (-len(header) % 4)
    data = bytearray(struct.pack('<4sIII4s', b'glTF', 2, 28+len(header)+length, len(header), b'JSON')
                     + header + struct.pack('<I4s', length, b'BIN\0') + data[pos+8:])
    with (root/'large.glb').open('wb') as file:
        file.write(data)
        file.truncate(28+len(header)+length)
    with zipfile.ZipFile(root/'large.zip','w',allowZip64=True) as archive:
        block = bytes(1024**2)
        with archive.open('unneeded.bin','w',force_zip64=True) as file:
            for _ in range(2048):
                file.write(block)
        archive.write(root/'large.glb','car/model.glb')
    subprocess.run(['godot','--headless','--script','tests/large_import.gd','--',work],
                   check=True, env={**os.environ,'XDG_DATA_HOME':work})
