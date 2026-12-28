#!/usr/bin/env bash
# Launch an Android 15 x86_64 Google APIs image with libndk_translation (arm64-v8a).
set -euo pipefail
export PATH="$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$PATH"
mkdir -p evidence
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
hw.ramSize=2560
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
adb start-server
emulator @smoke -no-window -no-snapshot -no-boot-anim -no-audio -no-metrics \
  -gpu swangle -feature -Vulkan -cores 2 -memory 2560 -skin 720x1280 \
  > evidence/emulator.log 2>&1 &
emu=$!
cleanup() {
  timeout 10 adb logcat -d -s godot:V Godot:V AndroidRuntime:E > evidence/runtime.log || true
  timeout 10 adb logcat -b crash -d > evidence/crash.log || true
  timeout 10 adb shell dumpsys activity activities > evidence/activities.log || true
  tail -80 evidence/runtime.log || true
  head -75 evidence/crash.log || true
  tail -20 evidence/emulator.log || true
  kill "$emu" || true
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
adb shell getprop ro.product.cpu.abilist | grep -F arm64-v8a
adb shell getprop ro.dalvik.vm.native.bridge
(cd build && sha256sum --check SHA256SUMS)
adb install --no-streaming build/MODRIVE-*.apk
adb shell pm path org.modrive.sandbox
adb logcat -c
adb shell am start -W -a android.intent.action.MAIN -c android.intent.category.LAUNCHER -p org.modrive.sandbox
timeout 330 "$RUNNER_TEMP/screen-tests/bin/python" -u tools/smoke.py
adb shell dumpsys activity activities | grep -E '(mResumedActivity|topResumedActivity).*org.modrive.sandbox'
adb logcat -d -s godot:V Godot:V AndroidRuntime:E > evidence/runtime.log
if grep -E 'SCRIPT ERROR:|FATAL EXCEPTION|Failed to load script|SHADER ERROR:|Program linking failed|shader failed to compile' evidence/runtime.log; then exit 1; fi
