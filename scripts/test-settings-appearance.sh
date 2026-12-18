#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/native-test-common.sh
setup_native_test inkflit-settings-test settings Test.app
# The editor must ignore preferences from builds that supported custom appearances.
defaults write "$test_bundle_id" uiTheme -string peacock-gold
defaults write "$test_bundle_id" windowColorScheme -string dark
defaults write "$test_bundle_id" codeTheme -string solarized
defaults write "$test_bundle_id" windowOpacity -int 50
defaults write "$test_bundle_id" windowBlur -int 100
defaults write "$test_bundle_id" notePaper -string felt
defaults write "$test_bundle_id" noteTextureStrength -int 100
defaults write "$test_bundle_id" AppleInterfaceStyle -string Dark
python3 -B scripts/native_scenarios.py settings "$test_app/Contents/MacOS/Inkflit" "$test_dir" "${1:-}"
