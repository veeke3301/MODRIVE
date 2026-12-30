"""Exercise the published binary through real ADB touch events and inspect actual frames."""
import io
import os
import subprocess
import sys
import time
from pathlib import Path
from PIL import Image, ImageStat

APP = 'org.modrive.sandbox'
LEGACY = os.environ.get('TEST_APK_VERSION') in ('0.0.1-alpha','0.0.2-alpha','0.0.3-alpha')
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


def dismiss_system_window(frame, data, handled):
    # The fresh Android 15 AVD (720p, 240 dpi) can cover the first frame with
    # a system navigation hint. Only touch its "Got it" button on that AVD.
    if frame.size != (1280, 720):
        return False
    windows = adb('shell', 'dumpsys', 'activity', 'activities').splitlines()
    if not any('mFocusedApp=' in line and APP+'/' in line for line in windows):
        return False
    focus = next((line for line in windows if 'mCurrentFocus=' in line), '')
    if 'Application Not Responding: '+APP in focus:
        raise RuntimeError('MODRIVE is not responding')
    if 'ImmersiveModeConfirmation' in focus:
        name, x, y = 'fullscreen_tutorial', 927, 285
    elif focus.rstrip().endswith('Application Not Responding: com.google.android.apps.nexuslauncher}'):
        # "Wait" in the API 35 Pixel Launcher dialog only. Never accept a game ANR.
        name, x, y = 'launcher_wait', 450, 435
    else:
        return False
    if name in handled:
        return False
    handled.add(name)
    (OUT/(name+'.png')).write_bytes(data)
    adb('shell', 'input', 'tap', x, y)
    print('Android first launch:', name, flush=True)
    return True


def capture(name, condition, seconds=30):
    end = time.monotonic()+seconds
    handled = set()
    while True:
        time.sleep(2)
        if process_id() != pid:
            raise RuntimeError('MODRIVE restarted during '+name)
        data = adb('exec-out', 'screencap', '-p', binary=True)
        (OUT/(name+'.png')).write_bytes(data)
        frame = Image.open(io.BytesIO(data)).convert('RGB')
        if name == 'menu' and dismiss_system_window(frame, data, handled):
            continue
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
    if name == 'mods' and not LEGACY:
        return capture(name, lambda f: not home_visible(f) and orange(f,(1180,62,185,51))>.46)
    return capture(name, lambda f: not home_visible(f) and
                   difference(f, menu, (52,60,394,555)) > 0.12 and
                   orange(f, (655,190,740,370)) > 0.01)


def green_car(frame, bounds=(650,215,705,395)):
    # Both disposable test cars have green paint. No demo car uses this color.
    pixels = samples(frame, bounds)
    return sum(g > 48 and g > r*1.35 and g > b*1.18 for r,g,b in pixels)/len(pixels) > .045


def pick_zip(fixture="test"):
    """Only touch DocumentsUI on the fresh, isolated CI emulator."""
    import re
    import xml.etree.ElementTree as ET
    wanted = 'modrive-'+fixture
    prefix = 'picker-map' if fixture == 'map' else 'picker'
    drawer = downloads = selected = False
    for attempt in range(10):
        time.sleep(2)
        (OUT/f'{prefix}-{attempt}.png').write_bytes(adb('exec-out', 'screencap', '-p', binary=True))
        focus = adb('shell','dumpsys','activity','activities')
        line = next((s for s in focus.splitlines() if 'mCurrentFocus=' in s), '')
        if selected and APP in line and any(APP in s and ('topResumedActivity=' in s or 'mResumedActivity' in s) for s in focus.splitlines()):
            return
        try:
            adb('shell','uiautomator','dump','/sdcard/picker.xml')
            xml = adb('exec-out','cat','/sdcard/picker.xml')
            (OUT/f'{prefix}-{attempt}.xml').write_text(xml)
            root = ET.fromstring(xml)
            if selected and any(n.get('package')==APP for n in root.findall('node')):
                return
            nodes = [n.attrib for n in root.iter('node')
                     if 'documentsui' in n.get('package','').lower() and n.get('enabled')=='true']
        except (ET.ParseError, subprocess.CalledProcessError):
            continue
        if not nodes:
            continue
        def find(pred):
            return next((n for n in nodes if pred(n)), None)
        target = None
        if selected:
            target = find(lambda n:n['text'].lower() in {'select','open','ok'} or
                          n['resource-id'].endswith(('/action_menu_select','/button1')))
        else:
            target = find(lambda n:wanted in n['text'].lower())
            if target:
                selected = True
            elif not downloads:
                target = find(lambda n:n['text'].lower()=='downloads' and
                              ('title' in n['resource-id'] or n['class']=='android.widget.CheckedTextView'))
                if target:
                    downloads = True
            if not target and not drawer:
                target = find(lambda n:'root' in n['content-desc'].lower() or
                              'navigation drawer' in n['content-desc'].lower())
                if target:
                    drawer = True
        if target:
            print('DocumentsUI', target['text'], target['content-desc'], target['bounds'])
            x0,y0,x1,y1=map(int,re.findall(r'\d+',target['bounds']))
            adb('shell','input','tap',(x0+x1)//2,(y0+y1)//2)
    raise RuntimeError(f'Could not select {wanted}.zip via DocumentsUI')


def import_map(empty_maps):
    # Play in a fresh profile must lead back to the same empty map list.
    capture('empty_maps', lambda f: not home_visible(f) and
            difference(f, empty_maps, (82,158,494,565)) < .07)
    tap(310,700)
    capture('choose_map', lambda f: orange(f, (112,660,544,55)) > .50)
    tap(346,682)
    pick_zip('map')
    first = (424,261,33,31)
    capture('map_review', lambda f: orange(f, (1040,686,320,51)) > .45 and
            orange(f, first) > .36, 65)
    tap(1168,712)
    capture('map_installed', lambda f: orange(f, (1004,671,358,55)) > .45 and
            orange(f, first) < .24 and orange(f, (60,672,270,54)) < .20, 60)
    # "Начать заезд" must persist the imported map for the restored launch.
    tap(1168,712)


def import_zip():
    section('choose_zip',1250,66)
    tap(346,682)
    pick_zip()
    if LEGACY:
        capture('installed',lambda f: orange(f,(628,260,90,44))>.09,40)
    else:
        def preview(f):
            return green_car(f, (98,266,342,184))
        capture('review',lambda f: orange(f,(1040,686,320,51))>.45 and preview(f),65)
        if '--rig' not in sys.argv:
            # beam.zip contains two trims. Toggle the second on and off.
            tap(705,355)
            capture('multiple',lambda f: orange(f,(874,261,33,31))>.36 and preview(f),45)
            tap(705,355)
            capture('single',lambda f: orange(f,(874,261,33,31))<.24 and preview(f),40)
        tap(1168,712)
        capture('installed',lambda f: orange(f,(1004,671,358,55))>.45 and
                orange(f,(60,672,270,54))<.20 and not preview(f),60)
        tap(203,700)
        capture('manager',lambda f: orange(f,(1180,62,185,51))>.46 and preview(f),55)
    tap(92,100)
    capture('after_install',home_visible)
    section('car_list',225,335)
    tap(264,360)
    capture('imported_car',green_car,40)
    tap(92,100)
    capture('imported_home',lambda f: green_car(f) and orange(f,(65,195,330,75))>.50)
    source = 'rigged GLB, 8192px PNG and high compression' if '--rig' in sys.argv else 'DAE and DDS paint'
    print('PASS DocumentsUI ZIP, car list and',source,'Process',pid)


def test_terrain(frame, bounds):
    # The generated TER has a magenta material absent from the demo track.
    pixels = samples(frame, bounds)
    return sum(r > 100 and b > 90 and min(r,b) > g*1.16 for r,g,b in pixels)/len(pixels)


def import_terrain():
    tap(1250,66)
    # The studio now contains the imported green vehicle, so identify
    # the file button directly instead of looking for the orange demo car.
    capture('choose_map',lambda f: orange(f,(132,662,395,45))>.52 and
            difference(f,menu,(52,60,394,555))>.12)
    tap(346,682)
    pick_zip()
    capture('map_review',lambda f: orange(f,(1040,686,320,51))>.45 and
            test_terrain(f,(98,266,342,184))>.08,65)
    tap(1168,712)
    capture('map_installed',lambda f: orange(f,(1004,671,358,55))>.45 and
            test_terrain(f,(98,266,342,184))<.01,60)
    tap(1180,700)

    def driving_map(f):
        return (orange(f,(1250,610,108,124))>.38 and green_car(f,(510,278,420,315))
                and test_terrain(f,(65,353,1260,240))>.20)

    initial = capture('map_track', driving_map, 65)
    x,y = round(1310*width/1440),round(680*height/810)
    adb('shell','input','swipe',x,y,x,y,3000)
    capture('map_drive', lambda f: driving_map(f) and difference(f,initial,(605,657,126,69))>.025)
    print('PASS imported TER, green DAE vehicle and speed change. Process',pid)


time.sleep(4)
pid = process_id()
if '--restored' in sys.argv:
    menu = capture('restored',lambda f: green_car(f) and orange(f,(65,195,330,75))>.50,80)
    width,height = menu.size
    tap(220,225)
    def driving_fixture(f):
        return orange(f,(1250,610,108,124))>.38 and green_car(f,(510,278,420,315))
    initial = capture('restored_track',driving_fixture,60)
    x,y = round(1310*width/1440),round(680*height/810)
    adb('shell','input','swipe',x,y,x,y,3000)
    capture('restored_drive',lambda f:driving_fixture(f) and difference(f,initial,(605,657,126,69))>.025)
    print('PASS imported car after restart and driving. Process',pid)
    sys.exit(0)
if '--import-terrain' in sys.argv:
    menu = capture('menu',lambda f: green_car(f) and orange(f,(65,195,330,75))>.50,80)
else:
    menu = capture('menu', home_visible, 80)
if '--menu-only' in sys.argv:
    print('PASS cold launch from portrait. Process', pid)
    sys.exit(0)
width, height = menu.size
if '--import-terrain' in sys.argv:
    import_terrain()
    sys.exit(0)
if '--rig' in sys.argv:
    import_zip()
    sys.exit(0)
for name, x, y in [('garage',225,335), ('maps',225,415), ('mods',225,495),
                   ('settings',225,575), ('import',1250,66)]:
    frame = section(name, x, y)
    if name == 'maps':
        empty_maps = frame
    tap(92,100)
    capture('return_'+name, home_visible)
adb('shell', 'input', 'swipe', int(width*0.78), height//2, int(width*0.43), height//2, 650)
capture('rotated', lambda f: home_visible(f) and difference(f, menu, (480,244,877,395)) > 0.055)
tap(220,225)
if '--import-map' in sys.argv:
    import_map(empty_maps)
track = capture('track', lambda f: orange(f, (1250,610,108,124))>0.38 and
                difference(f, menu, (100,110,1200,530)) > 0.42, 60)
tap(1342,66)
bonnet = capture('bonnet', lambda f: difference(f, track, (435,292,575,330)) > 0.10)
# Hold the gas pedal. Verify both the speed display and the road in front of the car.
x, y = round(1310*width/1440), round(680*height/810)
adb('shell', 'input', 'swipe', x, y, x, y, 3000)
# Include the roadside silhouettes. The imported straight has uniform
# asphalt with repeating dashed lines that can appear in the same position.
scenery = (100,210,1240,250) if '--import-map' in sys.argv else (260,370,920,190)
capture('moving', lambda f: difference(f, bonnet, (605,657,126,69)) > 0.025 and
        difference(f, bonnet, scenery) > 0.04)
tap(90,65)
capture('pause', lambda f: orange(f, (555,374,328,52))>0.45)
tap(720,494)
capture('returned', home_visible, 45)
assert APP in adb('shell', 'dumpsys', 'activity', 'activities')
print('PASS all tabs, orbit, track, camera, acceleration, pause and return. Process', pid)
if '--import-zip' in sys.argv:
    import_zip()
