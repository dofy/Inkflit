import {test} from 'node:test';
import editorThemes from '../Resources/EditorThemes.json' with { type: 'json' };
import assert from 'node:assert/strict';
import {filterCommands, rankCommands} from '../web/command-palette.js';
import { app } from '../web/app.js';
import { availableCommands, commandShortcut, commandShortcutLabel, runCommand, updateCommandState } from '../web/commands.js';
import { lang, setLanguage } from '../web/i18n.js';

test('command search matches localized text, aliases and multiple terms',()=>{
 const commands=[{label:'界面主色：海蓝',group:'设置',aliases:['appearance accent theme color','blue']},{label:'关闭 Vim 模式',group:'设置',aliases:['vim mode toggle']}];
 assert.deepEqual(filterCommands(commands,''),commands);
 assert.deepEqual(filterCommands(commands,'BLUE theme'),[commands[0]]);
 assert.deepEqual(filterCommands(commands,'设置 vim'),[commands[1]]);
 assert.deepEqual(filterCommands(commands,'nothing'),[]);
});

test('commands rank by their most recent use even with repeated entries in older history', () => {
  const commands = ['unused-a', 'frequent', 'second-latest', 'latest', 'unused-b', 'older'].map(id => ({ id }));
  const history = ['unavailable', 'latest', 'second-latest', 'older', 'frequent', 'frequent', 'frequent', 'second-latest'];
  assert.deepEqual(rankCommands(commands, history).map(command => command.id),
    ['latest', 'second-latest', 'older', 'frequent', 'unused-a', 'unused-b']);
  assert.deepEqual(rankCommands(commands, ['older', ...history]).map(command => command.id),
    ['older', 'latest', 'second-latest', 'frequent', 'unused-a', 'unused-b']);
  assert.deepEqual(rankCommands(commands, []), commands);
});

test('the update command sends one native check when Sparkle is ready', async () => {
  const { EditorState } = await import('@codemirror/state');
  const messages = [];
  app.editor = { state: EditorState.create() };
  globalThis.window = { webkit: { messageHandlers: { inkflit: { postMessage: message => messages.push(message) } } } };
  try {
    updateCommandState({ 'check-for-updates': 'on' });
    const [command] = filterCommands(availableCommands(), 'check update');
    assert.equal(command.id, 'check-for-updates');
    assert.equal(runCommand(command), true);
    updateCommandState({ 'check-for-updates': 'off' });
    assert.deepEqual(filterCommands(availableCommands(), 'check update'), []);
    assert.equal(runCommand(command), false);
    assert.deepEqual(messages, [{ type: 'command', action: 'check-for-updates' }]);
  } finally {
    updateCommandState({});
    app.editor = null;
    delete globalThis.window;
  }
});

test('palette labels and keyboard lookup share command bindings', () => {
  const event = { metaKey: true, shiftKey: false, key: 'n', code: 'KeyN' };
  const command = commandShortcut(event, 'main');
  assert.equal(command.id, 'new-note');
  assert.equal(availableCommands().find(row => row.id === command.id).shortcut, '⌘N');
  assert.equal(commandShortcut({ ...event, altKey: true }, 'main'), null);
  const first = commandShortcut({ ...event, shiftKey: true, key: '{', code: 'BracketLeft' }, 'main');
  assert.equal(first.id, 'first-note');
  assert.equal(commandShortcutLabel(first.id), '⌘⇧[');
  assert.equal(commandShortcut({ ...event, key: '1', code: 'Digit1' }, 'main').id, 'note-position-1');
  assert.ok(!availableCommands().some(row => row.id === 'note-position-1'));
  assert.equal(commandShortcut({ ...event, key: 'p', code: 'KeyP', shiftKey: true }, 'palette').id, 'open-command-palette');
});

test('note creation and ordering shortcuts point to their searchable palette commands', () => {
  const rows = availableCommands({includeUnavailable: true});
  for (const [key, code, shiftKey, altKey, id, label, query] of [
    ['n', 'KeyN', false, false, 'new-note', '⌘N', 'append note'],
    ['N', 'KeyN', true, false, 'new-note-first', '⌘⇧N', 'prepend note'],
    ['“', 'BracketLeft', false, true, 'move-note-earlier', '⌘⌥[', '排序 前移'],
    ['‘', 'BracketRight', false, true, 'move-note-later', '⌘⌥]', '排序 后移'],
  ]) {
    const event = { key, code, metaKey: true, altKey, shiftKey };
    assert.equal(commandShortcut(event, 'main')?.id, id);
    assert.equal(commandShortcutLabel(id), label);
    assert.deepEqual(filterCommands(rows, query).map(row => row.id), [id]);
  }
});

test('editor font shortcuts accept plus, equals, and minus', () => {
  for (const [key, code, shiftKey, id] of [
    ['=', 'Equal', false, 'increase-editor-font-size'],
    ['+', 'Equal', true, 'increase-editor-font-size'],
    ['+', 'NumpadAdd', false, 'increase-editor-font-size'],
    ['-', 'Minus', false, 'decrease-editor-font-size'],
    ['-', 'NumpadSubtract', false, 'decrease-editor-font-size'],
  ]) {
    const event = { key, code, metaKey: true, shiftKey };
    assert.equal(commandShortcut(event, 'palette')?.id, id);
    assert.equal(commandShortcut({ ...event, altKey: true }, 'palette'), null);
  }
});

test('Markdown and code-language shortcuts each have one binding across command phases', () => {
  const phases = ['early', 'palette', 'before-menu', 'after-menu', 'main'];
  for (const [key, code, shiftKey, altKey, id, label] of [
    ['b', 'KeyB', false, false, 'markdown-bold', '⌘B'],
    ['i', 'KeyI', false, false, 'markdown-italic', '⌘I'],
    ['X', 'KeyX', true, false, 'markdown-strike', '⌘⇧X'],
    ['&', 'Digit7', true, false, 'markdown-ordered', '⌘⇧7'],
    ['*', 'Digit8', true, false, 'markdown-bullet', '⌘⇧8'],
    ['I', 'KeyI', true, false, 'expand-syntax-selection', '⌘⇧I'],
    ['L', 'KeyL', true, false, 'code-language', '⌘⇧L'],
    ['7', 'Digit7', false, false, 'note-position-7', '⌘7'],
    ['8', 'Digit8', false, false, 'note-position-8', '⌘8']
  ]) {
    const event = { key, code, metaKey: true, shiftKey, altKey };
    assert.deepEqual(phases.map(phase => commandShortcut(event, phase)?.id).filter(Boolean), [id]);
    assert.equal(commandShortcutLabel(id), label);
  }
  assert.ok(phases.every(phase => !commandShortcut({ key: 'l', code: 'KeyL', metaKey: true }, phase)));
});

test('the command palette offers every named color theme and keeps background effects retired', () => {
  const theme = availableCommands().find(command => command.id === 'editor-theme');
  assert.deepEqual(theme.children().map(option => option.label), editorThemes.map(theme => theme.name));
  assert.equal(filterCommands([theme], '样式')[0], theme);
  assert.deepEqual(theme.children().map(option => option.themeId), editorThemes.map(theme => theme.id));
  const retired = new Set(['ui-theme','code-theme','color-scheme','note-paper','texture-strength','opacity','blur']);
  assert.ok(availableCommands().every(command => !retired.has(command.id)));
});

test('contextual editor commands appear only where they can run', async () => {
  const { EditorState } = await import('@codemirror/state');
  const visible = id => availableCommands().some(row => row.id === id);
  app.editor = { state: EditorState.create({ doc: 'text' }) };
  try {
    assert.equal(visible('copy-code-block'), false);
    assert.equal(visible('toggle-task'), false);
    app.editor.state = EditorState.create({ doc: '- [ ] task' });
    assert.equal(visible('toggle-task'), true);
    app.editor.state = EditorState.create({ doc: ':::inkflit code js\nhello\n:::end', selection: { anchor: 20 } });
    assert.equal(visible('copy-code-block'), true);
    assert.equal(visible('code-language'), true);
    assert.equal(visible('delete-block'), true);
    app.editor.state = EditorState.create({ doc: 'code js\nhello()' });
    assert.equal(visible('insert-block'), false);
  } finally {
    app.editor = null;
  }
});

test('the hide command is available only when the window is unpinned', async () => {
  const { EditorState } = await import('@codemirror/state');
  const canHide = () => availableCommands().some(row => row.id === 'hide-window');
  app.editor = { state: EditorState.create() };
  try {
    assert.equal(canHide(), true);
    const shortcut = {metaKey: true, shiftKey: true, key: 'T', code: 'KeyT'};
    assert.equal(commandShortcut(shortcut, 'palette').id, 'toggle-window-pin');
    assert.equal(commandShortcutLabel('toggle-window-pin'), '⌘⇧T');
    for (const mode of ['keepOpen', 'alwaysOnTop']) {
      app.windowPinMode = mode;
      assert.equal(canHide(), false);
    }
  } finally {
    app.editor = null;
    app.windowPinMode = 'off';
  }
});

test('holding delete consumes repeats without deleting subsequent pages', async () => {
  const { runShortcut } = await import('../web/commands.js');
  const event = { metaKey: true, key: 'd', repeat: true };
  assert.equal(commandShortcut(event, 'main').id, 'delete-note');
  assert.ok(!commandShortcut(event, 'main').repeat);
  const previous = app.editor;
  try {
    app.editor = {};
    assert.equal(runShortcut(event, 'main'), true);
  } finally { app.editor = previous; }
});
