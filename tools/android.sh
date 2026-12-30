#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
version="$(cat VERSION)"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-alpha(\.[1-9][0-9]*)?)?$ ]]
grep -Fxq "config/version=\"$version\"" project.godot
code="$(sed -n 's/^version\/code=//p' export_presets.cfg)"
[[ "$code" =~ ^[1-9][0-9]*$ ]]
grep -Fxq "version/name=\"$version\"" export_presets.cfg
: "${ANDROID_HOME:?Set ANDROID_HOME to the SDK root}"
export PATH="$ANDROID_HOME/build-tools/36.1.0:$PATH"
mkdir -p build
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
file="MODRIVE-$version-arm64.apk"
godot --headless --export-release Android "$work/engine.apk" >"$work/export.log" 2>&1 || { tail -60 "$work/export.log"; exit 1; }
if grep -E '^ERROR:|SCRIPT ERROR:' "$work/export.log"; then exit 1; fi
zipalign -P 16 -f 4 "$work/engine.apk" "$work/aligned.apk"
if [[ -n "${MODRIVE_KEYSTORE_B64:-}${MODRIVE_ALIAS:-}${MODRIVE_PASSWORD:-}" ]]; then
  : "${MODRIVE_KEYSTORE_B64:?Incomplete signing configuration}" "${MODRIVE_ALIAS:?}" "${MODRIVE_PASSWORD:?}"
  printf %s "$MODRIVE_KEYSTORE_B64" | base64 --decode >"$work/signing.jks"
  note='Подпись ключом проекта MODRIVE.'
else
  export MODRIVE_PASSWORD="$(openssl rand -hex 24)"
  MODRIVE_ALIAS=preview
  keytool -genkeypair -noprompt -alias "$MODRIVE_ALIAS" -keystore "$work/signing.jks" \
      -storepass:env MODRIVE_PASSWORD -keypass:env MODRIVE_PASSWORD -keyalg RSA -keysize 3072 \
      -validity 10000 -dname 'CN=MODRIVE Preview'
  note='У этой предварительной сборки одноразовый ключ. Для установки следующей подписи потребуется переустановка. Сохраните исходные моды отдельно.'
fi
apksigner sign --ks "$work/signing.jks" --ks-key-alias "$MODRIVE_ALIAS" --ks-pass env:MODRIVE_PASSWORD \
  --key-pass env:MODRIVE_PASSWORD --v4-signing-enabled false --out "$work/$file" "$work/aligned.apk"
apksigner verify --verbose --print-certs "$work/$file" | tee "$work/signature"
zipalign -c -P 16 4 "$work/$file"
aapt2 dump badging "$work/$file" > "$work/metadata"
grep -F "package: name='org.modrive.sandbox'" "$work/metadata" | grep -F "versionName='$version'" | grep -F "versionCode='$code'"
grep -Fx "native-code: 'arm64-v8a'" "$work/metadata"
aapt2 dump xmltree --file AndroidManifest.xml "$work/$file" > "$work/manifest"
grep -F "android.intent.action.MAIN" "$work/manifest"
grep -F "android.intent.category.LAUNCHER" "$work/manifest"
python3 - "$work/$file" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1]) as apk:
    if apk.testzip(): raise SystemExit('APK CRC check failed')
    names = apk.namelist()
    assert 'classes.dex' in names and 'assets/project.binary' in names
    assert any('Main.tscn' in n for n in names)
    assert not any(n.startswith('assets/tests/') for n in names)
    libs = [n for n in names if n.startswith('lib/') and n.endswith('.so')]
    assert libs and all(n.startswith('lib/arm64-v8a/') for n in libs)
    for path in libs:
        with apk.open(path) as f: header = f.read(20)
        assert header[:5] == b'\x7fELF\x02' and int.from_bytes(header[18:20], 'little') == 183
PY
printf '\n%s\n\n' "$note" > build/signature.txt
grep 'certificate SHA-256 digest' "$work/signature" >> build/signature.txt
mv "$work/$file" build/
(cd build && sha256sum "$file" | tee SHA256SUMS)
