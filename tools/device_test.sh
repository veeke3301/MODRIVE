#!/usr/bin/env bash
# Launch an Android 11 x86_64 Google APIs image with libndk_translation (arm64-v8a).
set -euo pipefail
export PATH="$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$PATH"
mkdir -p evidence
if [[ ! -w /dev/kvm ]]; then
  sudo chgrp "$(id -gn)" /dev/kvm
  sudo chmod g+rw /dev/kvm
fi
image='system-images;android-30;google_apis;x86_64'
sdkmanager --install 'emulator' "$image"
echo no | avdmanager create avd --name smoke --package "$image" --device pixel_2
adb start-server
emulator @smoke -no-window -no-snapshot -no-boot-anim -no-audio -no-metrics \
  -gpu swiftshader_indirect -feature -Vulkan -cores 2 -memory 2560 -skin 720x1280 \
  > evidence/emulator.log 2>&1 &
emu=$!
cleanup() {
  timeout 10 adb logcat -d -s godot:V Godot:V AndroidRuntime:E > evidence/runtime.log || true
  tail -80 evidence/runtime.log || true
  tail -20 evidence/emulator.log || true
  kill "$emu" || true
}
trap cleanup EXIT
timeout 240 bash -c 'adb wait-for-device; until adb shell getprop sys.boot_completed | grep -q 1; do sleep 2; done'
adb shell input keyevent 82
adb shell getprop ro.product.cpu.abilist | grep -F arm64-v8a
adb shell getprop ro.dalvik.vm.native.bridge
(cd build && sha256sum --check SHA256SUMS)
adb install --no-streaming build/MODRIVE-*.apk
adb shell pm path org.modrive.sandbox
adb shell am start -W -a android.intent.action.MAIN -c android.intent.category.LAUNCHER -p org.modrive.sandbox
sleep 20
adb shell pidof org.modrive.sandbox
adb shell dumpsys activity activities | grep -E 'mResumedActivity.*org.modrive.sandbox'
adb exec-out screencap -p > evidence/menu.png
# Enter starts the built-in drive without the need for any imported user content.
adb shell input keyevent KEYCODE_ENTER
sleep 12
adb shell pidof org.modrive.sandbox
adb exec-out screencap -p > evidence/track.png
adb logcat -d -s godot:V Godot:V AndroidRuntime:E > evidence/runtime.log
if grep -E 'SCRIPT ERROR:|FATAL EXCEPTION|Failed to load script|SHADER ERROR:' evidence/runtime.log; then exit 1; fi
