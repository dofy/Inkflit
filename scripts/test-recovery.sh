#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/native-test-common.sh
setup_native_test inkflit-recovery recovery Test.app
python3 - "$test_dir/store" <<'PY'
import base64, json, pathlib, sys
root = pathlib.Path(sys.argv[1]); (root / 'notes').mkdir(parents=True)
def index(updated):
    return json.dumps({'version': 1, 'notes': [{'id': 'test', 'updated': updated}], 'selected': 'test'}).encode()
(root / 'index.json').write_bytes(index('external'))
(root / 'notes/dGVzdA.md').write_text('current external body')
record = root / '.inkflit-save.json'
record.touch(mode=0o600)
record.write_text(json.dumps({'beforeIndex': base64.b64encode(index('1')).decode(),
    'afterIndex': base64.b64encode(index('2')).decode(),
    'bodies': [{'id': 'test', 'before': 'old', 'after': 'new'}], 'deletions': [], 'date': 0}))
PY
if [[ "$interactive" != system-quit ]]; then
for first_launch in 1 0; do
  INKFLIT_ISOLATED_TEST=1 INKFLIT_FILE_STORAGE_TEST=1 INKFLIT_DATA_PATH="$test_dir/store/index.json" INKFLIT_RECOVERY_CONFLICT_TEST=1 INKFLIT_RECOVERY_FIRST_LAUNCH="$first_launch" python3 - "$test_app/Contents/MacOS/Inkflit" <<'PY'
import subprocess, sys
try:
    result = subprocess.run([sys.argv[1]], timeout=15)
except subprocess.TimeoutExpired:
    sys.exit('FAIL: native recovery test timed out')
sys.exit(result.returncode)
PY
done
fi
modes=(reopen quit-merge quit rebuild palettes)
if [[ "$interactive" == system-quit ]]; then modes=(quit-merge); fi
for mode in "${modes[@]}"; do
  root="$test_dir/$mode"
  mkdir -p "$root"/{notes,backups,trash}
  printf alpha > "$root/notes/YQ.md"
  printf bravo > "$root/notes/Yg.md"
  printf '%s' '{"version":1,"selected":"a","notes":[{"id":"a","updated":"1"},{"id":"b","updated":"2"}]}' > "$root/index.json"
  INKFLIT_ISOLATED_TEST=1 INKFLIT_FILE_STORAGE_TEST=1 INKFLIT_DATA_PATH="$root/index.json" INKFLIT_CONSISTENCY_TEST="$mode" python3 - "$test_app/Contents/MacOS/Inkflit" "$root" "$mode" <<'PY'
import json, os, pathlib, subprocess, sys, time
binary, folder, mode = sys.argv[1:]
root = pathlib.Path(folder)
app = subprocess.Popen([binary])
try:
    if mode == 'quit-merge':
        for _ in range(200):
            if (root/'ready-to-quit').exists(): break
            time.sleep(.05)
        else: sys.exit('FAIL: window not ready for system quit')
        if os.environ.get('INKFLIT_INTERACTIVE_CASE') == 'system-quit':
            subprocess.run(['swift', '-e', 'import AppKit; guard let app = NSRunningApplication(processIdentifier: ' + str(app.pid) + '), app.terminate() else { exit(1) }'], check=True, timeout=30)
        else:
            (root/'request-quit').touch()
    if app.wait(timeout=20): sys.exit('FAIL: ' + mode)
finally:
    if app.poll() is None: app.kill(); app.wait()
if mode.startswith('quit'):
    records = list(root.glob('inkflit-save-conflict-*.json'))
    bodies = [(root/'notes'/file).read_text() for file in ('YQ.md', 'Yg.md')]
    if mode == 'quit':
        assert bodies == ['external','bravo'] and len(records) == 1
        assert records[0].stat().st_mode & 0o777 == 0o600
        assert json.loads(records[0].read_text())['bodies'][0]['after'] == 'local-alpha'
        subprocess.run([binary], env=dict(os.environ,INKFLIT_CONSISTENCY_TEST='restart'),check=True,timeout=15)
    else:
        assert bodies == ['local-alpha','external'] and not records
    print('PASS', mode, 'saved both versions')
PY
done
