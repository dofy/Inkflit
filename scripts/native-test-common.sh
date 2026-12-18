# Shared by the native test entry points, which run from the repository root.
native_args=("$@")
interactive=
if [[ "$0" == scripts/test-native-interactive.sh ]]; then
  interactive=${interactive_case:?Select exactly one approved interactive case}
fi

cleanup_native_test() {
  if [[ -n "${test_bundle_id:-}" ]]; then
    defaults delete "$test_bundle_id" >/dev/null 2>&1 || true
    rm -f -- "$HOME/Library/Preferences/$test_bundle_id.plist"
  fi
  if [[ -n "${test_dir:-}" ]]; then rm -rf -- "$test_dir"; fi
}

setup_native_test() {
  local template=$1 id_prefix=$2 bundle_name=$3 temp_base=${4:-${TMPDIR:-/tmp}}
  # L4 needs a live guard. L5 re-enters only through the named case.
  if [[ -n "${INKFLIT_QUEUE_GROUP:-}" ]]; then
    [[ "$interactive" == "${INKFLIT_INTERACTIVE_CASE:-}" && "${INKFLIT_QUEUE_ENTRY:?}" == "${0##*/}" ]]
    python3 -c 'import os,sys
g = int(os.environ["INKFLIT_QUEUE_GROUP"])
if os.getpgrp() != g or os.getsid(0) != g or g <= 1: sys.exit("invalid native queue")
if not os.environ.get("INKFLIT_INTERACTIVE_CASE"): os.kill(int(os.environ["INKFLIT_OBSERVER_PID"]), 0)'
    test_dir=${INKFLIT_TEST_ROOT:?}
    test_bundle_id=${INKFLIT_TEST_BUNDLE:?}
    test_app="$test_dir/$bundle_name"
    return
  fi
  # Do not inherit unrelated scenario flags or desktop QA overrides.
  for variable in ${!INKFLIT_@}; do
    case "$variable" in
      INKFLIT_TEST_UI_LANGUAGE|INKFLIT_QA_MCP_SDK|INKFLIT_REQUIRE_SHORTCUT_RESTORE_TEST) ;;
      *) unset "$variable" ;;
    esac
  done
  test_dir=
  test_bundle_id=
  trap cleanup_native_test EXIT
  INKFLIT_CODESIGN_IDENTITY=- npm run build
  test_dir=$(mktemp -d "${temp_base%/}/$template.XXXXXX")
  # Match Foundation's spelling for absent leaves as well as existing files.
  if [[ "$test_dir" == /private/var/* || "$test_dir" == /private/tmp/* ]]; then
    [[ "$test_dir" -ef "${test_dir#/private}" ]]
    test_dir="${test_dir#/private}"
  fi
  test_app="$test_dir/$bundle_name"
  test_bundle_id="local.inkflit.tests.$id_prefix.$(uuidgen)"
  ditto build/Inkflit.app "$test_app"
  /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $test_bundle_id" "$test_app/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c "Delete :CFBundleURLTypes" "$test_app/Contents/Info.plist"
  local flags=(-D INKFLIT_NATIVE_TEST)
  if [[ -n "$interactive" ]]; then
    flags+=(-D INKFLIT_INTERACTIVE)
    export INKFLIT_INTERACTIVE_CASE="$interactive"
    if [[ "$interactive" == backdrop ]]; then
      export INKFLIT_TEST_BACKDROP=1 INKFLIT_TEST_CAPTURE="$test_dir/backdrop.png"
    elif [[ "$interactive" == settings-capture ]]; then
      export INKFLIT_SETTINGS_CAPTURE_DIR="$test_dir"
    elif [[ "$interactive" == scripts-capture ]]; then
      export INKFLIT_SCRIPT_SHOTS="$test_dir"
    fi
  else
    swiftc scripts/FocusGuard.swift -o "$test_dir/FocusGuard"
    node_modules/.bin/esbuild tests/native-input.js --bundle --minify --format=iife --target=safari16 \
      --define:INKFLIT_BACKGROUND=true --outfile="$test_app/Contents/Resources/web/editor.js"
  fi
  local sources=() source host="$test_dir/background-sources"
  if [[ -z "$interactive" ]]; then
    python3 -B scripts/native-test-sources.py "$host"
  fi
  for source in Sources/*.swift; do
    if [[ -z "$interactive" && -f "$host/${source##*/}" ]]; then
      sources+=("$host/${source##*/}")
    else
      sources+=("$source")
    fi
  done
  swiftc "${flags[@]}" "${sources[@]}" tests/Native*Test.swift \
    -o "$test_app/Contents/MacOS/Inkflit" \
    -framework Cocoa -framework WebKit -framework JavaScriptCore -framework Carbon -framework ServiceManagement \
    -F "$test_app/Contents/Frameworks" -framework Sparkle -Xlinker -rpath -Xlinker '@loader_path/../Frameworks'
  codesign --force --sign - --timestamp=none "$test_app"
  export INKFLIT_TEST_ROOT="$test_dir" INKFLIT_TEST_BUNDLE="$test_bundle_id"
  export INKFLIT_QUEUE_ENTRY="${0##*/}"
  if [[ -z "$interactive" ]]; then
    python3 -B scripts/native_guard.py "$test_dir/FocusGuard" "$test_bundle_id" \
      /bin/bash "scripts/$INKFLIT_QUEUE_ENTRY" ${native_args[@]+"${native_args[@]}"}
  else
    python3 -B scripts/native_guard.py --interactive "$test_bundle_id" \
      /bin/bash scripts/test-native-interactive.sh "$interactive"
  fi
  exit 0
}
