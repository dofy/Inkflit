import test from 'node:test';
import assert from 'node:assert/strict';
import { fileURLToPath } from 'node:url';
import { build } from 'esbuild';

test('the editor can initialize without circular module imports', async () => {
  const { metafile } = await build({
    absWorkingDir: fileURLToPath(new URL('..', import.meta.url)),
    entryPoints: ['web/editor.js'], bundle: true, packages: 'external',
    write: false, metafile: true
  });
  const visited = new Set();
  function visit(path, ancestors) {
    if (visited.has(path)) return;
    assert.ok(!ancestors.includes(path), [...ancestors, path].join(' -> '));
    for (const dependency of metafile.inputs[path].imports) {
      if (!dependency.external && dependency.kind === 'import-statement') {
        visit(dependency.path, [...ancestors, path]);
      }
    }
    visited.add(path);
  }
  visit('web/editor.js', []);
});
