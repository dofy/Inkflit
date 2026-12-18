#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root=$(mktemp -d "${TMPDIR:-/tmp}/inkflit-script-tests.XXXXXX")
trap 'rm -rf -- "$root"' EXIT
swiftc -target arm64-apple-macos13.0 -O -whole-module-optimization Sources/Script*.swift tests/script-engine.swift \
  -framework JavaScriptCore -o "$root/ScriptTests"
"$root/ScriptTests" "$root"
