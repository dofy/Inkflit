import { check, load, ok, press, step, view, waitFor } from './checks.js';

function themeColor(name) {
  const probe = document.createElement('span');
  probe.style.color = 'var(--ui-' + name + ')';
  document.body.append(probe);
  const result = getComputedStyle(probe).color;
  probe.remove();
  return result;
}

const find = (text) =>
  [...document.querySelectorAll('.cm-content .cm-line')].find((line) => line.textContent.trim() === text);

export async function typography() {
  load({
    first: `// body note
# One
## Two
### Three
#### Four
##### Five
###### Six
:::inkflit list
// list note
List item
:::end
-
:::inkflit code js
// code note
# code heading
:::end`,
  });
  await step(2563, 'headings and annotations', async () => {
    window.focusEditor();
    await waitFor(() => view().dom.classList.contains('cm-focused'), 'focus for annotations');
    const body = find('// body note'), item = find('List item'), dash = find('-');
    const inner = find('// list note'),
      code = find('// code note');
    check(
      2534,
      body.classList.contains('cm-note-comment-body') && body.querySelector('.cm-note-comment-marker'),
      'body annotation',
    );
    check(
      2535,
      [inner, code].every((line) => !line.classList.contains('cm-note-comment-body')),
      'block comment styled as body',
    );
    const sizes = [1, 2, 3, 4, 5, 6].map((n) =>
      parseFloat(getComputedStyle(document.querySelector('.cm-note-heading-' + n)).fontSize),
    );
    check(
      2537,
      sizes.every((size, i) => size > 0 && (!i || size < sizes[i - 1])),
      'heading hierarchy',
    );
    check(2538, !find('# code heading').classList.contains('cm-note-heading'), 'code styled as heading');
    check(
      2540,
      item.querySelector('.list-checkbox') &&
        !item.querySelector('.tok-heading') &&
        !dash.classList.contains('cm-note-heading') &&
        !dash.querySelector('.tok-heading'),
      'dash after checklist',
    );
    for (const line of [item, dash, code]) {
      const style = getComputedStyle(line);
      check(
        2544,
        Math.abs(parseFloat(style.lineHeight) / parseFloat(style.fontSize) - 1.65) <= 0.02,
        'line spacing',
      );
    }
    check(
      2548,
      getComputedStyle(body.querySelector('.cm-note-comment-marker')).color === themeColor('accent'),
      'marker color',
    );
    const active = body.classList.contains('cm-activeLine');
    const probe = document.body.appendChild(document.createElement('span'));
    for (const selected of [false, true]) {
      body.classList.toggle('cm-activeLine', selected);
      probe.style.backgroundColor = 'rgba(var(--ui-bar-rgb), ' + (selected ? 0.9 : 0.65) + ')';
      const style = getComputedStyle(body);
      check(
        2554,
        getComputedStyle(body, '::before').backgroundColor === getComputedStyle(probe).backgroundColor,
        'comment background',
      );
      check(
        2555,
        style.boxShadow === 'none' && parseFloat(style.paddingTop) >= 4 && parseFloat(style.paddingBottom) >= 4,
        'comment spacing or stripe',
      );
    }
    body.classList.toggle('cm-activeLine', active);
    probe.remove();
  });
}

export async function comments() {
  load({
    first: `// first
// second
// third
:::inkflit code js
// code comment
const x = 3;
:::end
// after code
// next
:::inkflit list
// inside list
apple
:::end
// after list`,
  });
  await step(2612, 'comment groups', () => {
    const [a, b, c, d, e, f] = ['first', 'second', 'third', 'after code', 'next', 'after list'].map((s) =>
      find('// ' + s),
    );
    ok(
      [a, b, c, d, e, f].every((line) => line.classList.contains('cm-note-comment-body')),
      'missing body comments',
    );
    check(
      2590,
      ['// inside list', '// code comment'].every(
        (text) => !find(text).classList.contains('cm-note-comment-body'),
      ),
      'feature comment',
    );
    for (const group of [
      [a, b, c],
      [d, e],
    ]) {
      group.forEach((line, index) => {
        const style = getComputedStyle(line),
          first = index === 0,
          last = index === group.length - 1;
        check(
          2594,
          parseFloat(style.borderTopLeftRadius) === (first ? 6 : 0) &&
            parseFloat(style.borderBottomLeftRadius) === (last ? 6 : 0),
          'group corners',
        );
        check(
          2595,
          parseFloat(style.paddingTop) === (first ? 4 : 1) && parseFloat(style.paddingBottom) === (last ? 4 : 1),
          'group padding',
        );
        if (index)
          check(
            2596,
            Math.abs(line.getBoundingClientRect().top - group[index - 1].getBoundingClientRect().bottom) <= 0.5,
            'group gap',
          );
      });
    }
    const single = getComputedStyle(f);
    check(
      2600,
      parseFloat(single.borderTopLeftRadius) === 6 && parseFloat(single.borderBottomLeftRadius) === 6,
      'isolated comment corners',
    );
    const header = document.querySelector('.cm-block-header-line .block-type');
    check(
      2604,
      header && header.getBoundingClientRect().top - c.getBoundingClientRect().bottom >= 8,
      'comment touches header',
    );
    const ends = document.querySelectorAll('.cm-block-end-line .block-end');
    check(
      2606,
      ends.length === 2 &&
        [d, f].every((line, i) => line.getBoundingClientRect().top - ends[i].getBoundingClientRect().bottom >= 8),
      'comment touches block end',
    );
  });
}

export async function cursor() {
  load({ first: 'kilo' });
  const color = themeColor('cursor'),
    paper = themeColor('paper');
  await step(2498, 'cursor on default surface', () => {
    const host = document.createElement('div');
    host.className = 'cm-editor cm-focused';
    const block = document.createElement('div'),
      bar = document.createElement('div');
    block.className = 'cm-fat-cursor';
    block.style.color = 'rgb(1, 2, 3)';
    bar.className = 'cm-cursor';
    host.append(block, bar);
    document.body.append(host);
    const style = getComputedStyle(block);
    check(
      2490,
      style.backgroundColor === color && style.color === paper && getComputedStyle(bar).borderLeftColor === color,
      'focused cursor',
    );
    block.style.color = 'transparent';
    check(2491, style.color === 'rgba(0, 0, 0, 0)', 'partial cursor text');
    host.remove();
  });
  const cursor = () => document.querySelector('#editor .cm-fat-cursor');
  await step(3560, 'Vim block cursor rendered', () => waitFor(cursor, 'missing block cursor'));
  check(3561, getComputedStyle(cursor()).backgroundColor === color, 'Vim block cursor color');
  check(3562, getComputedStyle(cursor()).color === paper, 'Vim cursor text');
  press(view().contentDOM, 'i');
  const bar = () => document.querySelector('.cm-cursorLayer:not(.cm-vimCursorLayer) .cm-cursor-primary');
  await step(3566, 'insert cursor rendered', () => waitFor(bar, 'missing bar'));
  check(3567, getComputedStyle(bar()).borderLeftColor === color, 'insert cursor color');
  press(view().contentDOM, 'Escape');
  press(view().contentDOM, '/');
  const field = document.querySelector('.cm-vim-panel input');
  ok(field && document.activeElement === field, 'Vim search focus');
  ok(document.execCommand('insertText', false, 'k'), 'search input');
  field.dispatchEvent(new KeyboardEvent('keyup', { key: 'k', bubbles: true }));
  const match = () => document.querySelector('.cm-searchMatch');
  const panel = document.querySelector('.cm-panels-bottom'),
    hint = document.querySelector('.cm-vim-panel span[style*="color"]');
  await step(3591, 'Vim search panel and match', () =>
    waitFor(() => panel && hint && match(), 'missing search results'),
  );
  check(3592, getComputedStyle(field).color === themeColor('ink'), 'search text');
  check(3593, getComputedStyle(field).caretColor === color, 'search caret');
  check(3594, getComputedStyle(hint).color === themeColor('muted'), 'search hint');
  check(3595, getComputedStyle(match()).backgroundColor === themeColor('selection'), 'search match');
  check(3596, getComputedStyle(panel).backgroundColor === themeColor('bar'), 'panel background');
  check(3597, field.value === 'k', 'editable search');
}

export async function checklist() {
  load({ first: ':::inkflit list\n[x] alpha beta\n:::end\n\n- [ ] ordinary task\n  continued body' });
  function completed(expected) {
    const marks = [...document.querySelectorAll('#editor .cm-completed-task-text')];
    check(3740, marks.map((part) => part.textContent).join('') === expected, 'completed text');
    for (const mark of marks) {
      const style = getComputedStyle(mark);
      check(
        3744,
        style.textDecorationLine === 'line-through' &&
          +style.opacity === 1 &&
          !mark.querySelector('.task-checkbox'),
        'completed appearance',
      );
    }
  }
  await step(3757, 'completed tasks', async () => {
    await step(3747, 'list item', () => completed('alpha beta'));
    document.querySelector('#editor .task-checkbox[aria-checked="true"]').click();
    await step(3749, 'reopened item', () => completed(''));
    const content = 'list: Today\n[X] parent\n  child\n:::inkflit code js\n[x] literal\n:::end';
    const result = await window.inkflitNotesOperation({ action: 'create', content });
    ok(window.inkflitSelectNote(result.note.id), 'select task');
    await step(3752, 'nested and literal items', () => completed('parent'));
  });
}
