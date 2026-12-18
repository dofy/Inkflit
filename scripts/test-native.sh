#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# -gt 1 ]]; then echo "Expected a single scenario" >&2; exit 2; fi
if [[ $# == 0 && -z "${INKFLIT_QUEUE_GROUP:-}" ]]; then bash scripts/test-script-engine.sh; fi
case "${1:-}" in
  ""|--attachments|--vim-clipboard|--focus-probe|--text-scripts) ;;
  *) echo "Unknown native scenario" >&2; exit 2 ;;
esac
source scripts/native-test-common.sh
setup_native_test inkflit-native-test nativetest InkflitNativeTest.app
python3 -B scripts/native_scenarios.py editor "$test_app/Contents/MacOS/Inkflit" "$test_dir" "${1:-}"
