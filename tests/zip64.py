"""Opt-in ZIP64 regression. Use a disposable workspace with 11+ GiB free."""
import os
import shutil
import subprocess
import tempfile
import zipfile
import zlib
from pathlib import Path
import sys

GIB = 1024**3
size = 10*GIB
base = Path(sys.argv[1] if len(sys.argv)>1 else '.').resolve()
if shutil.disk_usage(base).free < size + GIB:
    raise SystemExit("Need at least 11 GiB free for this opt-in test")
with tempfile.TemporaryDirectory(dir=base) as parent:
    folder=Path(parent)
    subprocess.run([sys.executable,'tests/fixtures.py',parent],check=True)
    path=folder/'big.zip'
    # Leave a sparse, stored member in front of real geometry. The device-side
    # importer still has to read, hash and write the entire archive once.
    crc=0
    block=bytes(4*1024**2)
    for i in range(size//len(block)):
        crc=zlib.crc32(block,crc)
    with zipfile.ZipFile(path,'w',allowZip64=True) as z:
        with z.open('extras/unused.bin','w',force_zip64=True) as member:
            z.fp.seek(size,os.SEEK_CUR)
            member._file_size=size
            member._crc=crc
        z.write(folder/'car.glb','car.glb',compress_type=zipfile.ZIP_DEFLATED)
    with zipfile.ZipFile(path) as z:
        assert z.getinfo('car.glb').header_offset>size
        assert z.read('car.glb')==(folder/'car.glb').read_bytes()
    print("ZIP64 bytes",path.stat().st_size,"free",shutil.disk_usage(base).free,flush=True)
    env=dict(os.environ,XDG_DATA_HOME=str(folder/'user'))
    subprocess.run(['godot','--headless','--script','tests/check_zip64.gd','--',str(path)],check=True,env=env,timeout=420)
