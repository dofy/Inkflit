import { load, ok, press, view } from './checks.js';
import { contrast } from './colors.js';

const ref = '../attachments/trip/11111111-2222-3333-4444-555555555555';
const file = '[Train ticket.pdf](' + ref + '.pdf)';
const photo = '![Map.png](' + ref + '.png)';

export function attachmentEditing() {
  const text = 'Before ' + file + ' after\n' + photo + ' map\n:::inkflit code js\nlet a = 1\n:::end';
  load({ trip: text });
  window.focusEditor();
  const editor = view();
  const start = text.indexOf(file), end = start + file.length;
  const move = anchor => editor.dispatch({ selection: { anchor } });
  const head = () => editor.state.selection.main.head;
  const key = value => press(editor.contentDOM, value);
  move(start);
  const link = editor.contentDOM.querySelector('.cm-attachment-link');
  const icon = link.querySelector('.attachment-icon').getBoundingClientRect();
  const bounds = link.getBoundingClientRect();
  ok(Math.abs((icon.left - bounds.left) - (bounds.right - icon.right)) < 0.5, 'unbalanced attachment icon');
  const at = editor.coordsAtPos(start, 1), after = editor.coordsAtPos(end, -1);
  ok(Math.abs(at.left - bounds.left) < 1 && Math.abs(after.left - bounds.right) < 1, 'icon caret edges');
  for (const attachmentNames of [false, true]) {
    window.setEditorTypography('', 14, { attachmentNames });
    move(start);
    editor.coordsAtPos(start);
    const cursor = editor.dom.querySelector('.cm-fat-cursor');
    const rect = cursor.getBoundingClientRect();
    const chip = editor.dom.querySelector('.cm-attachment-link').getBoundingClientRect();
    ok(Math.abs(rect.left - chip.left) < 1 && Math.abs(rect.width - bounds.width) < 1 &&
      rect.top >= chip.top && rect.bottom <= chip.bottom &&
      getComputedStyle(cursor, '::after').webkitMaskImage.includes('svg'), 'Vim cursor on the icon cell');
    key('l');
    ok(head() === end, 'Vim should step over the attachment');
    key('h');
    ok(head() === start, 'Vim should step backwards over the attachment');
    key('x');
    ok(editor.state.doc.toString() === text.replace(file, ''), 'atomic delete');
    key('u');
    ok(editor.state.doc.toString() === text, 'attachment undo');
  }
  window.setVimEnabled(false);
  const selection = editor.state.selection.constructor;
  const second = text.indexOf(photo);
  editor.dispatch({ selection: selection.create([
    selection.range(start + 1, start + 4), selection.range(second + 3, second + 1),
  ]) });
  const ranges = editor.state.selection.ranges;
  ok(ranges.length === 2 && editor.state.sliceDoc(ranges[0].from, ranges[0].to) === file &&
    editor.state.sliceDoc(ranges[1].from, ranges[1].to) === photo, 'multiple partial selections expand to whole links');
  editor.dispatch({ changes: { from: start + 1, insert: 'X' } });
  editor.dispatch({ changes: { from: text.indexOf(':::inkflit') + 2, insert: 'X' } });
  ok(editor.state.doc.toString() === text, 'partial changes to attachments and markers must be refused');
}

export function inlineStyles() {
  window.setVimEnabled(false);
  window.setEditorTypography('', 14, { attachmentNames: true });
  const headings = Array.from({ length: 6 }, (_, i) => '#'.repeat(i + 1) + ' Kyoto');
  const doc = [file + ' Map', ...headings, 'Setext', '===', ':::inkflit code js', '# code', ':::end'].join('\n');
  load({ trip: doc });
  window.focusEditor();
  const editor = view(), root = editor.contentDOM;
  const results = {};
  const paper = getComputedStyle(root).getPropertyValue('--ui-paper');
  function measure(key, ratio) {
    ok(ratio >= 4.5, key + ' contrast ' + ratio);
    results[key] = Math.min(results[key] ?? Infinity, ratio);
  }
  const link = root.querySelector('.cm-attachment-link');
  const style = getComputedStyle(link);
  measure('chip', contrast(style.color, style.backgroundColor));
  const reduce = matchMedia('(prefers-reduced-motion: reduce)').matches;
  ok(style.transitionDuration === (reduce ? '0s' : '0.16s, 0.16s'), 'attachment motion');
  ok(!root.querySelector('.cm-code-line.cm-note-heading') && root.querySelectorAll('.cm-note-heading').length === 7,
    'Setext or code heading');
  for (let i = 0; i < 6; i++) {
    const selector = '.cm-note-heading-' + (i + 1);
    const line = root.querySelector(selector), mark = line.querySelector('.tok-meta');
    const before = mark.getBoundingClientRect(), normal = getComputedStyle(mark);
    const scale = parseFloat(normal.fontSize) / parseFloat(getComputedStyle(line).fontSize);
    ok(normal.fontWeight === '400' && Math.abs(scale - (i < 4 ? 0.78 : 0.85)) < 0.001 &&
      before.width > 0 && mark.textContent === '#'.repeat(i + 1), 'heading prefix ' + i);
    measure('normal', contrast(normal.color, paper));
    editor.dispatch({ selection: { anchor: editor.state.doc.line(i + 2).from } });
    const active = root.querySelector(selector + '.cm-activeLine'), prefix = active.querySelector('.tok-meta');
    const after = prefix.getBoundingClientRect();
    ok(getComputedStyle(prefix).fontWeight === '500' && Math.abs(before.right - after.right) < 0.5,
      'heading prefix moved ' + i);
    const bg = getComputedStyle(active, '::before').backgroundColor;
    measure('active', contrast(getComputedStyle(prefix).color, bg, paper));
    measure('title', contrast(getComputedStyle(active).color, bg, paper));
  }
  ok(editor.state.doc.toString() === doc, 'heading text changed');
  if (innerWidth === 300) {
    const long = file.replace('Train ticket', '京都の旅 Train ticket '.repeat(8));
    for (const size of [14, 32]) {
      window.setEditorTypography('', size, { attachmentNames: true });
      load({ trip: '# ' + long + '\n' + long });
      const scroller = view().scrollDOM;
      ok(scroller.scrollWidth <= scroller.clientWidth, 'long filename overflow ' + size);
    }
    window.setEditorTypography('', 14, { attachmentNames: false });
  }
  return results;
}
