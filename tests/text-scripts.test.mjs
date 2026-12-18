import test from 'node:test';
import assert from 'node:assert/strict';
import { EditorState, EditorSelection } from '@codemirror/state';
import { history, undo, redo, undoDepth } from '@codemirror/commands';
import { blockProtection } from '../web/block-protection.js';
import { scriptRanges, scriptTransaction, scriptTarget, runTextScript, scriptDocumentVersion } from '../web/text-scripts.js';
import { app } from '../web/app.js';
import { availableCommands, commandShortcut } from '../web/commands.js';
import { rankCommands } from '../web/command-palette.js';

const stateFor = (doc, ranges) => EditorState.create({
  doc, selection: EditorSelection.create(ranges.map(([from, to = from]) => EditorSelection.range(from, to))),
  extensions: [EditorState.allowMultipleSelections.of(true), history(), blockProtection, scriptDocumentVersion],
});

test('a palette target never reuses ranges after a script edit with identical updated and save revision', async t => {
  const sent = [], note = { id:'a', content:'abcd', updated:'2026-01-01T00:00:00Z' };
  const toast = { dataset: {}, classList: { add() {} }, matches: () => false };
  app.state = { selected:'a', notes:[note] };
  app.editor = { state:stateFor(note.content, [[0,1], [3]]) };
  globalThis.window = { webkit:{ messageHandlers:{ inkflitTextScripts:{ postMessage: request => { sent.push(request); return 'ok'; } } } } };
  globalThis.document = { getElementById: () => toast };
  t.mock.method(globalThis, 'setTimeout', () => 0);
  try {
    const target = scriptTarget();
    const { state } = app.editor;
    app.editor.state = state.update(scriptTransaction(state, target.ranges, ['X', '!'])).state;
    note.content = app.editor.state.doc.toString();
    await runTextScript('script.example', () => {}, target);
    assert.equal(sent.length, 0);
    assert.ok(toast.textContent);
    const fresh = scriptTarget();
    app.editor.state = app.editor.state.update({selection:{anchor:0}}).state;
    await runTextScript('script.example', () => {}, fresh);
    assert.deepEqual(sent.map(r => r.ranges), [fresh.ranges]);
  } finally {
    app.editor = app.state = null;
    delete globalThis.window;
    delete globalThis.document;
  }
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

test('script settings and reload are distinct localized commands and never run scripts', async () => {
  const { runCommand } = await import('../web/commands.js');
  const { lang, setLanguage } = await import('../web/i18n.js');
  const saved = lang();
  const messages = [];
  const previous = globalThis.window, editor = app.editor;
  app.editor = { state: EditorState.create() };
  globalThis.window = { webkit: { messageHandlers: { inkflit: { postMessage: msg => messages.push(msg) } } } };
  try {
    for (const locale of ['en', 'zh-Hans', 'zh-Hant', 'ja']) {
      setLanguage(locale);
      for (const id of ['snippets', 'manage-scripts', 'reload-scripts']) {
        const command = availableCommands().find(row => row.id === id);
        assert.ok(command && !command.label.startsWith('scripts.'));
        assert.equal(runCommand(command), true);
        assert.deepEqual(messages.pop(), { type: 'command', action: id });
      }
    }
  } finally {
    setLanguage(saved);
    app.editor = editor;
    globalThis.window = previous;
  }
});

test('script diagnostics have four translations and syntax checking is parse-only in the child', async () => {
  const { readFile } = await import('node:fs/promises');
  const source = name => readFile(new URL('../Sources/' + name + '.swift', import.meta.url), 'utf8');
  const { default: translations } = await import('../Resources/Translations.json', { with: { type: 'json' } });
  const reasons = (await source('ScriptFiles')).match(/enum Reason: String, Codable \{ case (.*?) \}/)[1].split(', ');
  for (const reason of reasons) {
    for (const lang of ['en', 'zh-Hans', 'zh-Hant', 'ja']) {
      assert.ok(translations['scripts.issue.' + reason]?.[lang], reason + ' in ' + lang);
    }
  }
  const syntax = await source('ScriptSyntax');
  assert.match(syntax, /JSCheckScriptSyntax/);
  assert.doesNotMatch(syntax, /evaluateScript|JSEvaluateScript|call\(withArguments/);
  assert.match(await source('ScriptRunner'), /files\.executableSource\(request\.script, expectedVersion: request\.expectedVersion\)/);
  assert.match(await source('ScriptFiles'), /entry\.version != expected/);
  assert.doesNotMatch(await source('ScriptActions'), /removeItem|unlink\(/);
  assert.match(await source('TextScriptSettings'), /FileManager\.default\.trashItem/);
});
