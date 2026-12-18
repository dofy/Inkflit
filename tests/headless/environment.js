import { check, load, step } from './checks.js';

export async function environment() {
  load({ other: 'other', current: '' }, 'current');
  const value = String.raw`  sample:a=b\n$NAME𐐀42７\"oké\"👩‍💻  `;
  const body = '  export DEMO_KEY = "' + value + "\"\nEMPTY: ''\nSECOND: other-value";
  const view = document.querySelector('.cm-content').cmTile.root.view;
  const vim = !document.querySelector('#mode').hidden;
  window.setVimEnabled(false);
  view.contentDOM.dispatchEvent(new KeyboardEvent('keydown', { key: '/', bubbles: true, cancelable: true }));
  const choice = [...document.querySelectorAll('.block-menu-item')].find(
    (el) => el.querySelector('kbd').textContent === 'env',
  );
  choice.click();
  const at = view.state.selection.main.head;
  view.dispatch({ changes: { from: at, insert: body } });
  const row = document.querySelector('.cm-env-line');
  check(
    1455,
    row.querySelector('.cm-env-key')?.textContent === 'DEMO_KEY' && !row.textContent.includes('sample:a=b'),
    'initial highlight and mask',
  );
  check(
    1456,
    row.querySelector('.env-toggle')?.textContent === '******' && !document.querySelector('.cm-env-value'),
    'expected only the mask',
  );
  const buttons = [...row.querySelectorAll('.env-copy button')];
  check(
    1459,
    buttons.length === 3 &&
      buttons.every(
        (b) =>
          !b.textContent &&
          b.title &&
          b.title === b.getAttribute('aria-label') &&
          b.querySelector('svg[aria-hidden="true"] path') &&
          b.querySelector('svg').getBoundingClientRect().width,
      ),
    'labelled copy icons',
  );
  row.querySelector('.env-toggle').click();
  check(
    1461,
    row.textContent.includes('sample:a=b') &&
      !document.querySelector('.cm-content').textContent.includes('other-value'),
    'reveal only selected entry',
  );
  const samples = { upper: 'NAME𐐀', lower: 'oké', digit: '42７', symbol: '👩‍💻' };
  const marks = Object.entries(samples).map(([kind, sample]) => {
    const mark = [...row.querySelectorAll('.cm-env-' + kind)].find((el) => el.textContent.includes(sample));
    check(1465, !!mark, 'missing value highlight for ' + kind);
    return mark;
  });
  const colors = marks.map((mark) => getComputedStyle(mark).color);
  check(1469, new Set(colors).size === 4, 'value colors overlap');
  const hide = row.querySelector('.env-toggle[aria-expanded="true"]');
  const icon = hide?.querySelector('svg[aria-hidden="true"]');
  check(
    1472,
    icon?.getBoundingClientRect().width &&
      !hide.textContent &&
      hide.title &&
      hide.title === hide.getAttribute('aria-label'),
    'labelled hide icon',
  );
  icon.dispatchEvent(new MouseEvent('click', { bubbles: true }));
  check(1474, !row.textContent.includes('sample:a=b') && !document.querySelector('.cm-env-value'), 'hide again');
  window.setVimEnabled(vim);
  await step(1537, 'environment editing', editValues);
}

async function editValues() {
  const id = JSON.parse(window.exportNotesJSON()).selected;
  window.setVimEnabled(true);
  window.focusEditor();
  const editor = document.querySelector('#editor .cm-content'),
    view = editor.cmTile.root.view;
  const doc = () => view.state.doc.toString();
  const move = (pos) => view.dispatch({ selection: { anchor: pos } });
  const key = (key) =>
    editor.dispatchEvent(
      new KeyboardEvent('keydown', { key, shiftKey: key === 'J', bubbles: true, cancelable: true }),
    );

  const visible = (text) => editor.textContent.includes(text);
  const mixed = 'env\nBEFORE=sample-before\n~~~ts\ncount = 42\n~~~\nAFTER=sample-after';
  await window.inkflitNotesOperation({ action: 'replace', id, content: mixed });
  check(
    1541,
    visible('count = 42') && !visible('sample-before') && !visible('sample-after'),
    'only env entries are masked around code',
  );
  const url = 'postgresql://demo_user:p%40ss@127.0.0.1:05432/books_test?mode=read#top';
  await window.inkflitNotesOperation({ action: 'replace', id, content: 'env\nDB=' + url });
  const row = editor.querySelector('.cm-env-line');
  row.querySelector('.env-toggle').click();
  const roles = {
    scheme: 'postgresql',
    username: 'demo_user',
    password: 'p%40ss',
    host: '127.0.0.1',
    port: '05432',
    path: 'books_test',
    property: 'mode',
    string: 'read',
    fragment: 'top',
  };
  for (const [kind, expected] of Object.entries(roles)) {
    check(1549, row.querySelector('.cm-env-' + kind)?.textContent === expected, 'URL highlight for ' + kind);
  }
  const colors = ['scheme', 'username', 'password', 'host', 'port'].map(
    (kind) => getComputedStyle(row.querySelector('.cm-env-' + kind)).color,
  );
  check(
    1552,
    new Set(colors).size === colors.length && !row.querySelector('[data-note-url]'),
    'URL component colors in the editor',
  );
  row.querySelector('.env-toggle').click();
  check(1554, !visible('p%40ss') && !row.querySelector('.cm-env-value'), 'hiding removes URL component marks');
  const first = 'FIRST = alpha beta',
    second = 'SECOND: bravo';
  for (const [header, footer] of [
    ['env: Test', ''],
    [':::inkflit env', '\n:::end'],
  ]) {
    const original = [header, first, second].join('\n') + footer;
    await window.inkflitNotesOperation({ action: 'replace', id, content: original });
    const at = original.indexOf('alpha');
    move(original.indexOf('FIRST'));
    for (const ch of '"ayiw') key(ch);
    move(at);
    for (const command of ['"ax', 'dw', 'cw', 'rz', 'rJ', 'D', 'gJ']) {
      for (const ch of command) key(ch);
      check(
        1565,
        doc() === original && !visible('alpha beta') && !view.cm.state.vim.insertMode,
        'hidden value edited by ' + command,
      );
    }
    for (const revealFirst of [false, true]) {
      if (revealFirst) editor.querySelector('.env-toggle').click();
      move(original.indexOf('FIRST'));
      key('J');
      check(1571, doc() === header + '\n' + first + ' ' + second + footer, 'Normal J should join env entries');
      check(
        1572,
        !visible('alpha beta') &&
          !visible('bravo') &&
          !view.cm.state.vim.insertMode &&
          editor.querySelectorAll('.env-toggle[aria-expanded=false]').length === 1,
        'J masks the entire joined value',
      );
      key('u');
      check(
        1575,
        doc() === original && !visible('alpha beta') && !visible('bravo'),
        'u restores both masked entries',
      );
    }
    move(original.indexOf('FIRST'));
    for (const ch of '"aP') key(ch);
    check(1579, doc().includes('FIRSTFIRST = alpha beta'), 'blocked delete preserves named register');
    key('u');
    move(original.indexOf('='));
    key('x');
    check(1583, doc() === original && !visible('alpha beta'), 'deleting delimiter exposed value');
    move(original.indexOf('FIRST'));
    key('i');
    check(1586, visible('alpha beta') && !visible('bravo'), 'Insert reveals current entry from key');
    move(original.indexOf('bravo'));
    check(1588, !visible('alpha beta') && visible('bravo'), 'Insert reveal follows caret');
    view.dispatch({ changes: { from: view.state.selection.main.head, insert: 'X' }, userEvent: 'input.type' });
    check(
      1590,
      editor.querySelector('.cm-env-string')?.textContent === 'Xbravo',
      'Insert highlights the edited text as one value',
    );
    key('Escape');
    check(
      1592,
      !visible('Xbravo') && !editor.querySelector('.cm-env-value') && !view.cm.state.vim.insertMode,
      'Escape immediately after typing conceals the value',
    );
    move(at);
    key('d');
    key('d');
    check(1595, doc() === header + '\nSECOND: Xbravo' + footer, 'dd removes first entry');
    key('u');
    check(1597, doc().includes(first), 'undo restores full entry');
    move(doc().indexOf('Xbravo'));
    key('d');
    key('d');
    check(
      1600,
      !doc().includes('SECOND') && doc().includes(first) && doc().endsWith(footer),
      'dd removes last entry',
    );
    editor.querySelector('.env-toggle').click();
    move(doc().indexOf('alpha'));
    key('x');
    check(
      1604,
      doc().includes('lpha beta') && !doc().includes('alpha beta'),
      'Normal edits explicitly revealed value',
    );
  }
  key('i');
  document.querySelector('#previous').click();
  document.querySelector('#next').click();
  check(
    1609,
    !document.querySelector('#editor .cm-content').textContent.includes('lpha beta'),
    'reopening a note clears Insert reveal',
  );
}
