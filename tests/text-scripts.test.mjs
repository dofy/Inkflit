import test from 'node:test';
import assert from 'node:assert/strict';
import { EditorState, EditorSelection } from '@codemirror/state';
import { history, undo, redo, undoDepth } from '@codemirror/commands';
import { blockProtection } from '../web/block-protection.js';
import { scriptRanges, scriptTransaction } from '../web/text-scripts.js';
import { availableCommands, commandShortcut } from '../web/commands.js';
import { rankCommands } from '../web/command-palette.js';

const stateFor = (doc, ranges) => EditorState.create({
  doc, selection: EditorSelection.create(ranges.map(([from, to = from]) => EditorSelection.range(from, to))),
  extensions: [EditorState.allowMultipleSelections.of(true), history(), blockProtection],
});

test('whole document still carries real UTF-16 carets and accepts one insert result', () => {
  const state = stateFor('😀ABC', [[2], [4]]);
  const ranges = scriptRanges(state);
  assert.deepEqual(ranges, [{ from: 2, to: 2 }, { from: 4, to: 4 }]);
  assert.equal(state.update(scriptTransaction(state, ranges, ['😀!ABC'])).newDoc.toString(), '😀!ABC');
  assert.throws(() => scriptTransaction(state, [], ['oops']));
  assert.throws(() => scriptTransaction(state, ranges, ['a', 'b']));
});

test('mixed selections including empty replacements use result order and one isolated history event', () => {
  let state = stateFor('😀aBcd', [[2, 3], [4], [5, 6]]);
  const ranges = scriptRanges(state);
  const dispatch = tr => { state = tr.state; };
  const target = { get state() { return state; }, dispatch };
  dispatch(state.update({changes:{from:6, insert:'!'}, userEvent:'input.type'}));
  dispatch(state.update(scriptTransaction(state, ranges, ['A', '界', ''])));
  assert.equal(state.doc.toString(), '😀AB界c!');
  assert.equal(undoDepth(state), 2);
  assert.ok(undo(target));
  assert.equal(state.doc.toString(), '😀aBcd!');
  assert.ok(redo(target));
  assert.equal(state.doc.toString(), '😀AB界c!');
  assert.ok(undo(target));
  assert.ok(undo(target));
  assert.equal(state.doc.toString(), '😀aBcd');
});

test('protect every marker in the final document, including across selection boundaries', () => {
  const doc = 'A\n:::inkflit sum\n12\n:::end\nB';
  const state = stateFor(doc, [[0]]);
  for (const after of [doc.toUpperCase(), doc.replace('sum', 'avg'), doc.replace('\n:::', ':::'),
    doc.replace(':::end',''), doc + '\n:::end', doc.replace(':::end',':::end '),
    '\u001eInkflit encrypted note v1\n' + doc]) {
    assert.throws(() => scriptTransaction(state, scriptRanges(state), [after]));
  }
  const valid = doc.replace('12', '24');
  assert.equal(state.update(scriptTransaction(state, scriptRanges(state), [valid])).newDoc.toString(), valid);
  const join = stateFor('a::Xnd\nabc', [[0, 1], [3, 4]]);
  assert.throws(() => scriptTransaction(join, scriptRanges(join), [':', 'e']));
  assert.throws(() => scriptTransaction(state, [{ from: 1, to: 3 }], ['x']));
  assert.throws(() => scriptTransaction(state, [{ from: 4, to: 7 }], ['z']));
});

test('palette bindings are unique and do not shadow Bold, redo, or normal commands', () => {
  const commands = availableCommands({includeUnavailable:true});
  for (const [key, id] of [['B', 'text-scripts'], ['R', 'repeat-text-script']]) {
    const event = { metaKey:true, key, code:'Key' + key, shiftKey:true };
    assert.equal(commandShortcut(event, 'palette')?.id, id);
    assert.equal(commandShortcut({...event, altKey:true}, 'palette'), null);
    assert.equal(commandShortcut({...event, shiftKey:false}, 'palette'), null);
    assert.deepEqual(commands.filter(c => c.shortcut === '⌘⇧' + key).map(c => c.id), [id]);
    for (const phase of ['main','early','after-menu','before-menu']) assert.equal(commandShortcut(event, phase), null);
  }
  assert.equal(commandShortcut({metaKey:true, key:'b'}, 'after-menu').id, 'markdown-bold');
  assert.equal(commandShortcut({metaKey:true, shiftKey:true, key:'z'}, 'palette'), null);
  assert.deepEqual(rankCommands([{id:'script.a'}, {id:'script.b'}], ['other','script.b']).map(c=>c.id), ['script.b', 'script.a']);
});
