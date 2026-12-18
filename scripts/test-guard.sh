#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root=$(mktemp -d "${TMPDIR:-/tmp}/inkflit-guard.XXXXXX")
trap 'rm -rf -- "$root"' EXIT
swiftc -D GUARD_POLICY scripts/FocusGuard.swift -o "$root/policy"
"$root/policy"
swiftc scripts/FocusGuard.swift -o "$root/observer"
swiftc -D GUARD_FIXTURE scripts/FocusGuard.swift -o "$root/fixture"
python3 -B tests/native_guard_test.py "$root/fixture"
swiftc -parse-as-library -D SCENE_FIXTURE tests/NativeBatchTest.swift -o "$root/scene-state"
"$root/scene-state"
python3 -B tests/native_batch_test.py
python3 -B tests/native_webkit_test.py
