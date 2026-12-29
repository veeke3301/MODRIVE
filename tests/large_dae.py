"""Generate a valid 142.3 MiB COLLADA stream, no third-party content."""
from pathlib import Path
import tempfile, os, subprocess, zipfile

with tempfile.TemporaryDirectory() as work:
    folder=Path(work)
    doc=folder/'big.dae'
    total=round(142.3*1048576)
    with doc.open('wb') as f:
        f.write(b'<COLLADA><asset><up_axis>Y_UP</up_axis></asset><library_geometries>')
        for i in range(64):
            f.write(f'<geometry id="g{i}"><mesh><source id="xyz"><float_array count="177000">'.encode())
            # Repeated high precision coordinates, a small visible triangle in each part.
            f.write(b'0.0000000000 0.0000000000 0.0000000000 1.0000000000 0.0000000000 0.0000000000 0.0000000000 1.0000000000 0.0000000000 ')
            f.write(b'0.0000000000 '*176991)
            f.write(b'</float_array></source><vertices id="v"><input semantic="POSITION" source="#xyz"/></vertices><triangles count="1"><input semantic="VERTEX" source="#v" offset="0"/><p>0 1 2</p></triangles></mesh></geometry>')
        end=b'</library_geometries></COLLADA>'
        assert f.tell()+len(end)<total
        f.write(b' '*(total-f.tell()-len(end)))
        f.write(end)
    assert doc.stat().st_size==total
    print('DAE bytes',total,flush=True)
    with zipfile.ZipFile(folder/'large-dae.zip','w',zipfile.ZIP_DEFLATED) as z:
        z.write(doc,'vehicles/demo/body.dae')
    subprocess.run(['godot','--headless','--script','tests/check_import.gd','--',
                    str(doc),str(folder/'large-dae.zip')],env={**os.environ,'XDG_DATA_HOME':work,'MODRIVE_TEST_MIB':'85'},check=True)
    assert not list(folder.rglob('.dae-working'))
