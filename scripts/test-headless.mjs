// Run from the repo root. Requires an existing Playwright Core and Chromium.
// No native test entry point, dev server, browser profile or external requests.
import { build } from 'esbuild';
import { readFile } from 'node:fs/promises';
import { chromium } from 'playwright-core';
import { performance } from 'node:perf_hooks';
import { dragNote } from '../tests/headless/panel-pointer.mjs';
import { checkFormInput } from '../tests/headless/focus-input.mjs';
import { checkSelection } from '../tests/headless/selection.mjs';
import themes from '../Resources/EditorThemes.json' with { type: 'json' };

if (process.argv.length !== 2) throw Error('Usage: npm run test:headless');

const start = performance.now();
const elapsed = since => Math.round(performance.now() - since);
const bundle = async (entry, background = false) => (await build({
  entryPoints: [entry], bundle: true, write: false, format: 'iife', target: 'safari16',
  minify: entry === 'web/editor.js' || background, define: { INKFLIT_BACKGROUND: String(background) }
})).outputFiles[0].contents;

const origin = 'https://inkflit.test';
const assets = new Map();
for (const file of ['index.html', 'style.css', 'palette.css', 'fonts/SpaceMono-Regular.woff2']) {
  assets.set(origin + '/' + file, { path: 'web/' + file });
}
assets.set(origin + '/editor.js', { body: Buffer.from(await bundle('web/editor.js')), contentType: 'text/javascript' });
const checks = new TextDecoder().decode(await bundle('tests/headless/index.js'));
const browser = await chromium.launch({ headless: true }).catch(error => {
  throw Error('Headless Chromium failed to start. Check setup with npx playwright-core install chromium-headless-shell.', { cause: error });
});
const visited = new Set();

async function run(name, seconds, { width = 600, height = 700, reducedMotion = 'no-preference', theme } = {}) {
  const since = performance.now();
  const context = await browser.newContext({
    viewport: { width, height }, reducedMotion, locale: 'en-US', serviceWorkers: 'block'
  });
  let timer;
  try {
    const background = name === 'selection' && await bundle('tests/native-input.js', true);
    await context.route('**/*', route => {
      if (background && route.request().url() === origin + '/editor.js') {
        return route.fulfill({ body: Buffer.from(background), contentType: 'text/javascript' });
      }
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
      if (background) {
        await checkSelection(page, themes.map(theme => theme.id));
        return [];
      }
      await page.addScriptTag({ content: checks });
      if (name === 'chrome') await page.exposeFunction('hoverScript', async enabled => {
        if (!enabled) return page.mouse.move(0, 0);
        const row = page.locator('#script-option-1');
        await row.hover();
        if (!await row.evaluate(node => node.matches(':hover'))) throw Error('script hover');
      });
      const { sites, scroll } = await page.evaluate(args => window.runChecks(...args), [name, theme]);
      if (scroll) {
        const ms = scroll.times.reduce((a, b) => a + b, 0).toFixed(1);
        console.log('Scroll', scroll.lines, 'lines,', scroll.times.length, 'stops,', ms + 'ms, peak DOM lines', scroll.peak);
      }
      if (name === 'chrome') await dragNote(page);
      if (name === 'writingAndLock') await checkFormInput(page);
      return sites;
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
  await run('selection', 15, { width: 440, height: 530 });
  await run('typography', 15);
  await run('comments', 15);
  await run('cursor', 15);
  await run('checklist', 15);
  await run('environment', 15);
  await run('themes', 15);
  await run('largeNote', 20);
  await run('cards', 15);
  await run('calculations', 15);
  await run('writingAndLock', 15, { width: 300, height: 280, reducedMotion: 'reduce' });
  const panelThemes = themes.map(theme => theme.id);
  for (const reducedMotion of ['no-preference', 'reduce']) {
    await run('reading', 20, { width: 440, height: 530, reducedMotion });
    for (const width of [300, 340, 341, 420, 421, 680]) {
      const theme = panelThemes.shift();
      if (!theme) throw Error('missing theme for panel checks');
      await run('chrome', 15, { width, height: width <= 340 ? 280 : 460, reducedMotion, theme });
    }
  }
  if (panelThemes.length) throw Error('unmeasured panel themes: ' + panelThemes.join(', '));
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
