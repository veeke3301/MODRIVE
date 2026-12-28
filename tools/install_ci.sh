#!/usr/bin/env bash
# For a GitHub-hosted Ubuntu runner with Java and the Android SDK preinstalled.
set -euo pipefail
: "${ANDROID_HOME:?}" "${JAVA_HOME:?}" "${RUNNER_TEMP:?}" "${GITHUB_PATH:?}"
cd "$RUNNER_TEMP"
export PATH="$ANDROID_HOME/cmdline-tools/latest/bin:$PATH"
sdkmanager --install 'platforms;android-36' 'build-tools;36.1.0' 'platform-tools'
base=https://github.com/godotengine/godot/releases/download/4.8-stable
curl --fail --location --retry 3 "$base/Godot_v4.8-stable_linux.x86_64.zip" -o editor.zip
curl --fail --location --retry 3 "$base/Godot_v4.8-stable_export_templates.tpz" -o templates.tpz
sha256sum --check <<'HASHES'
df6cc1aa1dab73ae61bfe9607a4cbcd8e9d8312f1c2792bc7234c2c3bb3b8893  editor.zip
b8469c093e25fab3b78c8e3e12474cd962550116ba363eac7bb83adc9c730c78  templates.tpz
HASHES
mkdir -p engine "$HOME/.local/share/godot/export_templates/4.8.stable" "$HOME/.config/godot"
unzip -q editor.zip -d engine
mv engine/Godot_v4.8-stable_linux.x86_64 engine/godot
chmod +x engine/godot
echo "$RUNNER_TEMP/engine" >> "$GITHUB_PATH"
unzip -qj templates.tpz 'templates/android_*.apk' templates/version.txt -d "$HOME/.local/share/godot/export_templates/4.8.stable"
cat > "$HOME/.config/godot/editor_settings-4.8.tres" <<SETTINGS
[gd_resource type="EditorSettings" format=3]

[resource]
export/android/android_sdk_path = "$ANDROID_HOME"
export/android/java_sdk_path = "$JAVA_HOME"
SETTINGS
