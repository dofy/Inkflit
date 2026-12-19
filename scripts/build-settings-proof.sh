#!/bin/bash
# Compile only. This target has its own entry point and never joins a test queue.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
root=$1
bundle=$2
[[ "$root" = /* && -d "$root" && ! -L "$root" && "$bundle" =~ ^local\.inkflit\.tests\.settings\.[a-f0-9]{32}$ ]]
app="$root/SettingsProof.app"
contents="$app/Contents"
sparkle=build/sparkle-2.10.1/Sparkle.framework
[[ -f "$sparkle/Sparkle" ]] || { echo "Build Inkflit first to cache Sparkle." >&2; exit 1; }
mkdir "$app" "$contents"
mkdir "$contents"/{MacOS,Frameworks,Resources} "$contents/Resources/scripts"
ditto "$sparkle" "$contents/Frameworks/Sparkle.framework"
cp Resources/{EditorThemes.json,Translations.json} "$contents/Resources/"
cp Resources/scripts/*.js "$contents/Resources/scripts/"
plist="$contents/Info.plist"
plutil -create xml1 "$plist"
plutil -insert CFBundleIdentifier -string "$bundle" "$plist"
plutil -insert CFBundleExecutable -string SettingsProof "$plist"
plutil -insert CFBundleName -string SettingsProof "$plist"
plutil -insert CFBundlePackageType -string APPL "$plist"
plutil -insert LSUIElement -bool YES "$plist"
plutil -insert NSHighResolutionCapable -bool YES "$plist"
swiftc scripts/FocusGuard.swift -o "$root/FocusGuard"
swiftc -target arm64-apple-macos13.0 -parse-as-library -D INKFLIT_NATIVE_TEST -D INKFLIT_SETTINGS_PROOF \
  Sources/{Settings,SettingsControls,SettingsAccent,ThemeSwatchGrid,SettingsSidebar,SnippetSettings,NoteWindow,Localization}.swift \
  Sources/{NoteStorage,NoteMigration,NoteEncryption,ScriptActions,ScriptDirectory,ScriptManager,ScriptFiles,ScriptCatalog}.swift \
  Sources/{TextScriptSettings,TextScriptLibrary}.swift tests/NativeDesktopTest.swift tests/settings-proof/*.swift \
  -F "$contents/Frameworks" -framework Sparkle -Xlinker -rpath -Xlinker '@loader_path/../Frameworks' \
  -o "$contents/MacOS/SettingsProof"
codesign --force --deep --sign - --timestamp=none "$contents/Frameworks/Sparkle.framework"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --deep --strict "$app"
