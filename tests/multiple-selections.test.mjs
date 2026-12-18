import test from 'node:test';
import assert from 'node:assert/strict';
import { EditorSelection, EditorState } from '@codemirror/state';
import { history, undo, undoDepth } from '@codemirror/commands';
import { CompletionContext } from '@codemirror/autocomplete';
import { markdown } from '@codemirror/lang-markdown';
import { Strikethrough } from '@lezer/markdown';
import { app } from '../web/app.js';
import { runCommand, runShortcut } from '../web/commands.js';
import { blockProtection, visibleCopiedText } from '../web/block-protection.js';
import { currentBlockScope, trySlash } from '../web/block-menu.js';
import { plainEnterAfterList, prepareVimKey } from '../web/editor-view.js';
import { markdownBlockMarkers } from '../web/features.js';
import { planListIndent, checklistPrefixProtection, listPasteRules } from '../web/list-editing.js';
import { planCodeEdit } from '../web/code-editing.js';
import { applySnippet, snippetCompletions, snippets } from '../web/snippet-completion.js';
import { scriptRanges, scriptTransaction } from '../web/text-scripts.js';

const selection = (...pairs) => EditorSelection.create(
  pairs.map(([anchor, head = anchor]) => EditorSelection.range(anchor, head)), pairs.length - 1);

function editor(doc, ...ranges) {
  const state = EditorState.create({ doc, selection:selection(...ranges),
    extensions:[history(), EditorState.allowMultipleSelections.of(true), blockProtection, checklistPrefixProtection,
      listPasteRules, markdown({ extensions:[markdownBlockMarkers, Strikethrough] })] });
  const view = { state, hasFocus:true, focus(){}, dispatch: spec => { view.state = spec.state ?? view.state.update(spec).state; } };
  app.editor = view;
  return view;
}

function checkEdit(view, action, expected) {
  const { doc, selection } = view.state;
  action();
  assert.equal(view.state.doc.toString(), expected);
  assert.equal(view.state.selection.mainIndex, selection.mainIndex);
  assert.equal(view.state.selection.ranges.length, selection.ranges.length);
  if (selection.main.anchor > selection.main.head) assert.ok(view.state.selection.main.anchor > view.state.selection.main.head);
  assert.equal(undoDepth(view.state), 1);
  assert.ok(undo(view));
  assert.ok(view.state.doc.eq(doc));
  assert.ok(view.state.selection.eq(selection));
}

test('toggle each task once, including shared lines, and reject mixed contexts', () => {
  const view = editor('list\none\n[ ] two', [5], [7], [16,13]);
  checkEdit(view, () => runCommand('toggle-task'), 'list\n[x] one\n[x] two');
  const md = editor('- [ ] one\n- [x] two', [6], [19,16]);
  checkEdit(md, () => runCommand('toggle-task'), '- [x] one\n- [ ] two');
  const mixed = editor('plain\n- [ ] item', [1], [14]);
  assert.equal(runCommand('toggle-task'), false);
  assert.ok(runShortcut({key:'Enter', metaKey:true}, 'after-menu'), 'do not fall through to insertBlankLine');
  assert.equal(undoDepth(mixed.state), 0);
});

test('script results stay in document order when the last range is the backwards primary', () => {
  const view = editor('one two three', [0,3], [5], [13,8]);
  checkEdit(view, () => {
    view.dispatch(scriptTransaction(view.state, scriptRanges(view.state), ['ONE','!','THREE']));
    assert.equal(view.state.selection.main.head, 9);
  }, 'ONE t!wo THREE');
});

for (const [command, marker] of [['bold','**'], ['italic','*'], ['strike','~~']]) {
  test(command + ' handles backwards selections, a caret and shared delimiters', () => {
    const view = editor('one two xyz', [0,3], [5], [11,8]);
    checkEdit(view, () => {
      runCommand('markdown-' + command);
      assert.equal(view.state.selection.ranges[1].from, 5 + 3 * marker.length);
    }, marker+'one'+marker+' t'+marker+marker+'wo '+marker+'xyz'+marker);
    const shared = editor(marker+'one two'+marker, [marker.length+1], [marker.length+5]);
    checkEdit(shared, () => runCommand('markdown-' + command), 'one two');
    const mixed = editor('one ' + '\x60code\x60', [0,3], [6]);
    assert.equal(runCommand('markdown-' + command), false);
    assert.equal(undoDepth(mixed.state), 0);
  });
}

test('line styles and comments deduplicate lines and do not partially comment mixed code and text', () => {
  const view = editor('one\ntwo', [0], [2], [7,4]);
  checkEdit(view, () => runCommand('markdown-bullet'), '- one\n- two');
  checkEdit(view, () => runCommand('toggle-comment'), '// one\n// two');
  const code = editor('code python\none\ntwo', [12], [14], [19,16]);
  checkEdit(code, () => runCommand('toggle-comment'), 'code python\n# one\n# two');
  const blocks = ':::inkflit code sql\none\n:::end\n:::inkflit code python\ntwo\n:::end';
  const two = blocks.indexOf('two');
  const separate = editor(blocks, [blocks.indexOf('one')], [two+3,two]);
  checkEdit(separate, () => runCommand('toggle-comment'), blocks.replace('one','-- one').replace('two','# two'));
  const mixed = editor('one\n:::inkflit code js\ntwo\n:::end', [0,2], [24]);
  runCommand('toggle-comment');
  assert.equal(undoDepth(mixed.state), 0);
});

test('Tab treats a checklist subtree as one unit and refuses a partial shift', () => {
  const view = editor('list\nroot\none\n  kid\ntwo', [11], [18], [23,20]);
  checkEdit(view, () => view.dispatch(planListIndent(view.state, 'Tab')), 'list\nroot\n  one\n    kid\n  two');
  const invalid = editor('list\nroot\none', [6], [11]);
  invalid.dispatch(planListIndent(invalid.state, 'Tab'));
  assert.equal(undoDepth(invalid.state), 0);
  const mixed = editor('one\n:::inkflit list\nroot\ntwo\n:::end', [1], [26]);
  mixed.dispatch(planListIndent(mixed.state, 'Tab'));
  assert.equal(undoDepth(mixed.state), 0);
});

test('code indentation handles each selected line once using the configured unit', () => {
  const view = editor('code js\none\ntwo', [8], [10], [15,12]);
  checkEdit(view, () => view.dispatch(planCodeEdit(view.state, 'Tab', { indentation:'tabs' })), 'code js\n\tone\n\ttwo');
  const back = editor('code js\n    one\n    two', [13], [23,20]);
  checkEdit(back, () => back.dispatch(planCodeEdit(back.state, 'Shift-Tab', { indentation:'spaces4' })), 'code js\none\ntwo');
  const mixed = editor('a\n:::inkflit code js\nb\n:::end', [0], [21]);
  mixed.dispatch(planCodeEdit(mixed.state, 'Tab'));
  assert.equal(undoDepth(mixed.state), 0);
});

test('block deletion and insertion never silently choose the main block', () => {
  const doc = 'text\n:::inkflit code js\naaa\nbbb\n:::end';
  for (const start of [1, doc.indexOf('aaa')]) {
    const view = editor(doc, [start], [31,29]);
    assert.equal(currentBlockScope(view.state), null);
    for (const id of ['insert-block', 'change-block', 'delete-block', 'code-language', 'insert-line-above']) {
      assert.equal(runCommand(id), false, id);
    }
    assert.ok(runShortcut({ key:'d', metaKey:true, shiftKey:true }, 'before-menu'));
    assert.equal(view.state.doc.toString(), doc);
  }
  assert.equal(trySlash({ key:'/' }, editor('\n\n', [0], [2])), false);
});

test('⌘C never substitutes a whole code or environment block for multiple selections', () => {
  const sent = [];
  globalThis.window = { webkit:{ messageHandlers:{ inkflit:{ postMessage:message => sent.push(message) } } } };
  try {
    for (const mode of ['code js', 'env']) {
      const doc = mode+'\nabc\ndef', end = doc.length;
      const view = editor(doc, [end-7,end-5], [end]);
      assert.equal(runShortcut({key:'c', metaKey:true}, 'main'), false);
      assert.equal(runCommand('copy-code-block'), false);
      assert.equal(visibleCopiedText('ab', view.state), 'ab');
      editor(doc, [end-6], [end-1]);
      assert.equal(runCommand('copy-code-block'), false);
      assert.equal(runShortcut({key:'c', metaKey:true}, 'main'), true);
      assert.equal(sent.length, 0);
    }
    editor('code js\nabc\ndef', [9]);
    assert.ok(runShortcut({key:'c', metaKey:true}, 'main'));
    assert.equal(sent[0].content, 'abc\ndef');
  } finally { delete globalThis.window; }
});

test('snippet suggestions and previously opened completions cannot replace only the main range', () => {
  const view = editor('one\n@date', [0,2], [9]);
  assert.equal(snippetCompletions(new CompletionContext(view.state, 9, true)), null);
  let calls = 0;
  applySnippet(view, { expand() { calls++; return 'expanded'; } }, 4, 9);
  assert.equal(calls, 0);
  assert.equal(view.state.doc.toString(), 'one\n@date');
});

test('a pending snippet cannot expand after another cursor is added', async () => {
  const view = editor('abc\n@date', [9]);
  view.state = EditorState.create({doc:view.state.doc, selection:view.state.selection,
    extensions:[EditorState.allowMultipleSelections.of(true), snippets]});
  view.dom = {isConnected:true};
  applySnippet(view, {expand:() => Promise.resolve('expanded')}, 4, 9);
  view.dispatch({selection:selection([1],[9])});
  await Promise.resolve();
  assert.equal(view.state.doc.toString(), 'abc\n@date');
  assert.equal(view.state.selection.mainIndex, 1);
});

test('all carets leave marker lines, preserving the backwards main range and blocking partial edits', () => {
  const doc = 'a\n:::inkflit sum\n12\n:::end\nxyz';
  const view = editor(doc, [0]);
  view.dispatch({selection:selection([4], [22], [30,28])});
  assert.deepEqual(scriptRanges(view.state), [{from:17,to:17},{from:18,to:18},{from:28,to:30}]);
  assert.equal(view.state.selection.main.head, 28);
  view.dispatch({changes:[{from:4, insert:'x'}, {from:29, insert:'y'}], userEvent:'input.type'});
  assert.equal(view.state.doc.toString(), doc);
  assert.equal(view.state.selection.ranges.length, 3);
  const whole = editor(doc.slice(2), [15], [26]);
  whole.dispatch(scriptTransaction(whole.state, scriptRanges(whole.state), [doc.slice(2).replace('xyz', 'abc')]));
  assert.ok(whole.state.selection.ranges.every(r => ![1,3].includes(whole.state.doc.lineAt(r.head).number)));
  const list = editor('list\n[ ] one\ntwo', [9], [14]);
  list.dispatch({changes:[{from:8,to:9},{from:13,to:14}], userEvent:'delete.backward'});
  assert.equal(list.state.doc.toString(), 'list\n[ ] one\ntwo');
});

test('plain Enter replaces all ranges without continuing a Markdown list in math mode', () => {
  const view = editor('math\n1. 2\n3. 4', [9], [14,13]);
  view.dispatch(plainEnterAfterList(view.state));
  assert.equal(view.state.doc.toString(), 'math\n1. 2\n\n3. \n');
  assert.equal(view.state.selection.ranges.length, 2);
  assert.ok(undo(view));
  assert.equal(view.state.doc.toString(), 'math\n1. 2\n3. 4');
});

test('Vim Normal narrows to the original backwards primary before an operator, except for native block mode', () => {
  const view = editor('abc def', [1], [7,4]);
  const original = view.state.selection;
  prepareVimKey(view, {visualBlock:true}, {key:'d'});
  prepareVimKey(view, {}, {key:'r', metaKey:true, shiftKey:true});
  prepareVimKey(view, {}, {key:'b', metaKey:true, shiftKey:true});
  prepareVimKey(view, {}, {key:'x', isComposing:true});
  assert.ok(view.state.selection.eq(original));
  prepareVimKey(view, {}, {key:'d'});
  assert.ok(view.state.selection.eq(original.asSingle()));
  assert.equal(view.state.selection.main.head, 4);
  assert.equal(undoDepth(view.state), 0);
  view.dispatch({selection:original});
  prepareVimKey(view, {}, {key:'r', ctrlKey:true});
  assert.ok(view.state.selection.eq(original.asSingle()), 'Vim redo runs once, not once per selection');
});

test('Vim Insert keeps all carets when entering and typing, including mixed replacement and undo', () => {
  const view = editor('abc def', [1], [5]);
  prepareVimKey(view, {}, {key:'i'});
  assert.equal(view.state.selection.ranges.length, 2);
  for (const pairs of [[[1], [5]], [[0,2], [5]]]) {
    view.dispatch({selection:selection(...pairs)});
    const before = view.state.selection;
    prepareVimKey(view, {insertMode:true}, {key:'x'});
    assert.ok(view.state.selection.eq(before));
    checkEdit(view, () => view.dispatch({...view.state.replaceSelection('x'), userEvent:'input.type'}),
      pairs[0].length === 1 ? 'axbc dxef' : 'xc dxef');
  }
});
