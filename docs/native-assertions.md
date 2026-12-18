# Native test isolation coverage

[Per-site migration table](native-assertions.tsv) against [0a257089](https://github.com/dofy/Inkflit/commit/0a25708913652d47810737614e108393c82de5a7).

Each source ID uses the baseline path, line and column (one-based). The target is the new line and column in that same file. A row represents one static check site. The inventory includes assertion calls, failure branches, timeouts, embedded script checks and test helper predicates. A loop or a shared helper can execute many times. Multiple predicates in one assertion stay together.

| Baseline group | L1 Node | L2 Swift CLI | L4 isolated | L5 interactive | Total |
| --- | ---: | ---: | ---: | ---: | ---: |
| Node test files | 855 | | | | 855 |
| Storage and script engine | | 195 | | | 195 |
| Editor, commands, settings and window tests | | | 730 | 82 | 812 |
| Attachment and preview tests | | | 206 | 4 | 210 |
| Consistency tests | | | 37 | | 37 |
| Text script tests | | | 90 | 1 | 91 |
| Settings, snippets and MCP helper predicates | | | 36 | | 36 |
| Shell launchers and their embedded checks | | | 121 | 6 | 127 |
| **Total** | **855** | **195** | **1220** | **93** | **2363** |

Run `python3 scripts/check-native-assertions.py` from a checkout containing the baseline to print counts by scenario, detect duplicate targets and compare the regenerated map with the table. It matches baseline check patterns and unchanged source lines, with explicit mappings for split conditions. Review multi-line conditions and any new assertion idioms manually before using `--write`. The map records migration decisions. A match alone cannot establish runtime coverage.

## Decisions

- `keep-node` and `keep-cli` retain the existing logic tests. `keep-isolated` retains native checks against temporary stores, private pasteboards, real editor state and app-local UI handlers. Background-only checks are additions and have no baseline ID.
- `move-placement`, `move-settings-focus`, `move-vim-focus` and `move-appkit-key` require a real display, key window or AppKit key delivery. The last is a shared helper used by interactive cases. Background tests check the actual focused DOM element and editor state.
- `move-toolbar` covers the shared launcher for `regions`, `real` and `cursor`. These cases exercise window hit testing, desktop dragging and cursor tracking. `move-attachments` and `move-protection` cover sheets, keyboard focus and real window transitions. Isolated tests retain selection, cancellation, lock and data checks.
- `move-shortcut` requires global registration and the history entries created by those commands. L4 checks ordering and restart for the other six commands. L5 retains all eight. `move-system-quit` retains the external termination request. L4 still checks actual termination, merging and disk contents.
- `move-backdrop` and `move-scripts-capture` cover optional visual captures. The separate `settings-capture` case also requires screen capture access and has no independent baseline assertion. The isolated text script test still checks click handling, denied notification fallback, private diagnostics, sealed writeback, relock, deletion and store changes. Its launcher also checks the exit status and the final note after cancellation.

Each interactive run requires an explicit case via `npm run test:native:interactive -- <case>`. No background entry point invokes this command on failure.

## Background guard

The observer registers for activation events and establishes valid foreground and pointer samples before releasing the private queue. It watches the entire queue, including gaps between launches and a final sample after a 100 ms drain. Activation of the test app, a test window becoming key, missing or non-finite pointer data, startup failure and observer or heartbeat loss remain fatal. Startup allows 5 s and the heartbeat timeout is 250 ms. Failure stops the private test group without retry. Switching between unrelated apps is allowed.

**A valid pointer position change issues a warning and the queue continues.** Each sampled position is compared with the previous valid sample. Moving away, staying there and returning counts twice. The target sampling interval is 10 ms. A movement that returns between samples may be missed. The count describes detected transitions, with no claim about who or what moved the pointer.

The first four changes include their cumulative count and `at_ms`. The final summary includes the full count, `first_ms`, `last_ms` and `elapsed_ms`. Times use the observer's monotonic clock in milliseconds from startup. A completed run with no observed changes shows zero and dashes for the first and last times. On interruption, any available details and partial count are retained and the final total is unknown. An abruptly killed observer may leave only the first few warnings.

The observer writes bounded diagnostics to a private nonblocking pipe separate from heartbeats. The supervisor prints them after cleanup so log backpressure cannot delay sampling or termination. The records omit coordinates, application names and process identifiers.

## Evidence boundary

The single native focus probe at [5b515d42](https://github.com/dofy/Inkflit/commit/5b515d429c76bdf5a556794dae395f3c14939417) passed three DOM blur, refocus and input cycles under the previous guard policy. It did not exercise this warning policy or the rest of L4. The page-local events and editing commands in `tests/native-input.js` cannot validate physical keyboard delivery, system shortcuts or input methods.

Only `npm run test:guard` and `npm test` were run for the pointer policy change. The guard tests execute synthetic policy and process fixtures. They compile the real observer without running it. The updated observer has no live desktop or native suite result. No interactive cases were run.
