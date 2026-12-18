#!/bin/bash
# L5 only. One named, explicitly approved case. No default or "all".
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $# == 1 ]] || { echo 'Select exactly one approved interactive case.' >&2; exit 2; }
interactive_case=$1
shift
case "$interactive_case" in
  placement) source scripts/test-window-placement.sh ;;
  regions|real|cursor) source scripts/test-toolbar-drag.sh ;;
  shortcut) source scripts/test-command-palette.sh ;;
  protection) source scripts/test-command-palette.sh --protection ;;
  attachments|backdrop) source scripts/test-native.sh --attachments ;;
  vim-focus) source scripts/test-vim-toggle.sh ;;
  settings-capture) source scripts/test-snippets.sh ;;
  scripts-capture) source scripts/test-native.sh --text-scripts ;;
  settings-focus) source scripts/test-settings-appearance.sh ;;
  system-quit) source scripts/test-recovery.sh ;;
  *) echo 'Expected placement, regions, real, cursor, shortcut, protection, attachments, backdrop, settings-capture, scripts-capture, settings-focus, system-quit or vim-focus.' >&2; exit 2 ;;
esac
