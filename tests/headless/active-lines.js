import { load, ok, view, waitFor } from './checks.js';

export async function activeLines() {
  window.setVimEnabled(false);
  window.setCodeLineNumbers(true, false);
  load({ trip: `Start
Plain text
# Heading
**Bold** [link](https://example.org)
// Comment
:::inkflit code js
let n = 1
:::end
:::inkflit list
[x] Done
:::end
:::inkflit math
1 + 1 =
:::end
:::inkflit env
CITY=Kyoto
:::end` });
  const editor = view(), root = editor.contentDOM;
  const lines = [2, 3, 4, 5, 7, 10, 13, 16];
  const Selection = editor.state.selection.constructor;
  const read = () => {
    const rows = root.querySelectorAll('.cm-line');
    const style = selector => getComputedStyle(root.querySelector(selector));
    const prefix = style('.cm-note-heading .tok-meta');
    return {
      fills: lines.map(n => {
        const row = rows[n - 1];
        return [getComputedStyle(row).backgroundColor, getComputedStyle(row, '::before').backgroundColor];
      }),
      heading: [prefix.color, prefix.fontWeight],
      marker: style('.tok-strong.tok-meta').color,
      url: style('.inkflit-md-url').color,
      number: getComputedStyle(root.querySelector('.cm-code-numbered-line'), '::after').color,
      copy: style('.env-copy').opacity,
    };
  };
  const focused = () => editor.dom.classList.contains('cm-focused');
  window.focusEditor();
  await waitFor(focused, 'active line focus');
  const normal = read();
  editor.dispatch({ selection: Selection.create(lines.map(n => Selection.cursor(editor.state.doc.line(n).from))) });
  const selection = editor.state.selection;
  const active = read();
  ok(active.fills.every((fill, i) => fill[1] !== normal.fills[i][1]), 'active line fills');
  ok(active.heading[1] === '500' && normal.heading[1] === '400' && active.heading[0] !== normal.heading[0],
    'focused heading marker');
  ok(active.marker !== normal.marker && active.url === normal.url && active.number !== normal.number,
    'focused Markdown marker and code number');
  ok(active.copy === '1' && normal.copy === '0', 'focused env actions');

  root.blur();
  await waitFor(() => !focused(), 'active line blur');
  ok(editor.state.selection.eq(selection) && root.querySelectorAll('.cm-activeLine').length === lines.length,
    'selection preserved on blur');
  ok(JSON.stringify(read()) === JSON.stringify(normal), 'blurred lines should look like ordinary lines');
  root.querySelector('.env-copy button').focus();
  ok(read().copy === '1' && !focused(), 'env actions remain visible for keyboard focus');
  window.focusEditor();
  await waitFor(focused, 'active line refocus');
  ok(editor.state.selection.eq(selection) && JSON.stringify(read()) === JSON.stringify(active),
    'refocus restores all active styles and selections');
  window.setCodeLineNumbers(false, false);
}
