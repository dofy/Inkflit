# Changelog

## [Unreleased]

## [0.11.0] - 2026-12-28

### Added

- Press `⌘⇧B` to choose from 27 built-in text scripts, including JSON formatting, CSV conversion and duplicate line removal. Press `⌘⇧R` to run the previous script again.
- Manage built-in and custom Boop API v1 scripts in Settings → Snippets & Scripts → Text Scripts. The `scripts/` folder moves with your note library. Only run scripts you trust, as they can read the whole note even when you select a single word.
- Command-click to add cursors or Option-drag to select a column. Scripts process each selection separately. With no text selected, the script runs once on the entire note. Undo the edits together.

### Changed

- Checklists show progress. Code and environment blocks have inline controls, and calculation results sit beside their expressions with a total for the block.
- Browse twelve color themes in the Appearance grid. Settings controls, the toolbar, Vim status and notices pick up the theme accent.
- The offline guide explains scripts, multiple selections and how Inkflit handles results when you edit a note during a script run.

### Fixed

- The active line highlight now clears when the editor loses focus. The Vim cursor stays on attachment icons when lines wrap.
- Password controls remain reachable in short windows.

## [0.10.2] - 2026-12-17

### Fixed

- In Vim Normal mode, `J` now joins lines in env notes and blocks while keeping values masked. Use a count such as `3J` to join several lines and `u` to undo the join. Inkflit blocks joins that would expose a hidden value or cross an env boundary.

## [0.10.1] - 2026-12-17

### Fixed

- Reopening Inkflit picks up external changes to note files and the index. Changes to different notes can now be saved together when reopening or quitting.
- If edits conflict, quitting keeps the files on disk and saves the local draft separately. Inkflit shows the recovery file location on the next launch.

## [0.10.0] - 2026-12-13

### Added

- Click the page number or press `⌘⇧F` to browse notes with previews and modification times. Drag any row to reorder it, or use the buttons below the list to move the current note. Clear the search field to resume sorting.
- Preview themes on the current note and its code highlighting with `⌘⇧P`. Hover over a theme or use the arrow keys. Press Return or click to keep it, or Esc to cancel.
- Five new themes bring the total to twelve. Try Rosé Pine Dawn, Everforest Light, Gruvbox Dark, Everforest Dark or Monokai.
- Look for a small surprise in Settings → About.

### Changed

- Large note lists open and filter faster. Inkflit groups rapid edits into background saves and updates only the index when you change pages or reorder notes without editing them.
- Search, commands and attachments share a consistent layout. Copy, delete and Esc notices appear at the bottom right with a subtle theme tint and a soft shadow.
- A fine outline and a system shadow help the note window stand out against similar backgrounds.

### Fixed

- Open panels keep keyboard focus when notes change. The note list keeps the highlighted note selected when another note moves.
- Page arrows line up with the counter and clear their highlight when the pointer leaves. The attachment dialog's dimming layer follows the window's rounded corners.
- If saving fails during an index rebuild, Inkflit preserves the draft in `inkflit-save-conflict-*.json` before reloading notes. An earlier save retry can no longer overwrite the rebuilt library.
- Quitting immediately after restoring a deleted note now finishes saving the restored note, its position and the selection.

## [0.9.0] - 2026-12-11

- Create a note at the beginning with `⌘⇧N` or at the end with `⌘N`. Move the current note one place earlier or later with `⌘⌥[` or `⌘⌥]`. All four actions are available in the command palette. Moving a note keeps it selected, and its position is saved across restarts.
- Dots separate the individual arrow, Return and Esc key hints in the command palette footer.
- Revealed environment values highlight URLs, connection strings, paths, JSON and variable references. Completed tasks use a clearer strikethrough.

## [0.8.0] - 2026-12-07

### Changed

- One theme now covers the toolbar, note, footer and syntax highlighting. Choose GitHub Light Default, Ayu Light or Catppuccin Latte for a light appearance. Dark options are GitHub Dark Default, One Dark Pro, Dracula and Night Owl.
- Choose a theme in Settings → Appearance or search for its name with ⌘⇧P. The choice persists across restarts. Upgrades start with GitHub Light Default. This replaces separate interface and code palettes, paper textures, window opacity, blur and automatic light/dark switching.
- The note footer displays each key in the global shortcut with the same keycap style as the command palette.
- Vim Normal mode keeps the visual column when moving with `j` and `k` across lines with narrow and wide characters.

### Added

- Command-click an underlined URL in a note to open it. Use **Check for Updates** in the command palette to check for a new version.

### Fixed

- Show note password validation messages in the selected interface language.

## [0.7.0] - 2026-12-03

### Added

- Protect individual notes with a password. Inkflit encrypts the body, imported attachments and saved versions. Unlocked notes stay available while paging. Lock a note from the toolbar or remove encryption with its password.
- Store environment variables in an `env` block or whole note. Values are masked by default. Click to reveal a value or copy a key, value or original line. Copy Value strips one matching pair of outer quotes. Vim Insert reveals the active row, and Normal mode protects hidden values while allowing whole-line deletion.
- Open Settings → MCP to see the available tools and copy a connection command for a locally detected Codex or Claude Code installation. The JSON configuration is always available.

### Changed

- Format Note and MCP format embedded code, math and environment entries consistently, including fenced code inside an environment note. Formatting preserves imported line endings and masks environment values in previews.
- Code line numbers use Space Mono. Code and calculation blocks have rounded corners.

## [0.6.3] - 2026-12-01

### Added

- Sync Vim with the macOS clipboard from Settings → Edit. With sync enabled, `yy` and `dd` write to the system clipboard, and `p` and `P` paste the latest text, including text copied in another app. Sync is off by default. Use `"+` for one-time access.

### Changed

- Give the image preview controls an opaque dark background and clearer icons so they stay readable over light backgrounds.
- Allow more time for the second `Esc` press when hiding an unpinned note in Vim Normal mode.

## [0.6.2] - 2026-12-01

### Added

- Use `⌘B`, `⌘I`, and `⌘⇧X` to toggle bold, italic, and strikethrough in Markdown note text. Use `⌘⇧7` and `⌘⇧8` for numbered and bulleted lists, and choose heading levels or blockquotes from the command palette.
- Render strikethrough directly in note text. Formatting across multiple lines can be undone in one step.

### Changed

- Use `⌘⇧L` to search code block languages and `⌘⇧I` to expand the syntax selection.

### Fixed

- Keep selected text visible above the active-line highlight in body text, comments, and code in light and dark appearances.

## [0.6.1] - 2026-12-01

### Added

- Paste images from the clipboard, drop images from Finder, or use the attachment picker to add images and other files. Browse attachments in the current note with `⌘⇧A`. Hover over an image for a thumbnail or click to open a zoomable preview.
- Preview and search deleted notes and earlier versions before restoring a copy. Open recovery from Settings → Data or directly from the command palette. Restoring a deleted note brings back its attachments.
- Search code block languages by name or alias, such as `md` or `py`. Select Markdown to highlight its headings, list markers, emphasis, links, and inline code.

### Changed

- Show distinct icons for common attachment types, with space on both sides of inline icons. Store new attachments with their note so they follow it into Trash.
- Keep blank notes without attachments out of Trash. `⌘U` still undoes recent deletions.
- Organize Settings in a sidebar with back and forward navigation. When Esc would hide the note while Settings is open, bring Settings forward on the note's display.

## [0.6.0] - 2026-11-24

- Check for new releases automatically or manually from Settings → General. Automatic checks can be turned off.
- Cycle Normal, Keep Open, and Always on Top with the toolbar pin, ⌘⇧T, or the command palette.
- Keep the note visible next to Settings when space allows. The global shortcut brings a pinned note to the display under the pointer.
- Keep the checklist cursor and ordinary character edits out of the checkbox marker and indentation. Deleting leading text preserves the item's level. Use Tab and Shift-Tab to change the level.
- Strike through completed checklist items and dim their text.
- In Vim Normal mode, use `==` to repair checklist indentation or reindent the current line according to the code language and editor setting.
- Use Vim `>>` and `<<` to shift a checklist item with its descendants while respecting the existing depth limit.
- Remove the system shadow's rectangular rim around the rounded note window.
- Show absolute or relative line numbers in a shaded gutter in code blocks. Change either setting from Settings → Edit or the command palette.
- Dim the texture strength control when the background is set to Plain.

## [0.5.0] - 2026-11-24

### Added

- Add an About tab in Settings with the installed version, copyright, and buttons to restore guide notes and open the offline help.
- Adjust the editor font size by 1 pt with ⌘+ or ⌘−, or with the Increase Font Size and Decrease Font Size commands. A brief toast shows the current size.
- Confirm when a code block is copied, whether formatting changed the note, and when the global shortcut is cleared or restored from the command palette. The restore message shows the shortcut.

### Changed

- Increase the line spacing for note text, checklists, and code blocks.

The DMG requires Apple Silicon and macOS 13 or later. The app is ad hoc signed and has no Apple notarization. The release includes `SHA256SUMS.txt` for verification.

## [0.4.0] - 2026-11-23

### Added

- Choose Xuan paper, wool felt, fine sandstone, or coarse linen as a static note background. Adjust texture strength independently of window opacity in Settings or the command palette.
- Choose five new interface palettes in Light and Dark: Cola Red & Blue, Christmas, Lacquer Red, Midnight Gold, and Peacock & Gold.
- Find the searchable keyword for each command in the offline help, with examples for entering custom setting values.

### Changed

- Order commands by their last use, most recent first. Reopening Inkflit restores the order.
- Update the README and offline help in all four languages to cover the new appearance settings and current keyboard shortcuts.

The DMG requires Apple Silicon and macOS 13 or later. The app is ad hoc signed and has no Apple notarization. The release includes `SHA256SUMS.txt` for verification.

## [0.3.0] - 2026-11-23

### Added

- Slide between notes in the direction of navigation with a soft rebound.
- Nudge the page when a shortcut tries to move past the first or last note.
- Pin the note window from the toolbar or command palette to keep it open when pressing Esc or switching apps. Use ⌘W to close it.
- Toggle snippet groups and individual built-in or custom snippets in Settings without deleting them.
- Choose an installed font and size for the note editor in Appearance settings.

### Changed

- Replace note scrollbars with edge cues for content above and below the visible area.
- Put the last command first in the command palette, then rank other commands by recent usage.
- Keep the scientific constant suggestions and placeholder picker focused on frequently used constants.
- Refactor window and snippet settings into dedicated modules, move URL parsing into automation, and consolidate note creation and index generation.
- Tint inline code with the selected interface palette.
- Put Launch at login first in General settings.
- Use theme-colored circular task markers in checklist blocks and Markdown tasks.

### Fixed

- Restore the previous scroll position when returning to a note.
- Apply the selected interface palette and appearance throughout offline help.
- Find the minute unit with `@min` alongside the `min()` function in math snippets.
- Keep Return on the last line of a feature block inside the block.
- Keep the feature block menu next to its trigger when filtering near a window edge.
- Show a no-match message when punctuation in a `/` search has no match. Backspace can return to the previous matches.
- Temporarily use an ASCII keyboard while searching feature block and snippet suggestions, then restore the previous input source.
- Show a no-match message for `@` searches and keep the English input source active until the search ends.
- Reload note contents in the editor after rebuilding the note index.

The DMG requires Apple Silicon and macOS 13 or later. The app is ad hoc signed and has no Apple notarization. The release includes `SHA256SUMS.txt` for verification.

## [0.2.2] - 2026-11-19

### Added

- MCP can page through notes with short summaries, read the selected note, and analyze calculation and checklist blocks.
- MCP can preview a formatting diff for supported code blocks and math expressions, then apply it by note ID if the content still matches the preview.
- New `inkflit://` links open a specific note or go directly to Appearance or Snippets settings.
- **Format Note** in the command palette formats math expression spacing and supported code blocks in the current note. Code follows the existing indentation setting, and the entire change can be undone in one step.
- Press **⌘↩** anywhere in a `list` item or a Markdown task to toggle it, including on a Markdown task's continuation line.
- Math snippets now include 10 mathematical and 50 scientific constants under `@const`. Search for individual constants with names like `@pi` and `@speedoflight`.
- The snippet editor's **Insert placeholder** menu includes math functions, units, currencies, and constants.
- A local install script builds and verifies an app at a new path.
- Choose Follow System, Light, or Dark in Settings or the command palette. The appearance is saved between launches.
- Reset the note window to its default 2:3 size from Appearance settings or the command palette.
- Choose whether to press Esc once or twice to hide the window in Vim Normal mode from Edit settings or the command palette.
- Run more editor, window, recovery, shortcut, and snippet actions from the command palette.

### Changed

- Use the Inkflit app icon in both the sidebar and header of offline help.
- Share command definitions between the command palette, note toolbar, and editor shortcuts. Align command groups and keyboard shortcuts in fixed columns.
- Show command shortcuts and palette navigation hints as keycaps.
- Browse unit suggestions by category. Category names support fuzzy search, and Esc returns from a snippet submenu with the previous query and selection restored.
- Math expressions use the code theme for highlighting. Variable definitions and references match code variables, currency codes match units, and trailing equals signs use the operator style.
- Use GitHub, Solarized, and One Light / One Dark for code highlighting and previews. Each theme follows Inkflit’s appearance. Old theme IDs fall back to GitHub.
- By default, press Esc twice to hide the window in Vim Normal mode. The first press shows a hint.
- Use the current accent color for the Esc hint and a darker background in Dark mode.
- Match the status bar background to the toolbar across themes and window opacities.
- With Vim off, align the note's creation time to the left and the keyboard shortcut to the right of the status bar.
- Offline help now documents time and angle unit names, symbols, and conversions, including the difference between searching for `@sec` and using `s` or `second` in a formula.
- Update the guide notes with window settings, Vim Escape behavior, math snippets, and note formatting.

### Fixed

- Return to Vim Normal mode when hiding the window from Insert mode.
- Hide the inactive Vim cursor so its outline does not linger when the window reopens.
- Recover interrupted note saves without blocking the editor. If the on-disk data conflicts with the pending save, keep both and show where the recovery record was preserved.
- Keep feature block contents out of Markdown headings when a dash is typed immediately below the block.
- Preserve existing tabs when changing checklist indentation.

The DMG requires Apple Silicon and macOS 13 or later. The app is ad hoc signed and has no Apple notarization. The release includes `SHA256SUMS.txt` for verification.

## [0.2.1] - 2026-11-19

### Fixed

- Recover interrupted saves and retry without treating the app's own writes as external edits.
- Allow typing in empty feature blocks, preserve literal Markdown task markers inside code, and handle tabs consistently when indenting checklists.
- Use the right comment markers in more code languages and exclude list numbering from sum and average calculations.

### Changed

- Avoid repeated editor work and reduce the bundled editor size by about 47%.

The DMG requires Apple Silicon and macOS 13 or later. It is ad hoc signed and was not notarized. The release includes `SHA256SUMS.txt` for verification.

## [0.2.0] - 2026-11-19

### Math blocks

- Color expressions from the code theme and insert functions, units, and currency codes with `@fn`, `@unit`, and `@cur`. Currency suggestions display exchange rates.
- Recognize bare `min` as minutes, add `mph` and `nmi`, and accept variable names in any script.
- Keep blocks within a whole-note `math`, `sum`, `avg`, or `count` note independent of the surrounding calculation.

### Snippets

- Insert dates, times, UUIDs, IP addresses, and machine values with `@`. Each trigger can offer multiple formats.
- Create snippets in Settings with placeholders such as `{date}`. Use `{cursor}` or `{cursor:name}` to mark highlighted caret stops. Move between them with Tab or Shift-Tab and exit with Esc.

### Notes, window, and help

- Jump to the first or last note with `⌘⇧[` or `⌘⇧]`, or use the command palette. New notes appear at the end, and the footer shows the creation time.
- Remember the window size and open on the current Space of the display under the pointer. Keep 12 backup versions per note by default.
- Replace offline help with a searchable page that includes a calculation guide.

The DMG requires Apple Silicon and macOS 13 or later. It is ad hoc signed and was not notarized. The release includes `SHA256SUMS.txt` for verification.

## [0.1.3] - 2026-11-17

- Ship an Apple Silicon DMG for macOS 13 or later. On first launch, Inkflit migrates settings from the previous bundle ID.
- The build is ad hoc signed and was not notarized. The release includes `SHA256SUMS.txt` for verification.

## [0.1.2] - 2026-11-17

- Historical build with the previous bundle ID. Its installer was retired in favor of [0.1.3], which includes settings migration.

[Unreleased]: https://github.com/dofy/Inkflit/compare/v0.11.0...main
[0.11.0]: https://github.com/dofy/Inkflit/releases/tag/v0.11.0
[0.8.0]: https://github.com/dofy/Inkflit/releases/tag/v0.8.0
[0.7.0]: https://github.com/dofy/Inkflit/releases/tag/v0.7.0
[0.6.3]: https://github.com/dofy/Inkflit/releases/tag/v0.6.3
[0.2.2]: https://github.com/dofy/Inkflit/releases/tag/v0.2.2
[0.2.1]: https://github.com/dofy/Inkflit/releases/tag/v0.2.1
[0.2.0]: https://github.com/dofy/Inkflit/releases/tag/v0.2.0
[0.1.3]: https://github.com/dofy/Inkflit/releases/tag/v0.1.3
[0.1.2]: https://github.com/dofy/Inkflit/releases/tag/v0.1.2
