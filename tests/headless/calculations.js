import { load, ok, press, view, el, waitFor } from './checks.js';
import { contrast } from './colors.js';

const one = selector => view().contentDOM.querySelector(selector);
const results = () => [...view().contentDOM.querySelectorAll('.calculation-result')].map(n => n.textContent.trim());

function calculationEditing() {
  window.setVimEnabled(true);
  const math = ':::inkflit math\nprice: 80\nprice * 2 =\n10 km to mi =\n:::end';
  load({ trip: 'before\n' + math + '\nafter' });
  const editor = view(), text = editor.state.doc.toString();
  const move = anchor => editor.dispatch({ selection: { anchor } });
  const key = value => press(editor.contentDOM, value);
  window.focusEditor();
  const at = text.indexOf('80');
  move(at);
  ok(results().join('|') === '160|6.213711922 mi', 'variable and unit');
  key('x');
  ok(results()[0] === '0', 'live value after Vim edit');
  key('u');
  ok(editor.state.doc.toString() === text && results()[0] === '160', 'undo restores the result');
  move(text.lastIndexOf('='));
  key('j');
  ok(editor.state.doc.lineAt(editor.state.selection.main.head).text === 'after', 'skip result and end marker');
  key('k');
  ok(editor.state.doc.lineAt(editor.state.selection.main.head).number === 5, 'back to expression');
  window.setVimEnabled(false);
  const Selection = editor.state.selection.constructor;
  editor.dispatch({ selection: Selection.create([
    Selection.range(at, at + 2), Selection.range(text.lastIndexOf('=') + 1, text.indexOf('10 km')),
  ]) });
  for (const marker of [':::inkflit', ':::end']) {
    editor.dispatch({ changes: { from: text.indexOf(marker) + 3, insert: 'x' } });
  }
  const selected = editor.state.selection.ranges.map(r => editor.state.sliceDoc(r.from, r.to));
  ok(selected.join('|') === '80|10 km to mi =' && editor.state.doc.toString() === text,
    'protect both markers and keep results out of selected text');
  const data = new DataTransfer();
  editor.contentDOM.dispatchEvent(new ClipboardEvent('copy', { clipboardData: data, bubbles: true, cancelable: true }));
  ok(data.getData('text/plain') === selected.join('\n'), 'copy only the selected source');
}

async function resultRefresh() {
  const original = window.fetch;
  let release;
  const rate = new Promise(resolve => { release = resolve; });
  window.fetch = () => rate;
  try {
    const text = ':::inkflit math\n10 USD to EUR =\n2 USD to ZZZ =\n:::end';
    load({ trip: text });
    ok(results()[0] === 'Exchange rates loading or unavailable', 'initial rate message');
    release({ ok: true, json: async () => ({ date: '2026-01-01', rates: { USD: 2 } }) });
    await waitFor(() => results()[0] === '5 EUR · 2026-01-01', 'dated rate refresh');
    ok(results()[1] === 'Unsupported currency' && view().state.doc.toString() === text, 'rate status stays out of text');
  } finally {
    window.fetch = original;
  }
}

export async function calculations() {
  await resultRefresh();
  calculationEditing();
  checkEmpty();
  for (const [mode, body, expected] of [
    ['sum', 'Train 510\nLunch 65', 'Sum 575 · 2 numbers'],
    ['avg', '88\n94', 'Average 91 · 2 numbers'],
    ['count', 'On the way\nTo Kyoto', '2 items · 5 words · 19 characters'],
  ]) {
    load({ trip: ':::inkflit ' + mode + '\n' + body + '\n:::end' });
    ok(results().length === 1 && results()[0] === expected && el('insights').hidden, 'block summary ' + mode);
    load({ trip: mode + ': Trip\n' + body + '\n:::inkflit code js\nx = 9000\n:::end' });
    ok(!el('insights').hidden && el('insights').textContent === expected && !results().length, 'whole note ' + mode);
  }
  load({ trip: 'math: Trip\n2 + 2 =\nprice: 3\n// 7 =\nprice / =\nprice + 1 =\n~~~js\n4 + 2 =\n~~~' });
  ok(results().join('|') === '4|4', 'only valid expressions receive results');
  load({ trip: '~~~math\n2 + 2 =\n~~~' });
  ok(!one('.cm-card-header') && results()[0] === '4', 'plain Markdown fence');

  const source = 'price: 80\nprice * 2 =\n10 km to mi =';
  load({ trip: ':::inkflit math\n' + source + '\n:::end' });
  for (const [mode, text] of [['sum', 'Sum 92 · 3 numbers'], ['avg', 'Average 30.66666667 · 3 numbers'],
    ['math', '160|6.213711922 mi']]) {
    one('.block-type').click();
    const item = [...document.querySelectorAll('.block-menu-item')].find(b => b.querySelector('kbd').textContent === mode);
    item.click();
    ok(view().state.doc.toString() === ':::inkflit ' + mode + '\n' + source + '\n:::end' &&
      results().join('|') === text, 'switch mode and keep body ' + mode);
  }
}

function resultGeometry() {
  const editor = view();
  editor.coordsAtPos(0);
  let edge;
  for (const row of editor.contentDOM.querySelectorAll('.cm-calc-result-line')) {
    const line = editor.state.doc.lineAt(editor.posAtDOM(row));
    const value = row.querySelector('.calculation-result').getBoundingClientRect();
    const bounds = row.getBoundingClientRect();
    const caret = editor.coordsAtPos(line.to);
    const equals = [...row.querySelectorAll('.tok-operator')].at(-1).getBoundingClientRect();
    ok(Math.abs(caret.left - equals.right) < 1 && caret.top < equals.bottom && caret.bottom > equals.top,
      'caret must follow the expression, not the floating value');
    ok(value.left >= caret.left - 1 || value.top >= caret.bottom - 1, 'wrap below the expression');
    ok(value.left >= bounds.left && value.right <= bounds.right && value.bottom <= bounds.bottom + 1,
      'result contained by its line');
    edge ??= value.right;
    ok(Math.abs(edge - value.right) < 1, 'aligned column');
  }
  ok(edge && editor.scrollDOM.scrollWidth <= editor.scrollDOM.clientWidth, 'visible results with no overflow');
}

function checkEmpty() {
  for (const mode of ['math', 'sum', 'avg', 'count']) {
    const head = ':::inkflit ' + mode;
    load({ trip: head + '\n:::end' });
    ok(one('.block-summary').textContent === (mode === 'math' ? '= 0' : '0'), 'empty count');
    ok(!!one('.cm-card-summary') === (mode !== 'math'), 'math has no total');
    const at = head.length;
    view().dispatch({ selection: { anchor: at } });
    const caret = view().coordsAtPos(at), header = one('.block-header').getBoundingClientRect();
    ok(caret.top < header.bottom && caret.bottom > header.top, 'empty caret ' + mode);
    view().dispatch({ changes: { from: at, insert: '1' }, userEvent: 'input.type' });
    ok(view().state.doc.toString() === head + '\n1\n:::end', 'first entry ' + mode);
    load({ trip: head + '\n1 + 2 =' });
    ok(one('.cm-card-line.cm-card-unclosed') && !one('.cm-card-end'), 'unfinished ' + mode);
  }
}

export async function calculationStyles() {
  window.setVimEnabled(false);
  await resultRefresh();
  const source = ':::inkflit math\nx: 80\nx * 2 =\n10 USD to EUR =\n:::end';
  const sums = ':::inkflit sum\nTrain 510\nLunch 65\n:::end';
  load({ trip: source + '\n' + sums });
  window.focusEditor();
  const editor = view();
  editor.dispatch({ selection: { anchor: editor.state.doc.line(4).from } });
  resultGeometry();
  const style = selector => getComputedStyle(one(selector));
  const bg = selector => getComputedStyle(one(selector), '::before').backgroundColor;
  const normal = bg('.cm-calc-result-line'), active = bg('.cm-activeLine');
  const value = style('.calculation-result').color;
  const date = style('.calculation-rate-date').color;
  const header = style('.cm-card-header').backgroundColor;
  const ratios = {
    title: contrast(style('.block-type').color, header),
    count: contrast(style('.block-summary').color, header),
    value: contrast(value, normal), active: contrast(value, active),
    date: contrast(date, normal), activeDate: contrast(date, active),
    footer: contrast(style('.cm-card-summary .calculation-result').color, style('.cm-card-summary').backgroundColor),
  };
  const tokens = [...editor.contentDOM.querySelectorAll('.cm-calc-line [class*="tok-"]')];
  ratios.syntax = Math.min(...tokens.flatMap(t => [normal,active].map(color => contrast(getComputedStyle(t).color,color))));
  ok(one('.block-summary').textContent === '= 2' && style('.cm-card-summary').borderTopStyle === 'dashed' &&
    one('.cm-card-summary').offsetHeight <= 30, 'live count and compact summary');
  const language = document.documentElement.lang;
  for (const locale of innerWidth <= 340 ? ['en','ja','zh-Hans','zh-Hant'] : [language]) {
    window.setLanguage(locale);
    load({ trip: 'count: Plans\nOne and two\nThree and four\nFive and six' });
    const footer = el('insights'), footerStyle = getComputedStyle(footer);
    ratios.global = contrast(footerStyle.color, footerStyle.backgroundColor);
    ok(one('.cm-global-summary').textContent === '3' && footerStyle.borderTopStyle === 'dashed' &&
      !footer.hidden && footer.scrollWidth <= footer.clientWidth, 'whole-note summary ' + locale);
    if (innerWidth > 340) continue;
    window.setEditorTypography('', 32, {});
    load({ trip: ':::inkflit math\n1 + 2 + 3 + 4 + 5 + 6 + 7 + 8 + 9 =\n10 USD to EUR =\n:::end' });
    resultGeometry();
    load({ trip: ':::inkflit count\nOne and two\nThree and four\nFive and six\n:::end' });
    const total = one('.cm-card-summary');
    ok(total.scrollWidth <= total.clientWidth && total.scrollHeight <= total.clientHeight + 1 &&
      view().scrollDOM.scrollWidth <= view().scrollDOM.clientWidth, 'wrapped total ' + locale);
    window.setEditorTypography('', 14, {});
  }
  window.setLanguage(language);
  for (const [name, ratio] of Object.entries(ratios)) ok(Number.isFinite(ratio) && ratio >= 4.5, name + ' contrast ' + ratio);
  return ratios;
}
