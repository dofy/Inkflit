<p align="center"><img src="Design/inkflit-icon.png" alt="Inkflit icon" width="120" /></p>

<h1 align="center">Inkflit</h1>

<p align="center"><strong>A little space for the thoughts worth keeping.</strong><br />Markdown · Vim · Local-first · macOS</p>

<p align="center">English · <a href="README.zh-Hans.md">简体中文</a> · <a href="README.zh-Hant.md">繁體中文</a> · <a href="README.ja.md">日本語</a><br />
<a href="https://inkflit.phpz.org/">Website</a> · <a href="https://github.com/dofy/Inkflit">GitHub</a> · <a href="https://github.com/dofy/Inkflit/issues">Issues</a></p>

<p align="center">
  <img src="https://img.shields.io/badge/Mac-Apple%20Silicon-536b83?style=flat-square" alt="Mac: Apple Silicon" />
  <img src="https://img.shields.io/badge/macOS-13%2B-3e586c?style=flat-square" alt="macOS 13 or later" />
  <img src="https://img.shields.io/badge/notes-local--first-69816b?style=flat-square" alt="Local-first notes" />
  <img src="https://img.shields.io/badge/editor-Markdown%20%2B%20Vim-9c6f50?style=flat-square" alt="Markdown and Vim editor" />
  <img src="https://img.shields.io/badge/languages-4-6d6984?style=flat-square" alt="Four interface languages" />
</p>

A local-first floating note app for macOS, with Markdown, Vim editing, code highlighting, feature blocks and automatic saving.

<p align="center"><img src="docs/images/editor.png" alt="A bookshop checklist and JavaScript in GitHub Light Default" width="480" /></p>

<p align="center"><img src="docs/images/settings.png" alt="Appearance settings with twelve color themes and Rosé Pine Dawn selected" width="560" /></p>

Use the Settings sidebar to browse categories and the arrows to go back or forward. When Esc would hide the note while Settings is open, Settings comes to the front on the note’s display.

On first launch, Inkflit creates one welcome note in your system language. Settings → About → Restore Guide Notes adds all seven guides before your existing notes and opens the welcome note, using the current app language.

The Mac release is built for Apple Silicon. Run `./scripts/package-release.sh` to create an unsigned-for-distribution DMG; the app is ad hoc signed and not notarized.

## Build and run

Requires macOS 13 or later, Xcode Command Line Tools, Node.js and npm.

```sh
npm ci
npm run build
open build/Inkflit.app
```

`npm run test:storage` checks storage recovery; `npm run test:recovery` verifies the recovery notice and restart in an isolated native app.

Install a local build with `./scripts/install.sh` (defaults to `~/Applications/Inkflit.app`), or pass a different absolute `.app` path. The installer refuses to overwrite an existing app.

After `npx playwright-core install chromium-headless-shell`, run `npm test` for Node and browser checks or `npm run test:headless` for Chromium alone. See [test setup and coverage](docs/native-assertions.md).

Run `npm run test:node` for editor tests and `npm run test:native` for isolated native-window, code editing and Vim undo/redo tests. Builds use an ad hoc signature by default; set `INKFLIT_CODESIGN_IDENTITY` to use an Apple Development certificate. The app is not notarized.

Inkflit lives in the menu bar. Press `Control + Option + Space` to open it. The keycaps at the bottom right show your current global shortcut. With the window unpinned, the same shortcut or switching apps hides it. Drag the top strip or empty middle of the toolbar to move the window. The default window is portrait 2:3 and can be resized freely. Open Settings from the menu bar or with `⌘,` to configure the shortcut, launch at login, note location, editor font and indentation. Choose a theme in Settings → Appearance or press ⌘⇧P and select Color theme. You can also search for a theme by name. Use ↑ and ↓ or hover over a theme to preview it on the note and its syntax highlighting. Press Return or click to save, or press Esc to cancel the preview. Language follows the system by default; English, Simplified Chinese, Traditional Chinese and Japanese can be selected in Settings. Offline help is available there.

GitHub Light Default is the default.

- **Light**　GitHub Light Default · Rosé Pine Dawn · Ayu Light · Everforest Light · Catppuccin Latte
- **Dark**　GitHub Dark Default · Gruvbox Dark · One Dark Pro · Everforest Dark · Dracula · Monokai · Night Owl

Command-click an underlined URL in a note to open it. In Vim Normal mode, `j` and `k` preserve the screen column across lines with different character widths.

Automatic update checks are enabled by default. Go to **Settings → General** to turn them off or select **Check Now…**. Inkflit installs updates after you confirm. You can also run **Check for Updates** from the command palette.

When summoned, the window appears on the display containing the pointer. Inkflit remembers the window's position as a percentage of the available travel range (the display's usable size minus the window size), including after restart. The window size is remembered too. To restore the default size, use **Settings → Appearance → Window size → Reset**. Opening Settings keeps the note visible for a live preview.

Use the toolbar pin, `⌘⇧T`, or the command palette to cycle through Normal, Keep Open, and Always on Top. Both pin modes keep the window open when you press `Esc` or switch apps. Always on Top also floats above other windows. Press `⌘W` to close it.

Choose the editor font and size in **Settings → Appearance**.

Page turns slide horizontally. Each note keeps its cursor and scroll position while Inkflit is running. Small arrows at the edges indicate content above or below the visible area.

## Keyboard shortcuts

Click the page counter or press `⌘⇧F` to browse from the current note. Drag a row to reorder it, or use the arrows below the list to move the current note. Clear the search field to enable sorting again.

Use **…** for help or deletion. Holding `⌘D` deletes one note. Release and press again to delete another. Click a save error in the footer for details.

In Settings → Appearance, you can use the system font for prose while keeping the editor font for code, dim the bars while typing or show attachment names. All three options start off.

Use `⌘B`, `⌘I` and `⌘⇧X` for bold, italic and strikethrough. Use `⌘⇧7` and `⌘⇧8` for numbered and bulleted lists. In the command palette, choose a heading level or toggle a blockquote.

Open the command palette with `⌘⇧P` and search for `new note` or `move note`. Moving a note keeps it open, and Inkflit remembers the order and selected note after a restart.

| Shortcut | Action |
| --- | --- |
| `⌘N` | New note at end |
| `⌘⇧N` | New note at beginning |
| `⌘⌥[` / `⌘⌥]` | Move the current note one place earlier / later |
| `⌘[` / `⌘]` | Previous / next note |
| `⌘⇧[` / `⌘⇧]` | First / last note |
| `⌘1`–`⌘9` | Jump to note 1–9 |
| `⌘D` | Delete the current note; restore the latest deletion with `⌘U` within 12 seconds or use Trash in Settings |
| `⌘⇧D` | Delete the current feature block; this can be undone |
| `⌘K` | Change the current block type |
| `⌘⇧L` | Choose a code block language |
| `⌘O` / `⌘⇧O` | Insert an editable line below / above the current text line or feature block |
| `⌘/` | Toggle comments on the current or selected lines |
| `⌘+` / `⌘-` | Increase or decrease the editor font size by 1 pt. Both actions are also available in the command palette. |
| `⌘↩` | Toggle the current checklist item or Markdown task |
| `⌘⇧F` | Search all current notes |
| `⌘⇧P` | Open the command palette to search note actions and settings |
| `⌘⇧B` | Open the text script palette |
| `⌘⇧R` | Run the last script again |
| `⌘W` | Close the note window |
| `Esc` | Return to Vim Normal mode. In Normal mode with the window unpinned, press twice by default. Turn off **Double Esc to hide** in Settings → Edit to hide with one press. |

Vim mode is enabled by default. Turn it off in Settings → Edit to type directly; `Esc` then hides an unpinned window and `⌘Z` / `⌘⇧Z` undo and redo.

**Sync Vim clipboard with macOS** in Settings → Edit is off by default. When enabled, `yy` and `dd` copy text to the system clipboard, and `p` and `P` paste the latest text, including text copied in other apps. Use `"+yy`, `"+dd`, or `"+p` for one-time clipboard access with sync off.

Vim is provided by CodeMirror and `@replit/codemirror-vim`; it is not Neovim and does not load vimrc. Undo history is retained per note while the app runs, but not after exit. Normal mode temporarily switches to an ASCII input source and restores the previous input method in insert mode or when the window loses focus. An active IME candidate is cancelled before Esc leaves insert mode.

The command palette accepts command names and keywords. Commands you have used are ordered by last use, most recent first. Use ↑ / ↓ to select, Return to run, and Esc to close. It includes note actions and settings for Vim, indentation, and language. Copy, delete and Esc notices appear at the bottom right with a subtle tint from the current theme. Each deletion has a 12-second undo window. Press `⌘U` to restore the most recently deleted note or click Undo on a specific notice.

Search `format note` to format supported code blocks, math expressions, and env entries in the current note. Env entries use `KEY=value`. Find all searchable commands under **Settings → About → Open help → Command keywords**.

Choose **Encrypt Note** in the command palette (⌘⇧P) and confirm a password to protect the text, imported attachments and saved versions in this storage folder. Enter the password on the locked page to edit. Unlocked notes stay open as you turn pages. Hiding the note window or moving focus to another window locks all of them, even when the note window is pinned. Click the open padlock beside the page counter to lock just the current note. **Remove Note Encryption** asks for the password before returning the note and attachments to ordinary storage. The password cannot be reset.

## Feature blocks

In Vim insert mode, or with Vim turned off, type `/` on an empty line to choose a block. Use arrow keys and Return or click an item. A note may contain multiple independent blocks; use the block header or `⌘K` to change its type, convert it to plain text or delete it. These actions can be undone. Return on the last line adds a line inside the block. Press `⌘O` to add a line below the block.

- **list:** Check items by clicking or typing `/x` at the end of a line; checked items are saved as Markdown `[x]`. Use `Tab` / `Shift-Tab` to indent / outdent by two spaces. The first item stays at the root, an item can be at most one level deeper than its predecessor, and children move with their parent.
- **math:** End an expression with `=` to calculate. Supports arithmetic, percentages, functions, units and per-block variables such as `price: 80`. Variable definitions and subsequent references in expressions are highlighted. Currency conversions use uppercase codes, e.g. `10 USD to CNY =`.
  - Each part of an expression is colored with the code theme.
  - Variable names may use any script, such as `単価: 80`.
  - `min` alone means minutes; `mph` and `nmi` are available.
  - Type `@fn`, `@unit` or `@cur` to insert a function, unit or currency code.
- **sum / avg / count:** Extract and sum or average numbers without evaluating expressions or converting units (for example, `2+3=` counts two numbers); count nonempty items, words and characters. Lines beginning `//` are excluded.
- **env** — Write `KEY: value` or `KEY = value`. Click the asterisks to reveal a value. URLs and database connections highlight the scheme, username, password, host, port, path and query parameters. Paths, numbers, booleans, JSON and variable references follow their own syntax. Opaque credentials distinguish uppercase letters, lowercase letters, digits and symbols. In Vim, Insert shows the current row’s value. In Normal mode, hidden values are protected. Use `dd` to delete a line or `J` to join it with the next line. The joined value stays hidden. Press `u` to undo. Copy the key, value or original line using its buttons. Copy Value removes one matching pair of outer quotes and preserves the text inside verbatim. With no selection, `⌘C` copies all entries. Unencrypted notes store the values as plain text.
- **code:** Select a language for highlighting. Indent with 2 spaces, 4 spaces or tabs. Brackets and quotes are paired, Return auto-indents, Tab indents and Shift-Tab outdents. `⌘C` copies the block content when nothing is selected. Use `⌘⇧L` to search languages by name or alias. Select Markdown to highlight headings, lists, emphasis, links and inline code.

Blocks use Inkflit text markers such as `:::inkflit math` and `:::end` in the note, rather than code fences. Legacy blocks remain readable. A note whose first line is a block keyword (`list`, `math`, `sum`, `avg`, `count`, `env`, or `code` with an optional language such as `code js`) sets the note’s default mode. Format Note and MCP format each closed block by its type, including code, math, and env blocks inside env notes. A whole-note code mode treats everything as code. Exchange rates come from [Frankfurter](https://frankfurter.dev/); requests fetch public rates and do not upload notes. Unavailable rates are not invented.


## Text scripts and multiple selections

Select text and press `⌘⇧B` to choose from 27 built-in scripts. Try formatting JSON, removing duplicate lines or converting a CSV table to JSON. With no text selected, the script runs once on the whole note.

Command-click to add cursors or Option-drag to select a column. Type at every cursor or run a script on each selection. Undo the changes together with `⌘Z` or `u` in Vim Normal mode.

Manage scripts in **Settings → Snippets & Scripts → Text Scripts**. Create a Boop API v1 script in the `scripts/` folder inside your notes directory. Only run scripts you trust. Even with a selection, a script can read the entire note through `state.fullText`.

## Snippets

Type `@` and a word to insert a value. Return inserts the first format; ↑ / ↓ pick another.

- **Built-in words:** `@date`, `@time`, `@now`, `@year`, `@month`, `@day`, `@week`, `@timestamp`, `@uuid`, `@ip`, `@mac`, `@host`.
- **In math blocks:** `@fn` (functions), `@unit` (units), `@cur` (currency codes with today's rate) and `@const` (mathematical and scientific constants). Use `@pi` or `@speedoflight` to find a constant directly.
- **Your own:** add them in Settings → Snippets & Scripts → Snippets (@). Rows sharing a trigger form a group. They are saved in `snippets.json` in the notes folder.
- **Availability** can be changed for groups and individual snippets in **Settings → Snippets & Scripts → Snippets (@) → Snippet availability**.
- **Placeholders:** `{date}`, `{date#2}`, an alias such as `{ipv4}`, and `{{` for a literal brace.
- **Caret stops:** `{cursor}` and `{cursor:name}`. Tab / Shift-Tab move between stops and Esc ends them; the stop being filled is highlighted.

Snippets do not appear inside code or right after a letter. The public IP is fetched from ipify only when it is shown or inserted.

## Notes and storage

Notes are stored as individual UTF-8 Markdown files in `~/Documents/Inkflit/notes/`, with an `index.json` for ordering and selection. Feature blocks use Inkflit markers. In Settings, select another folder, configure per-note backup retention (off, a count, or unlimited), restore a backup or deleted note, and rebuild a damaged index from note files. A previous version is saved at most once per note every five minutes while editing. Changing retention does not immediately delete existing versions; the limit is applied when a new version is created. Deleted notes with text or attachments remain in `trash/`; restoring creates a new note and keeps the original. Changing folders copies the complete store and keeps the original. Inkflit does not provide cloud sync; regularly back up the whole store separately. Continuous edits are saved after 0.5 seconds of inactivity, normally at least every 2 seconds while typing. Switching notes, hiding the window, changing storage location or quitting flushes pending changes immediately. Inkflit stays open if it cannot save your edits or a recovery copy. An unexpected crash can lose unsaved recent edits.

Reopen the window to load external changes. Inkflit can combine edits to different notes. If edits still conflict, the local draft stays in the editor. Quitting saves the draft in `inkflit-save-conflict-*.json` and leaves the files on disk intact. The next launch shows the recovery file location.

If saving fails during an index rebuild, Inkflit keeps a separate copy of the local draft in `inkflit-save-conflict-*.json` in the notes folder. The editor reloads the Markdown files from disk. Keep the recovery copy until you have checked both versions.

An encrypted note stores ciphertext in its `.md` file. To move it to another Mac with its attachments and history, copy the whole storage folder and unlock the note with its original password.

In Settings → Data or the command palette, search and preview deleted notes and previous versions before restoring a copy. Blank notes without attachments stay out of Trash and can still be recovered with `⌘U` within 12 seconds.

Markdown checkboxes (`[ ]`, `[x]`, `- [ ]`) are clickable in the editor; their source remains Markdown. `//` at the start of a line comments that line. Language-labelled Markdown code fences are highlighted.

## Images and attachments

Paste a copied image with `⌘V`, or drag image files into the editor and drop them at the insertion marker. Type `@` and select **Add Attachments…** (`@attach`) to choose images or any regular file. The editor shows each attachment as a single icon. Vim moves across it as one character, and the note keeps the original Markdown reference. The toolbar paperclip or `⌘⇧A` lists the current note’s attachments by filename. Press `⌘⌥A` to add files and `⌘⇧↩` to open the attachment at the cursor. New files are saved in `attachments/<note-key>/` alongside `notes/`. Deleting a note moves its attachment folder into Inkflit’s Trash with the note. Undo and Settings restores bring the attachments back. Hover over an image icon for a thumbnail. Click it for a full-screen preview on a solid background. Use `+` and `−` to zoom, drag to pan, and press `0` to fit the whole image or `Esc` to return. Other files are revealed in Finder.

## Search and automation

Use the search button, `⌘⇧F` or the menu bar's **Search Notes** item to search current notes. Use the arrow keys and Return to open a result; Esc closes the search. Backups and Trash are excluded.

Open **Settings → MCP** to see the available tools and copy the stdio connection configuration for your installation. For example, if Inkflit is in Applications, run this for Codex:

```sh
codex mcp add inkflit -- /Applications/Inkflit.app/Contents/MacOS/Inkflit --mcp
```

Restart the MCP client after configuring it. The tools are `list_notes`, `search_notes`, `get_note`, `get_current_note`, `analyze_note`, `preview_note_format`, `apply_note_format`, `create_note`, `append_note`, `replace_note` and `delete_note`. Supply either `index` (1-based, matching the displayed note number) or the stable `id`; indices change when notes are added or deleted. For `append_note` and `replace_note`, omitting both creates a note. Append adds a separating newline when needed. Deletions go to Trash. Requests use the running app's save and backup pipeline; the server starts Inkflit if necessary.

`list_notes` accepts `limit` (1–100), `cursor`, and `include_content`. Call with `{"limit":20,"include_content":false}` for metadata and short first-line summaries, then pass back `next_cursor` with the same options until it is `null`. With no options, the tool still returns every note with its full text.

`get_current_note` returns the selected note. `analyze_note` accepts `id` or `index` and returns structured math, checklist, sum, average, and count results. Currency calculations use the app’s cached rates.

`preview_note_format` takes a note `id` and returns a unified `diff` and `preview_id` if there are changes. After reviewing the diff, call `apply_note_format` with the same `id` and `preview_id`. Apply uses the previewed edits and rejects the request if the text has changed. The diff masks env values and shows the updated separators.

Other MCP clients can use `{"mcpServers":{"inkflit":{"command":"/Applications/Inkflit.app/Contents/MacOS/Inkflit","args":["--mcp"]}}}`. Each write accepts at most 1,000,000 UTF-16 code units of content.

For `create_note`, optionally set `position` to `"first"`, `"last"`, or a 1-based insertion position up to the note count plus one. The default is `"last"`. For example, `{"content":"My note","position":"first"}` puts a new note at the beginning. URL creation also accepts `position=last` or a numeric position.

For Claude Code, run `claude mcp add --transport stdio --scope user inkflit -- /Applications/Inkflit.app/Contents/MacOS/Inkflit --mcp`. In Namo, select Settings → Connections → Add local MCP, enter the same executable and `["--mcp"]` as arguments, then test. Both apps must run as the same user on the same Mac; admitted Namo users can call these tools.

Inkflit also registers `inkflit://note/<action>`, where action is `list`, `get`, `search`, `create`, `append`, `replace` or `delete`. Use percent-encoded query parameters `index` or `id`, `content`, and `query` as applicable. Examples:

```sh
open 'inkflit://note/append?index=2&content=Remember%20milk'
open 'inkflit://note/search?query=milk'
open 'inkflit://note/get?index=1'
```

Without a target, append and replace create a note; get and delete require a target. Without a callback, get opens the note and list/search open the search view. Optional `x-success` and `x-error` parameters accept percent-encoded custom-scheme callback URLs; the callback receives a `result` query parameter containing JSON. HTTP, HTTPS, file and Inkflit callbacks are rejected. Callback JSON is limited to 48 KB. Scheme writes and deletions execute immediately, so only open trusted links.

To open without a callback, use `inkflit://note/open?id=…` (or `?index=2`). `inkflit://settings/appearance` and `inkflit://settings/snippets` open the corresponding settings tabs.
