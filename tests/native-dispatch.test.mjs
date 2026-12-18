import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { copyFileSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';

// Only the routing scripts are real. No wrapper can build or start the app.
const entry = 'scripts/test-native-interactive.sh';
function fixture(t) {
  const root = mkdtempSync(join(tmpdir(), 'inkflit-dispatch-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  mkdirSync(join(root, 'scripts'));
  for (const file of [entry, 'scripts/native-test-common.sh']) copyFileSync(file, join(root, file));
  const stub = `set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/native-test-common.sh
printf '%s|%s|%s\\n' "$interactive" "\${BASH_SOURCE[0]##*/}" "$*"
`;
  for (const name of ['native', 'window-placement', 'toolbar-drag', 'command-palette', 'vim-toggle',
    'snippets', 'settings-appearance', 'recovery']) writeFileSync(join(root, 'scripts/test-' + name + '.sh'), stub);
  return (file, ...args) => spawnSync('/bin/bash', [file.replace('@root', root), ...args], {
    cwd: root, encoding: 'utf8', env: { PATH: '/usr/bin:/bin', interactive_case: 'shortcut', INKFLIT_INTERACTIVE_CASE: 'shortcut' },
  });
}

test('interactive routing rejects missing, unknown and multiple selectors before dispatch', t => {
  const run = fixture(t);
  for (const args of [[], ['all'], ['bogus'], ['real', 'protection']]) {
    const r = run(entry, ...args);
    assert.equal(r.status, 2, r.stderr);
    assert.equal(r.stdout, '');
    assert.match(r.stderr, /Select exactly one|Expected placement/);
  }
});

test('relative and absolute entry names dispatch exactly one named interactive case', t => {
  const run = fixture(t);
  for (const file of [entry, './' + entry, '@root/' + entry]) {
    for (const [name, wrapper, flags = ''] of [
      ['protection', 'command-palette', '--protection'], ['real', 'toolbar-drag'],
      ['scripts-capture', 'native', '--text-scripts'], ['system-quit', 'recovery'],
    ]) {
      const r = run(file, name);
      assert.equal(r.status, 0, r.stderr);
      assert.equal(r.stdout, name + '|test-' + wrapper + '.sh|' + flags + '\n');
    }
  }
});

test('inherited selectors cannot turn a background entry into an interactive one', t => {
  const run = fixture(t);
  const r = run('scripts/test-command-palette.sh', '--protection');
  assert.equal(r.status, 0, r.stderr);
  assert.equal(r.stdout, '|test-command-palette.sh|--protection\n');
});
