#!/usr/bin/env bash
# Launch an Android 15 x86_64 Google APIs image with libndk_translation (arm64-v8a).
set -euo pipefail
export PATH="$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$PATH"
mkdir -p evidence
package=org.modrive.sandbox
version=${TEST_APK_VERSION:-$(cat VERSION)}
apk="MODRIVE-$version-arm64.apk"
(cd build && sha256sum --check SHA256SUMS)
# A rebuild may have a different signing key. Keep the published binary as a
# separate regression case while this is the current version.
published=""
if [[ "$version" == 0.0.1-alpha ]]; then
  published="$RUNNER_TEMP/$apk"
  curl --fail --location --retry 3 --max-time 120 \
    "https://github.com/veeke3301/MODRIVE/releases/download/v$version/$apk" -o "$published"
  echo "a8b53b45dea78f09ae4c58e33658246b6d3619dc43531d099bbb1d30eee7c74a  $published" | sha256sum -c -
  signer=$(find "$ANDROID_HOME/build-tools" -type f -name apksigner | sort -V | tail -1)
  "$signer" verify --print-certs "$published"
fi
if [[ ! -w /dev/kvm ]]; then
  sudo chgrp "$(id -gn)" /dev/kvm
  sudo chmod g+rw /dev/kvm
fi
image='system-images;android-35;google_apis;x86_64'
python3 -m venv "$RUNNER_TEMP/screen-tests"
"$RUNNER_TEMP/screen-tests/bin/python" -m pip install --only-binary=:all: 'Pillow>=11.3,<13'
sdkmanager --install 'emulator' "$image"
# SDK tools and the emulator may use different default directories on Linux.
export ANDROID_USER_HOME="$RUNNER_TEMP/modrive-android"
export ANDROID_EMULATOR_HOME="$ANDROID_USER_HOME"
export ANDROID_AVD_HOME="$ANDROID_USER_HOME/avd"
mkdir -p "$ANDROID_AVD_HOME/smoke.avd"
cat > "$ANDROID_AVD_HOME/smoke.ini" <<AVD
avd.ini.encoding=UTF-8
path=$ANDROID_AVD_HOME/smoke.avd
target=android-35
AVD
cat > "$ANDROID_AVD_HOME/smoke.avd/config.ini" <<AVD
AvdId=smoke
avd.ini.displayname=smoke
abi.type=x86_64
hw.cpu.arch=x86_64
hw.cpu.ncore=2
hw.ramSize=4096
hw.lcd.height=1280
hw.lcd.width=720
hw.lcd.density=240
hw.gpu.enabled=yes
hw.gpu.mode=swangle
hw.keyboard=yes
hw.audioInput=no
image.sysdir.1=system-images/android-35/google_apis/x86_64/
tag.id=google_apis
tag.display=Google APIs
disk.dataPartition.size=6G
showDeviceFrame=no
AVD
emulator -list-avds | grep -Fx smoke
# Only target the temporary AVD created above.
export ANDROID_SERIAL=emulator-5556
adb start-server
emulator @smoke -port 5556 -no-window -no-snapshot -no-boot-anim -no-audio -no-metrics \
  -gpu swangle -feature -Vulkan -cores 2 -memory 4096 -skin 720x1280 \
  > evidence/emulator.log 2>&1 &
emu=$!
out=evidence
diagnostics() {
  timeout 10 adb logcat -d -s godot:V Godot:V AndroidRuntime:E > "$out/runtime.log" || true
  timeout 10 adb logcat -d -s ActivityTaskManager:I ActivityManager:I WindowManager:I libc:F DEBUG:F > "$out/window.log" || true
  timeout 10 adb logcat -b crash -d > "$out/crash.log" || true
  timeout 10 adb shell dumpsys activity activities > "$out/activities.log" || true
  timeout 10 adb shell dumpsys activity exit-info "$package" > "$out/exit-info.log" || true
}
cleanup() {
  local result=$?
  diagnostics
  if (( result != 0 )); then
    tail -65 "$out/runtime.log" || true
    head -60 "$out/crash.log" || true
    head -40 "$out/exit-info.log" || true
    grep -F "$package" "$out/window.log" | tail -24 || true
    tail -10 evidence/emulator.log || true
  fi
  kill "$emu" || true
  exit "$result"
}
trap cleanup EXIT
for i in {1..100}; do
  kill -0 "$emu" || exit 1
  if timeout 4 adb shell getprop sys.boot_completed 2>/dev/null | grep -q 1; then break; fi
  sleep 2
done
timeout 10 adb shell getprop sys.boot_completed | grep -q 1
adb shell input keyevent 82
adb shell wm dismiss-keyguard
adb shell settings put system screen_off_timeout 900000
adb shell getprop ro.build.version.sdk | grep -Fx 35
# Let first-boot services and the launcher settle before rotating the AVD.
for i in {1..30}; do
  if adb shell dumpsys activity activities | grep -E 'topResumedActivity=.*[Ll]auncher'; then break; fi
  sleep 2
done
sleep 10
adb shell getprop ro.product.cpu.abilist | grep -F arm64-v8a
adb shell getprop ro.dalvik.vm.native.bridge
python="$RUNNER_TEMP/screen-tests/bin/python"
wait_for_screen() {
  "$python" - "$1" "$2" <<'PYTHON'
import io, subprocess, sys, time
from PIL import Image
wanted = tuple(map(int, sys.argv[1:]))
stable = 0
for _ in range(25):
    time.sleep(1)
    data = subprocess.check_output(['adb', 'exec-out', 'screencap', '-p'], timeout=10)
    size = Image.open(io.BytesIO(data)).size
    stable = stable + 1 if size == wanted else 0
    if stable >= 2:
        print('Screen ready:', size)
        break
else:
    raise SystemExit(f'Emulator did not settle at {wanted}: {size}')
PYTHON
}

launch_game() {
  adb logcat -c
  adb shell am start -W -a android.intent.action.MAIN -c android.intent.category.LAUNCHER -p "$package"
  timeout 330 "$python" -u tools/smoke.py "$out" "$@"
  diagnostics
  grep -E '(mResumedActivity|topResumedActivity).*org.modrive.sandbox' "$out/activities.log"
  grep -F 'OpenGL API OpenGL ES' "$out/runtime.log"
  grep -F 'OnGodotMainLoopStarted' "$out/runtime.log"
  if [[ -z "${TEST_APK_VERSION:-}" && "$out" == evidence/candidate ]]; then
    # Check the Android framework reading on this 4 GiB AVD, without counting
    # swap or silently accepting the 85 MiB unknown-memory fallback.
    adb shell cat /proc/meminfo > "$out/meminfo.txt"
    # Expose just the source and integers in the job summary, no logcat data.
    sample=$(grep -oE 'MODRIVE_RAM source=[a-zA-Z]+ usable_mib=[0-9]+ budget_mib=[0-9]+' "$out/runtime.log" | tail -n 1 || true)
    echo "::notice title=Memory on Android 15::${sample:-no memory sample}"
    echo "$sample" > "$out/memory.txt"
    awk -F '[ =]' '/source=ActivityManager/ && $5 > 0 && $5 <= 4096 && $7 >= 8 && $7 <= 1024 && $7 < $5 {ok=1} END {exit !ok}' "$out/memory.txt"
  fi
  if grep -E "ANR in $package|Application Not Responding: $package" "$out/window.log" "$out/activities.log"; then exit 1; fi
  if grep -E 'SCRIPT ERROR:|FATAL EXCEPTION|Failed to load script|SHADER ERROR:|Program linking failed|shader failed to compile' "$out/runtime.log"; then exit 1; fi
}

stage_fixture() {
  local target="/sdcard/Download/MODRIVE-$2.zip"
  adb push "$RUNNER_TEMP/fixture/$1.zip" "$target"
  adb shell am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d "file://$target"
}

check_apk() {
  local file=$1
  out="evidence/$2"
  mkdir -p "$out"
  sha256sum "$file" | tee "$out/apk.sha256"
  adb install --no-streaming "$file"
  adb shell pm path "$package"
  # First isolate renderer startup, then reproduce a portrait-to-landscape launch.
  adb shell wm user-rotation lock 1
  adb shell wm fixed-to-user-rotation enabled
  wait_for_screen 1280 720
  if [[ "$2" == candidate ]]; then
    python3 tests/fixtures.py "$RUNNER_TEMP/fixture"
    stage_fixture beam test
    # Retest pins an already released binary via TEST_APK_VERSION. The
    # current source build can still carry the previous version number.
    case "${TEST_APK_VERSION:-}" in
      0.0.[1-7]-alpha) launch_game --import-zip ;;
      *)
        stage_fixture desert map
        launch_game --import-map --import-zip
        ;;
    esac
    out=evidence/candidate-restored
    mkdir -p "$out"
    adb shell am force-stop "$package"
    launch_game --restored

    # Keep the installed BeamNG vehicle. Select and drive on an imported
    # terrain through the same file picker, with a unique test-only colour.
    adb shell am force-stop "$package"
    out=evidence/candidate-terrain
    mkdir -p "$out"
    stage_fixture device_map test
    launch_game --import-terrain

    # Start with a clean garage on this run's disposable CI emulator only.
    [[ "${GITHUB_ACTIONS:-}" == true && "$(adb emu avd name | head -1 | tr -d '\r')" == smoke ]]
    adb shell am force-stop "$package"
    adb shell pm clear "$package" | grep -q Success
    out=evidence/candidate-rig
    mkdir -p "$out"
    sha256sum "$file" | tee "$out/apk.sha256"
    stage_fixture uniform test
    launch_game --rig
  else
    launch_game
  fi
  if [[ "$2" == published ]]; then
    out="evidence/$2-portrait"
    mkdir -p "$out"
    adb shell am force-stop "$package"
    adb shell wm fixed-to-user-rotation default
    adb shell wm user-rotation lock 0
    wait_for_screen 720 1280
    launch_game --menu-only
  fi
}
if [[ -n "$published" ]]; then
  check_apk "$published" published
  if cmp -s "$published" "build/$apk"; then exit 0; fi
  # Different preview keys cannot be installed over each other. Only reset our CI AVD.
  [[ "$(adb emu avd name | head -1 | tr -d '\r')" == smoke ]]
  adb uninstall "$package"
fi
check_apk "build/$apk" candidate
