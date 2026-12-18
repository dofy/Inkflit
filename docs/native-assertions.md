# Native test isolation coverage

[Per-site migration table](native-assertions.tsv) against [0a257089](https://github.com/dofy/Inkflit/commit/0a25708913652d47810737614e108393c82de5a7).

Each source ID uses the baseline path, line and column (one-based). The target is the new line and column in that same file unless it includes a destination path. Moved launcher rows point to the binding `timeout` or `check=True` argument in the fixture plan, or to the specific postcondition. The `check` column describes the original site. A row represents one static check site. The inventory includes assertion calls, failure branches, timeouts, embedded script checks and test helper predicates. A loop or a shared helper can execute many times. Multiple predicates in one assertion stay together.

## Choosing a test

Run from the repository root with the project's locked Node dependencies available. For a page change, start with L1 and L3. Run the ledger checker whenever moving or editing a mapped site. No command at L1 or L3 starts Inkflit. Get separate approval for every native or interactive run.

| Layer | Entry | Evidence |
| --- | --- | --- |
| L1 | `npm run test:node` | Node unit tests, including dispatcher tests with inert wrappers |
| L2 | `npm run test:storage`, `npm run test:script-settings`, `bash scripts/test-script-engine.sh` | Platform CLI checks for storage, scripts and the engine |
| L3 | `npm run test:headless` | Actual browser bundle, DOM, CodeMirror, CSS and page-local input |
| L4 | `npm run test:native` or a single approved entry below | Guarded hidden AppKit and WKWebView integration, private stores and real exits |
| L5 | `npm run test:native:interactive -- <case>` | One explicitly approved case requiring the desktop |

Use Node 20 or newer. Install the locked dependencies and matching Chromium headless shell once per machine, and repeat the browser step when the Playwright version changes.

```sh
npm ci
npx playwright-core install chromium-headless-shell
npm test
```

`npm test` runs L1 and then L3. Both must pass. Missing tools fail the command. The runner never downloads browsers or falls back to a visible window. It bundles the real editor with the release web flags in memory, serves an allowlist of project assets through intercepted requests, and isolates storage with a new browser context per case.

## Migration ledger

| Baseline group | L1 Node | L2 Swift CLI | L3 Chromium | L4 isolated | L5 interactive | Total |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Node test files | 855 | | | | | 855 |
| Storage and script engine | | 195 | | | | 195 |
| Editor, commands, settings and window tests | | | 158 | 572 | 82 | 812 |
| Attachment and preview tests | | | | 206 | 4 | 210 |
| Consistency tests | | | | 37 | | 37 |
| Text script tests | | | | 90 | 1 | 91 |
| Settings, snippets and MCP helper predicates | | | | 36 | | 36 |
| Shell launchers and their embedded checks | | | 4 | 117 | 6 | 127 |
| **Total** | **855** | **195** | **162** | **1058** | **93** | **2363** |

Run `python3 scripts/check-native-assertions.py` from a checkout containing the baseline to print counts by scenario, detect duplicate targets and compare the regenerated map with the table. It matches baseline check patterns and unchanged source lines, with explicit mappings for split conditions. Review multi-line conditions and any new assertion idioms manually before using `--write`. The map records migration decisions. A match alone cannot establish runtime coverage.

## Browser checks and boundaries

`move-chromium` assigns 158 original editor sites to literal baseline line numbers in [the browser cases](../tests/headless). The browser records each ID only after the check or group succeeds. The runner rejects missing or unexpected IDs across all browser contexts. Four more rows bind the 15-second limits and required successful completions of the typography and comment cases to their awaited runner calls. Keep ID arguments literal and unique. A new regression check with no baseline counterpart uses `ok`. Run both the ledger checker and L3 when changing these cases.

| Case | L3 checks | Retained native boundary |
| --- | --- | --- |
| Selection visibility | Replay the attachment test’s selection probe on body, comment and code lines across all themes, with and without editor focus and with frame callbacks suspended | WKWebView snapshots comparing selected, adjacent and reference pixels |
| Typography, comments, cursor and tasks | Headings, grouped comments, cursor and Vim search colors, completed task markers | Vim edits, window hide/reopen, focus and input source |
| Environment entries | Masking, value colors, icon labels, editing and revisiting a page | Private pasteboard contents, hiding and recovery previews |
| Picker, toolbar and themes | Reorder and filter, palette alignment, preview and cancellation, save error, progress marker and narrow toolbar | Native command history, preferences, under-page background and window hit testing |
| Reading | Markdown contrast, code colors, navigation, slides and edge feedback, scroll cues and restoration through deletion | Scroll cue changes after actual window resize |

The selection case uses the background editor bundle on a disposable Chromium page. It models a non-key document separately from editor focus. CodeMirror updates the active line during dispatch but queues the selection layer for measurement. Reading `coordsAtPos` flushes that work even if the host withholds animation frames. This extra regression check leaves the native assertions in L4.

The motion matrix covers normal and reduced motion. The toolbar widths are 300, 340, 341, 420, 421 and 680 CSS pixels, with a 280-pixel height at the narrowest widths. Reading tests sample the active slide pair at known progress points. Scroll checks synchronize on editor measurements and visible cues. Chromium can differ from WKWebView in text metrics, scrolling, cursor painting and animation timing. This suite does not establish WebKit rendering parity. Neither browser input nor the synthetic events in `tests/native-input.js` prove real keyboard delivery or input method behavior. They can verify page focus, command handling and edit results. A change to macOS event delivery, persistence or the bridge still needs the corresponding authorized integration test.

Compared with [the phase 1 merge](https://github.com/dofy/Inkflit/commit/c77db4d89c9476d5b616a21fae0e0fdf3d80497d), the default native plan drops two page-only scenes (33 to 31, removing two 15-second deadlines). Its four real process exits remain necessary. The moved cases now cost zero Inkflit launches. Three local L3 runs on Chromium 161.0.8219.4 took 6.377, 3.807 and 3.754 seconds from bundling through the coverage check. No matching native timing was collected. Removing a deadline does not establish a wall-clock speedup.

The card checks cover marker protection, first input in an empty block, Vim navigation, undo, multiple selections, live totals and masked environment entries. A page-local bridge captures copy requests. No system clipboard is involved. The theme matrix also checks toolbar bounds, text contrast and reduced motion.

Calculation checks use a fixed exchange-rate response and an in-memory copy event. They compare displayed results after edits and mode changes, check that the caret stays next to the equals sign, and exercise wrapping at 300×280 with a 32px editor font. The twelve-theme checks include dates and results on both regular and active lines. Native input, WebKit layout and live rates are outside this test.

### Large note scrolling

The headless suite reports the combined time for 32 scroll and layout measurements through a 3,840-line note and the peak number of mounted lines. The test checks that each stop reaches a rendered viewport, the DOM stays bounded and the round trip preserves the note. Compare repeated runs on the same machine and browser, alternating revisions after a warm-up. The measurement excludes paint, OS input and native scrolling. It has no absolute timing threshold.

## Decisions

- `keep-node` and `keep-cli` retain the existing logic tests. `keep-isolated` retains native checks against temporary stores, private pasteboards, real editor state and app-local UI handlers. Background-only checks are additions and have no baseline ID.
- `move-placement`, `move-settings-focus`, `move-vim-focus` and `move-appkit-key` require a real display, key window or AppKit key delivery. The last is a shared helper used by interactive cases. Background tests check the actual focused DOM element and editor state.
- `move-toolbar` covers the shared launcher for `regions`, `real` and `cursor`. These cases exercise window hit testing, desktop dragging and cursor tracking. `move-attachments` and `move-protection` cover sheets, keyboard focus and real window transitions. Isolated tests retain selection, cancellation, lock and data checks.
- `move-shortcut` requires global registration and the history entries created by those commands. L4 checks ordering and restart for the other six commands. L5 retains all eight. `move-system-quit` retains the external termination request. L4 still checks actual termination, merging and disk contents.
- `move-backdrop` and `move-scripts-capture` cover optional visual captures. The separate `settings-capture` case also requires screen capture access and has no independent baseline assertion. The isolated text script test still checks click handling, denied notification fallback, private diagnostics, sealed writeback, relock, deletion and store changes. Its launcher also checks the exit status and the final note after cancellation.

The dispatcher normalizes its invocation path before sourcing a wrapper. It does not depend on the depth of the Bash source stack. Missing, unknown or multiple selectors exit with status 2. Each interactive run requires an explicit case via `npm run test:native:interactive -- <case>`. No background entry point invokes this command on failure.

## Launch inventory

These are code-path counts against [the #11 merge](https://github.com/dofy/Inkflit/commit/c01b562576f23501ed1c58119b4620f5cd9a7129). Count NSApplication processes on success. Compiler invocations, observers, shell or Python drivers, WebKit helpers and CLI-only `--script-runner` and `--mcp` services are excluded. The plans retain the individual timeouts below in seconds. A failure stops the queue immediately.

| Hidden entry | Before | After | Scenes in each successive process |
| --- | ---: | ---: | --- |
| `npm run test:native` | 25 | 4 | Editor A and B below, then recovery A and B under the same guard. Previously recovery required a second command. |
| Equivalent editor plus recovery coverage | 33 | 4 | 25 editor launches become two. Eight recovery launches become two. Do not count the standalone recovery alias twice. |
| `npm run test:recovery` | 8 | 2 | Recovery A runs journal first launch (15), reopen (20) and overlapping Cmd-Q (20). Recovery B checks the conflict notice after restart (15), journal second launch (15), rebuild (20), palettes (20) and hidden quit-merge (10 for readiness, 20 for exit). |
| `test-native.sh --attachments` | 1 | 1 | Attachments including Vim clipboard (25) |
| `test-native.sh --vim-clipboard` | 1 | 1 | Only Vim clipboard (25) |
| `test-native.sh --focus-probe` | 1 | 1 | Three local DOM input cycles (15) |
| `test-native.sh --text-scripts` | 1 | 1 | Text scripts through real quit and cancellation readback (50) |
| `test-command-palette.sh` | 6 | 3 | History → history restart and note ordering through quit → order restart and both protection sizes (25 each). History must be checked before the ordering commands can change it. |
| `test-command-palette.sh --protection` | 2 | 1 | Default and compact protection stores (25 each) |
| `test-settings-appearance.sh` | 4 | 3 | Legacy defaults and theme → theme restart and fresh line-number preferences → line-number restart (20 each). Each independent preference chain reads its own real persisted domain on startup. |
| `test-automation.sh` | 3 | 2 | Live local MCP bridge and externally stopped editor → light English and dark Traditional Chinese search and URL handling (20 each). The bridge retains its own socket, readiness checks, clients and shutdown deadline. |
| `test-vim-toggle.sh` | 2 | 2 | Set preferences → reopen with Vim disabled (25 each) |
| `test-block-calculation.sh` | 1 | 1 | Calculation and highlighting (20) |
| `test-cursor-native.sh` | 1 | 1 | Native cursor focus, hiding and reopening (15) |
| `test-delete-notices.sh` | 1 | 1 | Deletion notices (30) |
| `test-snippets.sh` | 1 | 1 | Snippet controls and editor expansion (30) |
| `test-vim-boundaries.sh` | 1 | 1 | Vim boundaries and links (25) |
| `settings-proof.py --run-once` | 1 | 1 | Nine private content views (30 seconds total). Five script and snippet views plus the full Appearance grid after Right and Space in light and dark mode. The non-key panel may omit the focus ring, so the proof checks the first responder and accessible selection. Requires separate approval. Never in the default suite or a fallback. |
| `test-guard.sh`, `test-script-engine.sh`, `test-storage.sh`, `test-script-settings.sh` | 0 | 0 | CLI programs. The observer in the guard check is compiled only. |

Editor A runs attachments (25), spaces2, spaces4 and tabs (30 each), typography Vim (35), file storage (20), comment Vim and grouped Vim (15 each), block boundaries and plain text (20 each), continuous autosave (25), five locale initializations (15 each), guide regeneration (30), collision (15), native window scroll cues (20), checklist prefix (30) and text scripts (50). Editor B reopens the original English guide with a Japanese system language (15), then tests autosave including a rejected quit and a successful quit (25). Continuous autosave is checked immediately and again after A exits.

**Four successful exits remain.** Each tests a different final state of the sole application delegate. The script runner must still be pending on quit. Autosave must flush the last keystroke. Cmd-Q must preserve a conflicting draft and leave a notice for a new process. The hidden merge case must wait for a quit request and combine independent edits. Each requires independent post-exit disk checks. Combining these into one or two launches would replace at least two real quits with simulated termination or let later scenes change the state being verified.

All `test-*.sh` entries live under `scripts/`. L5 still requires one approved `test:native:interactive` case. There is no aggregate interactive command.

| Interactive selector | Before | After | Entry and scope |
| --- | ---: | ---: | --- |
| `placement` | 4 | 4 | window-placement, initial, restart, legacy and v2 |
| `regions`, `real`, `cursor` | 1 each | 1 each | toolbar-drag, one named mode |
| `shortcut` | 2 | 2 | command-palette, history and restart |
| `protection` | 2 | 2 | command-palette, both window sizes |
| `attachments`, `backdrop` | 1 each | 1 each | native, attachment driver or backdrop |
| `vim-focus` | 2 | 2 | vim-toggle, both launches |
| `settings-capture` | 1 | 1 | snippets, explicit capture |
| `scripts-capture` | 1 | 1 | native, text scripts with capture |
| `settings-focus` | 4 | 4 | settings-appearance, both preference pairs |
| `system-quit` | 1 | 1 | recovery, one external termination request |

## Hidden host lifecycle

If a failure occurs only in a batch, check process-wide state first, including application appearance, localization caches and notification observers left by earlier scenes.

The L4 compiler uses private copies of the panel declarations, the entry point and the scene environment bindings. The application sources, normal build, interactive host and independent proof retain their separate build paths. A titled NSWindow can be moved back onto a display by AppKit **during ordering**, even if positioning succeeded. Only borderless, nonactivating `BackgroundPanel` instances are ordered. First suppress mouse input, animation and opacity, then position offscreen before ordering below other windows. Check after positioning, after ordering and after layout. All visible panels must remain offscreen at zero alpha. No panel can become key or main. Activation or a key/main notification fails the run. The independent proof keeps its original titled settings source unordered and checks that only its transferred content host is visible.

`native_scenarios.py` seeds distinct stores and supplies complete scene flags. `native_batch.py` keeps the process handle and enforces the deadline independently of AppKit. A normal completion requires a cleanup acknowledgement. A terminating scene requires both a matching will-terminate signal and a clean process exit. Missing, stale or mismatched signals fail even if a process returns zero. Only the specified restart pairs retain their store or defaults. The first settings scene also retains its preloaded legacy preferences.

Each scene creates a new delegate, menu, windows and nonpersistent editor page. Teardown disconnects message handlers and navigation, stops automation, script jobs and library watchers, closes panels, releases private pasteboards and removes observers. The driver requires release of the old delegate, save coordinator and page before acknowledging a scene. Pending writer work must drain and weak retry callbacks lose their owner. Every drain poll reports three release flags against one four-second monotonic deadline inside the unchanged scene deadline. Expiry fails the scene without sending `S`. The isolated bundle's defaults and backup throttle are reset between unrelated scenes. When adding a scene, audit process-wide state such as `NativeCodeEditingTest.running`, `NoteFiles.lastBackup`, `NoteFiles.onRecoveryConflict` and any static caches or callbacks that might survive a delegate change.

For hidden protection tests, stderr traces startup, allowlisted protection stages, teardown and the next request. Each size retains its own 25-second ceiling. After checking both slides at 40% progress, the fixture finishes only that pair and calls the original completion handler if the hidden page has yet to dispatch it. The handler must cancel both effects and remove the outgoing page. The interactive case still waits for a real frame.

### Diagnosing a scene that does not retire

The delegate owns its save coordinator and web view. One retained delegate can explain all three release flags staying false. The batch now detaches the editor driver from its delegate, clears both static slots, leaves the teardown stack and drains its autorelease pool before polling. An outstanding editor driver also blocks `S`, even if all three objects have gone away. No scene retries in a separate process after a failure.

On timeout, `Native candidate <role> alive=<bool>` reports each observed role once. Multiple objects in a role count as alive if any survive. Unobserved roles are omitted. Callback markers live with their closures. The probes hold only weak references and never print runtime names, object descriptions, messages or paths. A live object may be a child of the retained delegate. Use the following ownership checks before attributing a leak.

| Candidate | What to inspect |
| --- | --- |
| Batch and editor | `NativeBatch.current` owns the active delegate. `NativeCodeEditingTest.running` owns the driver. Check `editingDriver`, task markers, focus, scheduled steps and JavaScript polling. Late editor access after detachment fails. The text-script case terminates the process instead of switching delegates. |
| WebKit | The L4 host binds the three message registrations to separate weak receivers. They forward to the original delegate and preserve the reply handler and content world. Retirement clears navigation, UI, script handlers and user scripts. The optional trace handler points weakly to the page. |
| Notifications and events | The workspace block captures the delegate weakly. Termination removes its saved token from the workspace center, then teardown drops the token. Selector observers use the default center. Process-wide activation, key, main and termination observers capture no scene owner. No local or global NSEvent monitor is installed by the hidden host. |
| Windows and menus | Check note content, toolbar, settings, recovery, preview, attached sheet, main menu and targeted items. Non-background windows, their content and delegates are sampled separately. No menu item stores the delegate as its represented object. The titled protection window and real picker belong to interactive tests. |
| Deferred work | Save completions can retain callers until I/O ends. Save retries, snippet debounce, the settings icon timer and updater KVO capture weakly. The script-runner watchdog belongs to a different process. Automation and script jobs hold unowned delegate references, notifications hold a weak one, and teardown cancels jobs and library watching. |

Run `python3 -B tests/native_batch_test.py` for the Foundation-only ownership and pipe replay. It covers a callback holding the delegate and its two children, a detached driver, and three live receivers whose delegate is gone. AppKit and WebKit ownership still require an authorized hidden run.

## WebKit cleanup

Before release, reserve only the exact UUID test bundle's previously absent names. Use the account's Library/WebKit and Darwin user temporary directory, independent of environment overrides. Pin directories and the rule with no-follow descriptors, verify the spelling, owner, creation time, file identity and link count, and recheck the allowed contents after the private process group is gone. Only `ContentRuleLists/ContentRuleList-com.apple.WebPrivacy.DefaultContentRuleList` with a recognized [WebKit rule layout](https://github.com/WebKit/WebKit/blob/main/Source/WebKit/UIProcess/API/APIContentRuleListStore.cpp) is eligible. Remove empty dedicated directories from the bottom up. Unexpected or replaced objects remain in place. No recursive deletion or prefix search runs in either shared root.

The three exact `com.apple.WebKit.{GPU,WebContent,Networking}+<bundle>` directories are eligible only when empty and unprotected. Leave `SF_NOUNLINK` directories alone without logging an error, changing flags or elevating privileges. Cleanup runs after success, failure, timeout or guard abort. No cleanup is authorized by this mechanism for other runs, including previously observed residue.

## Background guard

The observer registers for activation events and establishes valid foreground and pointer samples before releasing the private queue. It watches the entire queue, including gaps between launches and a final sample after a 100 ms drain. Activation of the test app, a test window becoming key, missing or non-finite pointer data, startup failure and observer or heartbeat loss remain fatal. Startup allows 5 s and the heartbeat timeout is 250 ms. Failure stops the private test group without retry. Each injected fault checks its phase and exact reason before looking for a descendant PID. The fixture arms only after publishing the PID. The observer sends its bounded reason before killing the group, so either pipe can close first without losing the activation error. Switching between unrelated apps is allowed.

**A valid pointer position change issues a warning and the queue continues.** Each sampled position is compared with the previous valid sample. Moving away, staying there and returning counts twice. The target sampling interval is 10 ms. A movement that returns between samples may be missed. The count describes detected transitions, with no claim about who or what moved the pointer.

The first four changes include their cumulative count and `at_ms`. The final summary includes the full count, `first_ms`, `last_ms` and `elapsed_ms`. Times use the observer's monotonic clock in milliseconds from startup. A completed run with no observed changes shows zero and dashes for the first and last times. On interruption, any available details and partial count are retained and the final total is unknown. An abruptly killed observer may leave only the first few warnings.

The observer writes bounded diagnostics to a private nonblocking pipe separate from heartbeats. The supervisor prints them after cleanup so log backpressure cannot delay sampling or termination. The records omit coordinates, application names and process identifiers.

## Evidence boundary

The single native focus probe at [5b515d42](https://github.com/dofy/Inkflit/commit/5b515d429c76bdf5a556794dae395f3c14939417) passed three DOM blur, refocus and input cycles under the previous guard policy. It did not exercise this warning policy or the rest of L4. The page-local events and editing commands in `tests/native-input.js` cannot validate physical keyboard delivery, system shortcuts or input methods.

The launch inventory is derived from code. `npm run test:guard` uses only CLI policy checks, a synthetic observer, a Python scene peer, synthetic storage and temporary filesystem roots. It compiles the desktop observer without running it. The headless checks and link checks do not establish live AppKit, WebKit, interactive or settings-proof behavior. Obtain separate authorization before any such run.
