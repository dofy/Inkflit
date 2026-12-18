#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root=$(mktemp -d "${TMPDIR:-/tmp}/inkflit-settings-logic.XXXXXX")
trap 'rm -rf -- "$root"' EXIT
# Foundation CLI only. The test supplies a syntax double and rejects runner arguments.
swiftc -target arm64-apple-macos13.0 Sources/Script*.swift Sources/TextScriptLibrary.swift \
  tests/script-settings.swift -o "$root/settings-logic"
"$root/settings-logic"
