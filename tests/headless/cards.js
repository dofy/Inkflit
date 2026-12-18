import { load, ok, press, view } from './checks.js';
import { contrast } from './colors.js';

function cardEditing() {
  window.setVimEnabled(true);
  for (const mode of ['list', 'code js', 'env']) {
    const body = mode === 'env' ? 'DEMO=example' : 'sample';
    const text = ['before', ':::inkflit ' + mode, body, ':::end', 'after'].join('\n');
    load({ trip: text });
    window.focusEditor();
    const editor = view(), key = value => press(editor.contentDOM, value);
    const row = () => editor.state.doc.lineAt(editor.state.selection.main.head).number;
    editor.dispatch({ selection: { anchor: 0 } });
    key('j');
    ok(row() === 3, 'Vim enters ' + mode);
    key('j');
    ok(row() === 5, 'Vim skips the closing marker of ' + mode);
    key('k');
    ok(row() === 3, 'Vim returns to ' + mode);
    key('k');
    ok(row() === 1, 'Vim skips the opening marker of ' + mode);
    key('x');
    ok(editor.state.doc.toString() === text.slice(1), 'Vim delete beside ' + mode);
    key('u');
    ok(editor.state.doc.toString() === text, 'undo beside ' + mode);
    window.setVimEnabled(false);
    const Selection = editor.state.selection.constructor;
    editor.dispatch({ selection: Selection.create([
      Selection.range(0, 3), Selection.range(text.length, text.length - 3),
    ]) });
    for (const marker of [':::inkflit', ':::end']) {
      editor.dispatch({ changes: { from: text.indexOf(marker) + 2, insert: '!' } });
    }
    ok(editor.state.doc.toString() === text && editor.state.selection.ranges.length === 2,
      'protect both markers and retain both selections in ' + mode);
    window.setVimEnabled(true);
  }
}


const one = selector => view().contentDOM.querySelector(selector);
const summary = () => one('.block-summary').textContent;

export function cards() {
  cardEditing();
  window.setVimEnabled(false);
  load({ trip: ':::inkflit list\n# Plans\n// skip\n\n[x] Done\nNext\n:::end' });
  ok(summary() === '1 / 2', 'ignore headings, comments and blanks');
  one('.list-checkbox').click();
  ok(one('.block-summary.is-complete')?.textContent === '2 / 2', 'implicit task becomes checked');
  one('.task-checkbox').click();
  ok(summary() === '1 / 2' && !one('.is-complete'), 'summary updates without line-count change');

  for (const [mode, label] of [['list', '0 / 0'], ['code', '0 L'], ['env', '0']]) {
    const header = ':::inkflit ' + mode;
    for (const gap of ['', '\n', '  \n\t\n']) {
      load({ trip: header + '\n' + gap + ':::end' });
      ok(summary() === label && !one('.is-complete'), 'empty summary ' + mode);
      if (mode === 'code') ok(one('.block-copy').disabled, 'no empty copy');
    }
    load({ trip: header + '\n:::end' });
    const editor = view(), at = header.length;
    editor.dispatch({ selection: { anchor: at } });
    const cursor = editor.coordsAtPos(at), bar = one('.block-header').getBoundingClientRect();
    ok(cursor.top < bar.bottom && cursor.bottom > bar.top && cursor.left >= bar.right - 1, 'empty caret ' + mode);
    editor.dispatch({ changes: { from: at, insert: 'A' }, userEvent: 'input.type' });
    ok(editor.state.doc.toString() === header + '\nA\n:::end', 'first content ' + mode);
    for (const tail of ['', '\nA']) {
      load({ trip: header + tail });
      const end = one('.cm-card-unclosed');
      ok(end && getComputedStyle(end).borderBottomLeftRadius === '10px', 'unclosed edge ' + mode);
    }
  }

  load({ trip: 'before\n:::inkflit code js\nabc\n  def  \n:::end\nafter' });
  const editor = view(), selection = editor.state.selection.constructor;
  const copy = one('.block-copy'), at = editor.state.doc.line(3).from;
  editor.dispatch({ changes: { from: at, to: at + 3, insert: 'xyz' } });
  ok(copy === one('.block-copy') && summary() === '2 L', 'unchanged header reused');
  const end = editor.state.doc.length;
  editor.dispatch({ selection: selection.create([selection.range(0, 2), selection.range(end, end - 2)]) });
  const before = editor.state.selection, copied = [];
  const stub = { messageHandlers: { inkflit: { postMessage: m => {
    if (m.type === 'copyText') copied.push(m);
  } } } };
  try {
    window.webkit = stub;
    copy.click();
    ok(copied[0]?.content === 'xyz\n  def  ' && copied[0].kind === 'code' &&
      before.eq(editor.state.selection), 'copy clicked code, preserve whitespace and multi-selection');
    delete window.webkit;
    editor.dispatch({ selection: { anchor: at } });
    one('.block-language').click();
    document.querySelector('#language-option-1').click();
    ok(editor.state.doc.line(2).text === ':::inkflit code javascript', 'language change');
    load({ trip: ':::inkflit env\nexport CITY=example\n\n// local\nEMPTY=\n:::end' });
    window.webkit = stub;
    copy.click();
    ok(copied.length === 1 && !one('.block-copy'), 'detached and env headers cannot copy');
    const head = one('.block-header').outerHTML;
    ok(!/CITY|EMPTY|example/.test(head) && summary() === '2' && one('.block-lock') &&
      !view().contentDOM.textContent.includes('example'), 'env header only counts entries');
    one('.env-toggle').click();
    ok(one('.cm-env-value') && one('.block-header').outerHTML === head, 'reveal does not change header');
    one('.env-copy button').click();
    ok(copied[1]?.kind === 'env' && copied[1].content === 'CITY', 'entry copy retained');
  } finally {
    delete window.webkit;
  }

  load({ trip: ':::inkflit code\n   \n:::end' });
  const empty = one('.block-copy');
  view().dispatch({ changes: { from: view().state.doc.line(2).from, insert: 'x' } });
  ok(empty.disabled && !one('.block-copy').disabled && summary() === '1 L', 'enable copy on first input');

  for (const [header, body, count] of [
    ['list', 'one\n[x] two', '1 / 2'], ['env', 'EMPTY=', '1'], ['code js', 'one\ntwo', '2 L'],
  ]) {
    const nested = header === 'code js' ? '' : '\n:::inkflit code\nOTHER=1\n:::end\n~~~js\nIGNORED=2\n~~~';
    load({ trip: header + ': Demo\n' + body + nested });
    const editor = view();
    ok(one('.cm-global-header-line .cm-note-mode') && one('.cm-global-summary').textContent === count &&
      editor.contentDOM.querySelectorAll('.cm-card-header').length === Number(!!nested), 'global scope ' + header);
    editor.dispatch({ changes: { from: editor.state.doc.line(1).to, insert: '!' } });
    ok(editor.state.doc.line(1).text.endsWith('Demo!'), 'editable note title');
  }
  load({ trip: '~~~js\nlet a = 2\n~~~\n:::inkflit math\n1+1=\n:::end' });
  ok(!one('.cm-code-line:not(.cm-calc-line)').classList.contains('cm-card-line') &&
    one('.cm-card-math .calculation-result'), 'only the feature block gets a card');
}



export function cardStyles() {
  window.setVimEnabled(false);
  window.setCodeLineNumbers(true, false);
  const lang = document.documentElement.lang;
  const text = ['# Demo', ':::inkflit list', '[x] Done', 'Next', ':::end',
    ':::inkflit code typescript', 'let x = 1', ':::end',
    ':::inkflit env', '// demo', '', 'CITY=Osaka', ':::end'].join('\n');
  load({ trip: text });
  const style = selector => getComputedStyle(one(selector));
  const header = style('.cm-card-header').backgroundColor;
  const body = getComputedStyle(one('.cm-card-line.cm-card-list'), '::before').backgroundColor;
  const ratios = {
    title: contrast(style('.block-type').color, header),
    count: contrast(style('.block-summary').color, header),
    language: contrast(style('.block-language').color, style('.block-language').backgroundColor),
    codeCopy: contrast(style('.block-copy').color, header),
    body: contrast(style('.cm-card-line.cm-card-list').color, body),
    complete: contrast(style('.cm-completed-task-text').color, body),
    key: contrast(style('.cm-env-key').color, body),
  };
  ok(one('.cm-card-line.cm-code-numbered-line')?.dataset.codeLineNumber === '1', 'numbered body');
  window.setCodeLineNumbers(false, false);
  ok(!one('.cm-code-numbered-line'), 'normal body');
  const walls = [...view().contentDOM.querySelectorAll('.cm-card-line.cm-card-env')];
  ok(walls.length === 3 && walls.every(el => getComputedStyle(el).borderLeftWidth === '1px'), 'continuous env border');
  if (matchMedia('(prefers-reduced-motion: reduce)').matches)
    ok(style('.block-copy').transitionDuration === '0s', 'card motion preference');
  for (const locale of innerWidth <= 340 ? ['zh-Hans', 'zh-Hant', 'en', 'ja'] : [lang]) {
    window.setLanguage(locale);
    for (const bar of view().contentDOM.querySelectorAll('.cm-card-header .block-header')) {
      const box = bar.getBoundingClientRect();
      const meta = bar.lastElementChild.getBoundingClientRect();
      const left = bar.querySelector('.block-language') ?? bar.querySelector('.block-type');
      ok(box.width && box.height <= 30 && bar.scrollWidth <= bar.clientWidth + 1 && meta.right <= box.right &&
        left.getBoundingClientRect().right <= meta.left && box.right <= innerWidth, 'toolbar bounds ' + locale);
    }
    ok(view().scrollDOM.scrollWidth <= view().scrollDOM.clientWidth, 'card overflow ' + locale);
  }
  window.setLanguage(lang);
  load({ trip: 'list: Plans\n[x] Done' });
  ratios.badge = contrast(style('.cm-note-mode').color, style('.cm-note-mode').backgroundColor);
  const active = getComputedStyle(one('.cm-global-header-line'), '::before').backgroundColor;
  ratios.global = contrast(style('.cm-global-summary').color, active, style('.cm-note-mode').getPropertyValue('--ui-paper'));
  for (const [name, ratio] of Object.entries(ratios)) ok(ratio >= 4.5, name + ' contrast ' + ratio);
  return ratios;
}
