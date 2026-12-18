#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/native-test-common.sh
setup_native_test inkflit-commands commands Test.app
python3 -B scripts/native_scenarios.py commands "$test_app/Contents/MacOS/Inkflit" "$test_dir" "${1:-}"
