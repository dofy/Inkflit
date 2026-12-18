// Run from the repo root. Requires an existing Playwright Core and Chromium.
// No native test entry point, dev server, browser profile or external requests.
import { build } from 'esbuild';
import { readFile } from 'node:fs/promises';
import { createRequire } from 'node:module';
import { performance } from 'node:perf_hooks';

const require = createRequire(import.meta.url);
if (process.argv.length !== 2) throw Error('Usage: node scripts/test-headless.mjs');
let chromium;
try {
  ({ chromium } = require('playwright-core'));
} catch (error) {
  throw Error('Headless tests require playwright-core. See docs/native-assertions.md.', { cause: error });
}

const start = performance.now();
const elapsed = since => Math.round(performance.now() - since);
const bundle = async entry => (await build({
  entryPoints: [entry], bundle: true, write: false, format: 'iife', target: 'safari16',
  minify: entry === 'web/editor.js', define: { INKFLIT_BACKGROUND: 'false' }
})).outputFiles[0].contents;

const origin = 'https://inkflit.test';
const assets = new Map();
for (const file of ['index.html', 'style.css', 'palette.css', 'fonts/SpaceMono-Regular.woff2']) {
  assets.set(origin + '/' + file, { path: 'web/' + file });
}
assets.set(origin + '/editor.js', { body: Buffer.from(await bundle('web/editor.js')), contentType: 'text/javascript' });
const checks = new TextDecoder().decode(await bundle('tests/headless/index.js'));
const browser = await chromium.launch({ headless: true });
const visited = new Set();

async function run(name, seconds, { width = 600, height = 700, reducedMotion = 'no-preference' } = {}) {
  const since = performance.now();
  const context = await browser.newContext({
    viewport: { width, height }, reducedMotion, locale: 'en-US', serviceWorkers: 'block'
  });
  let timer;
  try {
    await context.route('**/*', route => {
      const asset = assets.get(route.request().url());
      return asset ? route.fulfill(asset) : route.abort();
    });
    const page = await context.newPage();
    const failure = new Promise((_, reject) => {
      page.on('pageerror', reject);
      page.on('crash', () => reject(Error('page crashed')));
      timer = setTimeout(() => reject(Error('deadline exceeded')), seconds * 1000);
    });
    const exercise = async () => {
      await page.goto(origin + '/index.html');
      await page.addScriptTag({ content: checks });
      return page.evaluate(scene => window.runChecks(scene), name);
    };
    const ids = await Promise.race([failure, exercise()]);
    for (const id of ids) visited.add(id);
    console.log('PASS', name, width + 'x' + height, reducedMotion, elapsed(since) + 'ms');
  } catch (error) {
    throw Error(name + ' at ' + width + 'px (' + reducedMotion + '): ' + error.message, { cause: error });
  } finally {
    clearTimeout(timer);
    await context.close();
  }
}

try {
  console.log('Chromium', browser.version());
  await run('typography', 15);
  await run('comments', 15);
  await run('cursor', 15);
  await run('checklist', 15);
  await run('environment', 15);
  await run('themes', 15);
  for (const reducedMotion of ['no-preference', 'reduce']) {
    await run('reading', 20, { width: 440, height: 530, reducedMotion });
    for (const width of [300, 340, 341, 420, 421, 680]) {
      await run('chrome', 15, { width, height: width <= 340 ? 280 : 460, reducedMotion });
    }
  }
  const table = await readFile('docs/native-assertions.tsv', 'utf8');
  const expected = new Set();
  for (const row of table.trimEnd().split('\n')) {
    const [source, , , , layer] = row.split('\t');
    if (layer === 'L3' && source.startsWith('tests/NativeCodeEditingTest.swift:')) {
      expected.add(Number(source.split(':')[1]));
    }
  }
  const missing = [...expected].filter(id => !visited.has(id));
  const extra = [...visited].filter(id => !expected.has(id));
  if (!expected.size || missing.length || extra.length) {
    throw Error('L3 coverage mismatch. Missing [' + missing + '] unexpected [' + extra + ']');
  }
  console.log('PASS', visited.size, 'mapped editor sites in', elapsed(start) + 'ms');
} finally {
  await browser.close();
}
