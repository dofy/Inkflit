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

function wrappedAttachmentCursor(long) {
  window.setVimEnabled(true);
  for (const [prefix, link, names, from = prefix.length - 1] of [
    ['some ordinary text before ', long, true],
    ['# 京都旅行記 ', long, true],
    ['some ordinary text before ', photo, false],
    [long, photo, true, 0], // Start on the preceding attachment.
  ]) {
    window.setEditorTypography('', 14, { attachmentNames: names });
    const text = prefix + link + ' tail', start = prefix.length, end = start + link.length;
    load({ trip: text });
    window.focusEditor();
    const editor = view(), key = value => press(editor.contentDOM, value);
    const head = () => editor.state.selection.main.head;
    editor.dispatch({ selection: { anchor: from } });
    key('l');
    ok(head() === start, 'Vim reaches the wrapped attachment');

    // At a soft wrap the two sides of the same document position are on different rows.
    const at = editor.coordsAtPos(start, 1), before = editor.coordsAtPos(start, -1);
    const after = editor.coordsAtPos(end, -1);
    const chip = [...editor.contentDOM.querySelectorAll('.cm-attachment-link')].at(-1);
    const bounds = chip.getBoundingClientRect();
    const cursor = editor.dom.querySelector('.cm-fat-cursor').getBoundingClientRect();
    const icon = chip.querySelector('.attachment-icon').getBoundingClientRect();
    ok(before.bottom <= bounds.top, 'fixture must wrap at the attachment');
    ok(Math.abs(at.left - bounds.left) < 1 && at.top >= bounds.top && at.bottom <= bounds.bottom &&
      Math.abs(after.left - bounds.right) < 1, 'caret edges follow the wrapped chip');
    ok(Math.abs(cursor.left - bounds.left) < 1 && cursor.top >= bounds.top && cursor.bottom <= bounds.bottom &&
      Math.abs(cursor.left + cursor.width / 2 - (icon.left + icon.width / 2)) < 1, 'Vim block covers the wrapped icon');
    ok(editor.scrollDOM.scrollWidth <= editor.scrollDOM.clientWidth, 'no cursor overflow');
    key('l');
    ok(head() === end, 'Vim steps past the wrapped attachment');
    key('h');
    ok(head() === start, 'Vim steps back onto the wrapped attachment');
    key('x');
    ok(editor.state.doc.toString() === prefix + ' tail', 'delete only the wrapped attachment');
    key('u');
    ok(editor.state.doc.toString() === text, 'undo restores the wrapped attachment');
  }
  window.setVimEnabled(false);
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
    wrappedAttachmentCursor(long);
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
