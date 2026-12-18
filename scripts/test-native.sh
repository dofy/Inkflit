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
if [[ $# == 0 || "${1:-}" == "--text-scripts" ]]; then
  store="$test_dir/text-tools/source"
  mkdir -p "$store/notes" "$store/backups" "$store/trash"
  printf '%s' '😀abc' > "$store/notes/YQ.md"
  printf '%s' 'second' > "$store/notes/Yg.md"
  printf '%s' '{"version":1,"notes":[{"id":"a","updated":"1"},{"id":"b","updated":"2"}],"selected":"a"}' > "$store/index.json"
  INKFLIT_ISOLATED_TEST=1 INKFLIT_FILE_STORAGE_TEST=1 INKFLIT_DATA_PATH="$store/index.json" \
    INKFLIT_TEST_UI_LANGUAGE=en INKFLIT_TEXT_SCRIPTS_TEST=1 python3 -c 'import subprocess, sys
sys.exit(subprocess.run([sys.argv[1]], timeout=50).returncode)' "$test_app/Contents/MacOS/Inkflit"
  [[ "$(cat "$test_dir/text-tools/moved/notes/YQ.md")" == original ]]
  echo 'PASS quit cancels pending script without writeback'
  if [[ "${1:-}" == "--text-scripts" ]]; then exit 0; fi
fi
if [[ "${1:-}" == --focus-probe ]]; then
  printf '%s' '{"notes":[{"id":"probe","content":"","updated":"1"}],"selected":"probe"}' > "$test_dir/notes.json"
  INKFLIT_ISOLATED_TEST=1 INKFLIT_DATA_PATH="$test_dir/notes.json" INKFLIT_FOCUS_PROBE=1 \
    python3 -c 'import subprocess,sys; sys.exit(subprocess.run([sys.argv[1]],timeout=15).returncode)' "$test_app/Contents/MacOS/Inkflit"
  exit 0
fi
python3 - "$test_dir/attachments-store" "$test_app/Contents/MacOS/Inkflit" "${1:-}" <<'PY'
import base64, json, os, pathlib, subprocess, sys
root = pathlib.Path(sys.argv[1])
(root / 'notes').mkdir(parents=True)
notes = {'test': 'First line\nDrop here', 'picker': ''}
for note_id, content in notes.items():
    filename = base64.urlsafe_b64encode(note_id.encode()).decode().rstrip('=') + '.md'
    (root / 'notes' / filename).write_text(content, encoding='utf-8')
for name in ('backups', 'trash'):
    (root / name).mkdir()
(root / 'index.json').write_text(json.dumps({
    'version': 1, 'selected': 'test',
    'notes': [{'id': note_id, 'updated': '2026-01-01'} for note_id in notes]
}), encoding='utf-8')
env = {**os.environ, 'INKFLIT_ISOLATED_TEST': '1', 'INKFLIT_FILE_STORAGE_TEST': '1',
       'INKFLIT_ATTACHMENT_TEST': '1', 'INKFLIT_DATA_PATH': str(root / 'index.json')}
if sys.argv[3] == '--vim-clipboard':
    env['INKFLIT_VIM_CLIPBOARD_TEST'] = '1'
try:
    result = subprocess.run([sys.argv[2]], env=env, timeout=25)
except subprocess.TimeoutExpired:
    sys.exit('FAIL: native editor test timed out')
sys.exit(result.returncode)
PY
if [[ "${1:-}" == "--attachments" || "${1:-}" == "--vim-clipboard" ]]; then exit 0; fi
for indentation in spaces2 spaces4 tabs; do
  python3 - "$test_dir/notes.json" <<'PY'
import json, sys
with open(sys.argv[1], 'w', encoding='utf-8') as f:
    json.dump({'notes': [{'id': 'test', 'content': ':::inkflit code json\n\n:::end', 'updated': '2026-01-01'}, {'id': 'pairs', 'content': ':::inkflit code json\n\n:::end', 'updated': '2026-01-01'}, {'id': 'plain', 'content': '', 'updated': '2026-01-01'}, {'id': 'gap', 'content': '// comment\n\n:::inkflit code json\n{}\n:::end', 'updated': '2026-01-01'}, {'id': 'open', 'content': ':::inkflit code json\n{}\n:::end', 'updated': '2026-01-01'}, {'id': 'checklist', 'content': ':::inkflit list\nroot\n  parent\napple\n[x] done\n- [ ] task\n:::end', 'updated': '2026-01-01'}], 'selected': 'test'}, f)
PY
  INKFLIT_ISOLATED_TEST=1 INKFLIT_DATA_PATH="$test_dir/notes.json" INKFLIT_NATIVE_TEST=1 INKFLIT_NATIVE_INDENT="$indentation" python3 - "$test_app/Contents/MacOS/Inkflit" <<'PY'
import subprocess, sys
try:
    result = subprocess.run([sys.argv[1]], timeout=30)
except subprocess.TimeoutExpired:
    sys.exit('FAIL: native test timed out')
if result.returncode:
    sys.exit(result.returncode)
PY
done
python3 - "$test_dir/notes.json" <<'PY'
import json, sys
content='// body note\n# One\n## Two\n### Three\n#### Four\n##### Five\n###### Six\n:::inkflit list\n// list note\nList item\n:::end\n-\n:::inkflit code js\n// code note\n# code heading\n:::end'
with open(sys.argv[1], 'w', encoding='utf-8') as f:
    json.dump({'notes':[{'id':'test','content':content,'updated':'2026-01-01'}],'selected':'test'}, f)
PY
INKFLIT_ISOLATED_TEST=1 INKFLIT_DATA_PATH="$test_dir/notes.json" INKFLIT_TYPOGRAPHY_TEST=1 python3 - "$test_app/Contents/MacOS/Inkflit" <<'PY'
import subprocess, sys
try:
    result=subprocess.run([sys.argv[1]], timeout=15)
except subprocess.TimeoutExpired:
    sys.exit('FAIL: native typography test timed out')
if result.returncode:
    sys.exit(result.returncode)
PY
python3 - "$test_dir/notes.json" <<'PY'
import json, sys
content='// body note\n# One\n## Two\n### Three\n#### Four\n##### Five\n###### Six'
with open(sys.argv[1], 'w', encoding='utf-8') as f:
    json.dump({'notes':[{'id':'test','content':content,'updated':'2026-01-01'}],'selected':'test'}, f)
PY
INKFLIT_ISOLATED_TEST=1 INKFLIT_DATA_PATH="$test_dir/notes.json" INKFLIT_TYPOGRAPHY_VIM_TEST=1 python3 - "$test_app/Contents/MacOS/Inkflit" <<'PY'
import subprocess, sys
try:
    result=subprocess.run([sys.argv[1]], timeout=35)
except subprocess.TimeoutExpired:
    sys.exit('FAIL: native typography Vim test timed out')
if result.returncode:
    sys.exit(result.returncode)
PY
mkdir -p "$test_dir/file-storage"
mkdir -p "$test_dir/file-storage/notes" "$test_dir/file-storage/backups" "$test_dir/file-storage/trash"
printf '%s' first > "$test_dir/file-storage/notes/Zmlyc3Q.md"
printf '%s' second > "$test_dir/file-storage/notes/c2Vjb25k.md"
printf '%s' '{"version":1,"notes":[{"id":"first","updated":"1"},{"id":"second","updated":"2"}],"selected":"first"}' > "$test_dir/file-storage/index.json"
INKFLIT_ISOLATED_TEST=1 INKFLIT_DATA_PATH="$test_dir/file-storage/index.json" INKFLIT_FILE_STORAGE_TEST=1 python3 - "$test_app/Contents/MacOS/Inkflit" <<'PY'
import subprocess, sys
try:
    result=subprocess.run([sys.argv[1]], timeout=20)
except subprocess.TimeoutExpired:
    sys.exit('FAIL: native file storage test timed out')
if result.returncode:
    sys.exit(result.returncode)
PY
python3 - "$test_dir/notes.json" <<'PY'
import json, sys
with open(sys.argv[1], 'w', encoding='utf-8') as f:
    json.dump({'notes':[{'id':'test','content':'// body note','updated':'2026-01-01'}],'selected':'test'}, f)
PY
INKFLIT_ISOLATED_TEST=1 INKFLIT_DATA_PATH="$test_dir/notes.json" INKFLIT_COMMENT_VIM_TEST=1 python3 - "$test_app/Contents/MacOS/Inkflit" <<'PY'
import subprocess, sys
try:
    result=subprocess.run([sys.argv[1]], timeout=15)
except subprocess.TimeoutExpired:
    sys.exit('FAIL: native comment Vim test timed out')
if result.returncode:
    sys.exit(result.returncode)
PY
python3 - "$test_dir/notes.json" <<'PY'
import json, sys
content='// first\n// second\n// third\n:::inkflit code js\n// code comment\nconst x = 3;\n:::end\n// after code\n// next\n:::inkflit list\n// inside list\napple\n:::end\n// after list'
with open(sys.argv[1], 'w', encoding='utf-8') as f:
    json.dump({'notes':[{'id':'test','content':content,'updated':'2026-01-01'}],'selected':'test'}, f)
PY
INKFLIT_ISOLATED_TEST=1 INKFLIT_DATA_PATH="$test_dir/notes.json" INKFLIT_COMMENT_LAYOUT_TEST=1 python3 - "$test_app/Contents/MacOS/Inkflit" <<'PY'
import subprocess, sys
try:
    result=subprocess.run([sys.argv[1]], timeout=15)
except subprocess.TimeoutExpired:
    sys.exit('FAIL: native comment layout test timed out')
if result.returncode:
    sys.exit(result.returncode)
PY
INKFLIT_ISOLATED_TEST=1 INKFLIT_DATA_PATH="$test_dir/notes.json" INKFLIT_COMMENT_GROUP_VIM_TEST=1 python3 - "$test_app/Contents/MacOS/Inkflit" <<'PY'
import subprocess, sys
try:
    result=subprocess.run([sys.argv[1]], timeout=15)
except subprocess.TimeoutExpired:
    sys.exit('FAIL: native grouped comment Vim test timed out')
if result.returncode:
    sys.exit(result.returncode)
PY
python3 - "$test_dir/notes.json" <<'PY'
import json, sys
notes=[
    {'id':'nav','content':':::inkflit sum\n12\n\n:::end\nplain','updated':'1'},
    {'id':'enter','content':':::inkflit sum\n12\n:::end','updated':'2'},
    {'id':'empty','content':':::inkflit code js\n:::end','updated':'3'},
    {'id':'literal','content':'code js\n[x] literal','updated':'4'},
]
with open(sys.argv[1], 'w', encoding='utf-8') as f:
    json.dump({'notes':notes,'selected':'nav'},f)
PY
INKFLIT_ISOLATED_TEST=1 INKFLIT_DATA_PATH="$test_dir/notes.json" INKFLIT_BLOCK_BOUNDARY_TEST=1 python3 - "$test_app/Contents/MacOS/Inkflit" <<'PY'
import subprocess, sys
try:
    result=subprocess.run([sys.argv[1]], timeout=20)
except subprocess.TimeoutExpired:
    sys.exit('FAIL: native block boundary test timed out')
if result.returncode:
    sys.exit(result.returncode)
PY
python3 - "$test_dir/notes.json" <<'PY'
import json, sys
notes=[{'id':'feature','content':':::inkflit sum\n12\n:::end','updated':'1'},{'id':'plain','content':'','updated':'2'}]
with open(sys.argv[1], 'w', encoding='utf-8') as f:
    json.dump({'notes':notes,'selected':'feature'},f)
PY
INKFLIT_ISOLATED_TEST=1 INKFLIT_DATA_PATH="$test_dir/notes.json" INKFLIT_PLAIN_TEXT_TEST=1 python3 - "$test_app/Contents/MacOS/Inkflit" <<'PY'
import subprocess, sys
try:
    result=subprocess.run([sys.argv[1]], timeout=20)
except subprocess.TimeoutExpired:
    sys.exit('FAIL: native plain-text conversion test timed out')
if result.returncode:
    sys.exit(result.returncode)
PY
for scenario in AUTOSAVE AUTOSAVE_STREAM; do
  data_dir="$test_dir/$scenario"
  mkdir -p "$data_dir/notes" "$data_dir/backups" "$data_dir/trash"
  printf '%s' one > "$data_dir/notes/Zmlyc3Q.md"
  printf '%s' two > "$data_dir/notes/c2Vjb25k.md"
  printf '%s' '{"version":1,"notes":[{"id":"first","updated":"1"},{"id":"second","updated":"2"}],"selected":"first"}' > "$data_dir/index.json"
  env INKFLIT_ISOLATED_TEST=1 INKFLIT_DATA_PATH="$data_dir/index.json" INKFLIT_FILE_STORAGE_TEST=1 "INKFLIT_${scenario}_TEST=1" python3 - "$test_app/Contents/MacOS/Inkflit" "$data_dir" "$scenario" <<'PY'
import pathlib, subprocess, sys
try:
    result=subprocess.run([sys.argv[1]],timeout=25)
except subprocess.TimeoutExpired:
    sys.exit('FAIL: native autosave test timed out')
if result.returncode:
    sys.exit(result.returncode)
root=pathlib.Path(sys.argv[2]); first=(root/'notes'/'Zmlyc3Q.md').read_text(); second=(root/'notes'/'c2Vjb25k.md').read_text()
expected=('abcdone','xyztwo') if sys.argv[3]=='AUTOSAVE' else ('x'*15+'one','two')
if (first,second)!=expected:
    sys.exit('FAIL: final saved content differs after quit')
print('PASS final saved content after',sys.argv[3])
PY
done
for locale in en-US zh-CN zh-TW ja-JP fr-FR; do
  data_dir="$test_dir/onboarding-$locale"
  mkdir -p "$data_dir"
  INKFLIT_ISOLATED_TEST=1 INKFLIT_DATA_PATH="$data_dir/index.json" INKFLIT_FILE_STORAGE_TEST=1 INKFLIT_ONBOARDING_TEST=1 INKFLIT_ONBOARDING_LOCALE_ONLY=1 INKFLIT_TEST_SYSTEM_LANGUAGE="$locale" python3 - "$test_app/Contents/MacOS/Inkflit" <<'PY'
import subprocess, sys
try:
    result=subprocess.run([sys.argv[1]],timeout=15)
except subprocess.TimeoutExpired:
    sys.exit('FAIL: native onboarding locale test timed out')
if result.returncode:
    sys.exit(result.returncode)
PY
done
data_dir="$test_dir/onboarding-regeneration"
mkdir -p "$data_dir"
INKFLIT_ISOLATED_TEST=1 INKFLIT_DATA_PATH="$data_dir/index.json" INKFLIT_FILE_STORAGE_TEST=1 INKFLIT_ONBOARDING_TEST=1 INKFLIT_TEST_SYSTEM_LANGUAGE=ja-JP INKFLIT_TEST_UI_LANGUAGE=en python3 - "$test_app/Contents/MacOS/Inkflit" <<'PY'
import subprocess, sys
try:
    result=subprocess.run([sys.argv[1]],timeout=30)
except subprocess.TimeoutExpired:
    sys.exit('FAIL: native onboarding regeneration test timed out')
if result.returncode:
    sys.exit(result.returncode)
PY
python3 - "$test_dir/onboarding-en-US/index.json" "$test_dir/onboarding-original-ids.json" <<'PY'
import json,sys
index=json.load(open(sys.argv[1]));json.dump([note['id'] for note in index['notes']],open(sys.argv[2],'w'))
PY
INKFLIT_ISOLATED_TEST=1 INKFLIT_DATA_PATH="$test_dir/onboarding-en-US/index.json" INKFLIT_FILE_STORAGE_TEST=1 INKFLIT_ONBOARDING_TEST=1 INKFLIT_ONBOARDING_LOCALE_ONLY=1 INKFLIT_TEST_SYSTEM_LANGUAGE=ja-JP INKFLIT_TEST_EXPECT_LANGUAGE=en python3 - "$test_app/Contents/MacOS/Inkflit" <<'PY'
import subprocess, sys
try:
    result=subprocess.run([sys.argv[1]],timeout=15)
except subprocess.TimeoutExpired:
    sys.exit('FAIL: native onboarding restart test timed out')
if result.returncode:
    sys.exit(result.returncode)
PY
python3 - "$test_dir/onboarding-en-US/index.json" "$test_dir/onboarding-original-ids.json" <<'PY'
import json,sys
index=json.load(open(sys.argv[1]));original=json.load(open(sys.argv[2]))
if [note['id'] for note in index['notes']]!=original:sys.exit('FAIL: restart changed existing guide notes')
print('PASS restart preserves existing note IDs and language')
PY
collision_dir="$test_dir/onboarding-conflict"
mkdir -p "$collision_dir/notes"
printf '%s' 'existing data' > "$collision_dir/notes/existing.md"
INKFLIT_ISOLATED_TEST=1 INKFLIT_DATA_PATH="$collision_dir/index.json" INKFLIT_FILE_STORAGE_TEST=1 INKFLIT_ONBOARDING_TEST=1 INKFLIT_ONBOARDING_COLLISION_TEST=1 python3 - "$test_app/Contents/MacOS/Inkflit" <<'PY'
import subprocess,sys
try:
    result=subprocess.run([sys.argv[1]],timeout=15)
except subprocess.TimeoutExpired:
    sys.exit('FAIL: native onboarding conflict test timed out')
if result.returncode:
    sys.exit(result.returncode)
PY
python3 - "$test_dir/notes.json" <<'PY'
import json,sys
content='# Title\nShortcut ⌘[ / ⌘]\n**粗體** and [link](https://example.com)\n:::inkflit code json\n{"name":"value","enabled":true}\n:::end'
notes=[{'id':'first','content':content,'updated':'1'},{'id':'second','content':'second','updated':'2'},{'id':'third','content':'third','updated':'3'}]
with open(sys.argv[1],'w',encoding='utf8') as f:json.dump({'notes':notes,'selected':'first'},f,ensure_ascii=False)
PY
INKFLIT_ISOLATED_TEST=1 INKFLIT_DATA_PATH="$test_dir/notes.json" INKFLIT_READING_NAV_TEST=1 python3 - "$test_app/Contents/MacOS/Inkflit" <<'PY'
import subprocess,sys
try:
    result=subprocess.run([sys.argv[1]],timeout=20)
except subprocess.TimeoutExpired:
    sys.exit('FAIL: native reading and navigation test timed out')
if result.returncode:
    sys.exit(result.returncode)
PY
# Exercise the native Vim motions on a whole-note checklist.
printf '%s' '{"notes":[{"id":"checklist","content":"list: Today\n\n[ ] First item\n  Child item\nLast item","updated":"1"}],"selected":"checklist"}' > "$test_dir/notes.json"
INKFLIT_ISOLATED_TEST=1 INKFLIT_CHECKLIST_PREFIX_TEST=1 INKFLIT_DATA_PATH="$test_dir/notes.json" python3 - "$test_app/Contents/MacOS/Inkflit" <<'PY'
import subprocess, sys
sys.exit(subprocess.run([sys.argv[1]], timeout=30).returncode)
PY
