#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
export XDG_DATA_HOME="$tmp/userdata"
python3 tests/fixtures.py "$tmp"
godot --headless --import 2>&1 | tee "$tmp/import.log"
godot --headless --script tests/test_mods.gd -- "$tmp" 2>&1 | tee "$tmp/tests.log"
godot --headless --quit-after 4 2>&1 | tee "$tmp/boot.log"
if grep -E 'SCRIPT ERROR:|^ERROR:|^FAIL ' "$tmp"/*.log; then exit 1; fi
grep -q 'checks, 0 failures' "$tmp/tests.log"
