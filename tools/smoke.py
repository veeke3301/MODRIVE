"""Exercise the published binary through real ADB touch events and inspect actual frames."""
import io
import subprocess
import sys
import time
from pathlib import Path
from PIL import Image, ImageStat

APP = 'org.modrive.sandbox'
OUT = Path(sys.argv[1] if len(sys.argv) > 1 else 'evidence')
OUT.mkdir(parents=True, exist_ok=True)


def adb(*args, binary=False):
    data = subprocess.check_output(['adb', *map(str, args)], timeout=25)
    return data if binary else data.decode().strip()


def process_id():
    try:
        return adb('shell', 'pidof', APP)
    except subprocess.CalledProcessError:
        (OUT/'process_exit.png').write_bytes(adb('exec-out', 'screencap', '-p', binary=True))
        raise RuntimeError('MODRIVE exited. See exit-info.log, window.log and crash.log.') from None


def samples(frame, bounds):
    x, y, w, h = bounds
    sx, sy = frame.width / 1440, frame.height / 810
    return [frame.getpixel((int(a*sx), int(b*sy)))
            for b in range(y, y+h, 7) for a in range(x, x+w, 7)]


def orange(frame, bounds):
    pixels = samples(frame, bounds)
    return sum(r > 140 and r > g*1.35 and r > b*1.55 for r, g, b in pixels) / len(pixels)


def difference(frame, ref, bounds):
    a, b = samples(frame, bounds), samples(ref, bounds)
    return sum(max(abs(c-d) for c, d in zip(u, v)) > 28 for u, v in zip(a, b)) / len(a)


def capture(name, condition, seconds=30):
    end = time.monotonic()+seconds
    while True:
        time.sleep(2)
        if process_id() != pid:
            raise RuntimeError('MODRIVE restarted during '+name)
        data = adb('exec-out', 'screencap', '-p', binary=True)
        (OUT/(name+'.png')).write_bytes(data)
        frame = Image.open(io.BytesIO(data)).convert('RGB')
        contrast = max(ImageStat.Stat(frame).stddev)
        ratio = frame.width / frame.height
        if contrast > 15 and 1.73 < ratio < 1.81 and condition(frame):
            print(f'PASS {name}  {frame.width}x{frame.height}, contrast {contrast:.1f}', flush=True)
            return frame
        if time.monotonic() > end:
            raise RuntimeError(f'{name}: missing or unexpected content, contrast {contrast:.1f}')


def tap(x, y):
    adb('shell', 'input', 'tap', round(x*width/1440), round(y*height/810))


def home_visible(frame):
    return orange(frame, (65,195,330,75)) > 0.50 and orange(frame, (540,210,830,410)) > 0.03


def section(name, x, y):
    tap(x, y)
    return capture(name, lambda f: not home_visible(f) and
                   difference(f, menu, (52,60,394,555)) > 0.12 and
                   orange(f, (655,190,740,370)) > 0.01)


time.sleep(4)
pid = process_id()
menu = capture('menu', home_visible, 80)
width, height = menu.size
for name, x, y in [('garage',225,335), ('maps',225,415), ('mods',225,495),
                   ('settings',225,575), ('import',1250,66)]:
    section(name, x, y)
    tap(92,100)
    capture('return_'+name, home_visible)
adb('shell', 'input', 'swipe', int(width*0.78), height//2, int(width*0.43), height//2, 650)
capture('rotated', lambda f: home_visible(f) and difference(f, menu, (480,244,877,395)) > 0.055)
tap(220,225)
track = capture('track', lambda f: orange(f, (1250,610,108,124))>0.38 and
                difference(f, menu, (100,110,1200,530)) > 0.42, 60)
tap(1342,66)
capture('bonnet', lambda f: difference(f, track, (435,292,575,330)) > 0.10)
tap(90,65)
capture('pause', lambda f: orange(f, (555,374,328,52))>0.45)
tap(720,494)
capture('returned', home_visible, 45)
assert APP in adb('shell', 'dumpsys', 'activity', 'activities')
print('PASS all tabs, orbit, track, camera, pause and return. Process', pid)
