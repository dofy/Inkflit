#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/native-test-common.sh
setup_native_test inkflit-commands commands Test.app
printf '%s' '{"notes":[{"id":"first","content":"initial","updated":"1"}],"selected":"first"}' > "$test_dir/notes.json"
if [[ "${1:-}" != "--protection" ]]; then
for restart in 0 1; do
  INKFLIT_ISOLATED_TEST=1 INKFLIT_DATA_PATH="$test_dir/notes.json" INKFLIT_COMMAND_TEST=1 INKFLIT_COMMAND_HISTORY_RESTART_TEST="$restart" INKFLIT_TEST_UI_LANGUAGE="${INKFLIT_TEST_UI_LANGUAGE:-en}" python3 - "$test_app/Contents/MacOS/Inkflit" <<'PY'
import subprocess,sys
try: result=subprocess.run([sys.argv[1]],timeout=25)
except subprocess.TimeoutExpired: sys.exit('FAIL: command palette test timed out')
if result.returncode: sys.exit(result.returncode)
PY
done
if [[ "$interactive" == shortcut ]]; then exit 0; fi
store="$test_dir/note-order"
mkdir -p "$store/notes" "$store/backups" "$store/trash"
printf '%s' 'initial' > "$store/notes/Zmlyc3Q.md"
printf '%s' '{"version":1,"selected":"first","notes":[{"id":"first","updated":"1"}]}' > "$store/index.json"
for stage in edit restart; do
  INKFLIT_ISOLATED_TEST=1 INKFLIT_FILE_STORAGE_TEST=1 INKFLIT_COMMAND_TEST=1 INKFLIT_NOTE_ORDER_TEST="$stage" INKFLIT_TEST_UI_LANGUAGE=en INKFLIT_DATA_PATH="$store/index.json" python3 - "$test_app/Contents/MacOS/Inkflit" <<'PYTEST'
import subprocess, sys
sys.exit(subprocess.run([sys.argv[1]], timeout=25).returncode)
PYTEST
done
fi
# Exercise encryption and page turns in fresh stores at the default and minimum window sizes.
for window_size in default compact; do
  if [[ "$window_size" == compact ]]; then
    defaults write "$test_bundle_id" windowSize -dict width -float 300 height -float 280
  fi
  store="$test_dir/store-$window_size"
  mkdir -p "$store/notes" "$store/backups" "$store/trash"
  printf '%s' 'initial' > "$store/notes/Zmlyc3Q.md"
  printf '%s' '{"version":1,"selected":"first","notes":[{"id":"first","updated":"1"}]}' > "$store/index.json"
  INKFLIT_ISOLATED_TEST=1 INKFLIT_FILE_STORAGE_TEST=1 INKFLIT_PROTECTION_TEST=1 INKFLIT_TEST_UI_LANGUAGE=en INKFLIT_DATA_PATH="$store/index.json" python3 - "$test_app/Contents/MacOS/Inkflit" <<'PYTEST'
import subprocess, sys
sys.exit(subprocess.run([sys.argv[1]], timeout=25).returncode)
PYTEST
done
