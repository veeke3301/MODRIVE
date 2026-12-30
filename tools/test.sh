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
grep -Eq '(^| )[1-9][0-9]* checks, 0 failures$' "$tmp/tests.log"
for suite in stage2_archives discovery_regressions map_regressions test_materials stage2_stream stage2_vehicle vehicle_assembly stage2_map stage2_accessors stage2_zip terrain_buffers; do
  args=()
  if [[ "$suite" == stage2_archives || "$suite" == discovery_regressions || "$suite" == stage2_stream ]]; then args=(-- "$tmp"); fi
  XDG_DATA_HOME="$tmp/$suite" godot --headless --fixed-fps 60 --script "tests/$suite.gd" "${args[@]}" 2>&1 | tee "$tmp/$suite.log"
  grep -Eq '(^| )[1-9][0-9]* checks, 0 failures$' "$tmp/$suite.log"
done
XDG_DATA_HOME="$tmp/road" godot --headless --fixed-fps 60 --script tests/road_test.gd -- "$tmp" 2>&1 | tee "$tmp/road.log"
grep -q 'Road failures 0' "$tmp/road.log"
if grep -E 'SCRIPT ERROR:|^ERROR:|^FAIL ' "$tmp"/*.log; then exit 1; fi
