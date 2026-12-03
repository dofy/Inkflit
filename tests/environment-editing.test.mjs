import {test} from 'node:test';
import assert from 'node:assert/strict';
import {EditorState} from '@codemirror/state';
import {environmentValueForCopy} from '../web/environment.js';
import {environmentEditor, hideEnvironmentValue, syncEnvironmentVimMode} from '../web/environment-view.js';

test('copy value removes one complete quote pair and preserves its literal contents', () => {
  for (const [value, expected] of [
    ['"a=b"', 'a=b'], ["'  hello  '", '  hello  '], ['""', ''], ["''", ''],
    ['"\'x\'"', "'x'"], ['"\\n$NAME\\"ok\\""', '\\n$NAME\\"ok\\"'],
    ["'it\\'s here'", "it\\'s here"], ['"path\\\\"', 'path\\\\'],
  ]) {
    assert.equal(environmentValueForCopy(value), expected);
  }
  for (const literal of ['', 'plain  ', '"', "'unclosed", '"mismatch\'', '"no closing\\"',
    'before"x"', '"a""b"', '"a" + "b"', '"a" # comment', '"a"  ']) {
    assert.equal(environmentValueForCopy(literal), literal);
  }
});

function editor(doc) {
  const view = {
    state: EditorState.create({doc, extensions: environmentEditor}),
    dispatch(spec) { this.state = this.state.update(spec).state; }
  };
  syncEnvironmentVimMode(view, 'normal');
  return view;
}

test('hidden values permit key edits and whole-line deletion, including consecutive rows and EOF', () => {
  const text = 'env\nFIRST = first\nSECOND: second\nTHIRD=third';
  const view = editor(text);
  const {doc} = view.state, first = doc.line(2), second = doc.line(3), last = doc.line(4);
  for (const changes of [
    {from: first.to - 2, to: first.to},
    {from: first.to, insert: '!'},
    {from: first.from + 6, to: first.from + 7}, // the separator
    {from: first.to - 1, to: second.to + 1}, // partial first row plus a whole second row
    {from: first.to, to: second.from, insert: ' '}, // join
    {from: second.from, to: second.to + 1, insert: 'REPLACED=value\n'},
    [{from: first.from, insert: '_'}, {from: last.to - 1, to: last.to}]
  ]) {
    assert.equal(view.state.update({changes}).newDoc.toString(), text);
  }
  assert.equal(view.state.update({changes:{from:first.from,to:first.from+5,insert:'RENAMED'}}).newDoc.line(2).text, 'RENAMED = first');
  assert.equal(view.state.update({changes:{from:first.from,to:last.from}}).newDoc.toString(), 'env\nTHIRD=third');
  assert.equal(view.state.update({changes:{from:second.to,to:last.to}}).newDoc.toString(), text.slice(0,second.to));
  const empty = editor('env\nEMPTY=');
  empty.dispatch({changes:{from:empty.state.doc.length,insert:'\n'}});
  assert.equal(empty.state.doc.toString(), 'env\nEMPTY=\n');
});

test('Insert follows the current row and an explicitly hidden value stays protected until the caret leaves', () => {
  const view = editor('env\nA=one\nB: two');
  const a = view.state.doc.line(2), b = view.state.doc.line(3);
  view.dispatch({selection:{anchor:a.from}});
  syncEnvironmentVimMode(view, 'insert');
  view.dispatch({changes:{from:b.to,insert:'x'}});
  assert.equal(view.state.doc.line(3).text, b.text);
  view.dispatch({changes:{from:a.to,insert:'x'}});
  assert.equal(view.state.doc.line(2).text, 'A=onex');
  hideEnvironmentValue(view);
  view.dispatch({changes:{from:a.to,insert:'y'}});
  assert.equal(view.state.doc.line(2).text, 'A=onex');
  view.dispatch({selection:{anchor:view.state.doc.length}});
  view.dispatch({changes:{from:view.state.doc.length,insert:'x'}});
  assert.equal(view.state.doc.line(3).text, 'B: twox');
  syncEnvironmentVimMode(view, 'normal');
  view.dispatch({changes:{from:view.state.doc.length-1,to:view.state.doc.length}});
  assert.equal(view.state.doc.line(3).text, 'B: twox');
});
