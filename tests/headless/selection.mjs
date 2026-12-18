import { readFile } from 'node:fs/promises';

// Run the native probe itself so a return to timer-based sampling fails here.
// The three-point WKWebView pixel comparison remains in the native test.
export async function checkSelection(page, themes) {
  const swift = await readFile('tests/NativeAttachmentTest.swift', 'utf8');
  const method = swift.split('func testSelectionVisibility(')[1].split('\n    }')[0];
  const scripts = [...method.matchAll(/callAsyncJavaScript\(#"""\n([\s\S]*?)\n *"""#/g)];
  if (scripts.length !== 2) throw Error('Expected selection setup and line probe');
  await page.addScriptTag({ content: `
    window.setupSelection = async theme => { ${scripts[0][1]} };
    window.sampleSelection = async (line, label, theme) => { ${scripts[1][1]} };
  ` });
  await page.evaluate(async themes => {
    // A non-key window can still have a DOM focus target. Suspend frame
    // callbacks on this disposable page only. Timers continue to run.
    Object.defineProperty(document, 'hasFocus', { value: () => false });
    let pending = 0;
    window.requestAnimationFrame = () => ++pending;
    window.setVimEnabled(true);
    const notes = [{ id: 'picker', content: '', updated: '2026-01-01' }];
    if (!window.loadNotesBase64(btoa(JSON.stringify({ notes, selected: 'picker' })))) throw Error('selection fixture');
    await document.fonts.ready;
    for (const theme of themes) {
      window.setEditorTheme(theme);
      await window.setupSelection(theme);
      const view = document.querySelector('.cm-content').cmTile.root.view;
      for (const focused of [false, true]) {
        if (focused) view.focus();
        else view.contentDOM.blur();
        for (const [line, label] of [[1, 'body'], [2, 'comment'], [4, 'code']]) {
          const points = await window.sampleSelection(line, label, theme);
          if (view.hasFocus !== focused || view.dom.classList.contains('cm-focused') !== focused) {
            throw Error(`unexpected editor focus for ${theme} ${label} focused=${focused}`);
          }
          if (points.length !== 3 || !points.every(p => p.length === 2 && p.every(Number.isFinite))) {
            throw Error(`invalid selection sample for ${theme} ${label}`);
          }
        }
      }
    }
    if (!pending) throw Error('expected deferred frame requests');
  }, themes);
}
