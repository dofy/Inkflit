import assert from 'node:assert/strict';
import test from 'node:test';
import { EditorState } from '@codemirror/state';
import { history, undo, undoDepth } from '@codemirror/commands';
import { app } from '../web/app.js';
import { analyze } from '../web/features.js';
import { blockProtection } from '../web/block-protection.js';
import { environmentEditor, syncEnvironmentVimMode } from '../web/environment-view.js';
import { listPasteRules } from '../web/list-editing.js';
import { formatCurrentNote, planNoteFormat, previewNoteFormat } from '../web/note-format.js';

test('formats math spacing without changing results, literals or comments', async () => {
  const before = [
    'math: Trip', 'price : 2e-3+3', 'sin(30 deg )=', '50 km/2h to km/minute=',
    'max( price, -1 )=', '6 in  to cm=', '10USD to CNY=', '2× ( 3 +4 ) =',
    '//  leave   alone', 'draft  text', '1+ =',
  ].join('\n');
  const state = EditorState.create({ doc: before });
  const changes = await planNoteFormat(state.doc, 'spaces2');
  const after = state.update({ changes }).newDoc.toString();
  assert.equal(after, [
    'math: Trip', 'price: 2e-3 + 3', 'sin(30 deg) =', '50 km / 2 h to km / minute =',
    'max(price, -1) =', '6 in to cm =', '10 USD to CNY =', '2 × (3 + 4) =',
    '//  leave   alone', 'draft  text', '1+ =',
  ].join('\n'));
  const rates = { values: { USD: 1, CNY: 7.1 } };
  assert.deepEqual(analyze(after, rates).results.map(row => row.text), analyze(before, rates).results.map(row => row.text));
});

test('Vim Normal formats hidden env entries and embedded code in one undo step', async () => {
  const value = '" a:b=c # 注释 "  \t';
  const rows = [
    ['env: Local settings', 'env: Local settings'],
    ['\t export  APP.URL \t:  ' + value, '\t export  APP.URL=' + value],
    ['TOKEN = abc==#tag', 'TOKEN=abc==#tag'],
    ['```ts', '```ts'], ['count =  42', 'count = 42;'], ['```', '```'],
    ['EMPTY:\t', 'EMPTY='],
    ['TOKEN: repeated', 'TOKEN=repeated'],
    ['ALREADY=unchanged', 'ALREADY=unchanged'],
    ['# EXAMPLE: text', '# EXAMPLE: text'], ['', ''], ['unfinished line', 'unfinished line'],
  ];
  const original = rows.map(([before]) => before).join('\n');
  const expected = rows.map(([, after]) => after).join('\n');
  const view = {
    state: EditorState.create({ doc: original, extensions: [history(), environmentEditor, blockProtection] }),
    dispatch(spec) { this.state = this.state.update(spec).state; },
  };
  syncEnvironmentVimMode(view, 'normal');
  app.editor = view;
  try {
    assert.equal(await formatCurrentNote(), true);
    assert.equal(view.state.doc.toString(), expected);
    assert.equal(await formatCurrentNote(), false);
    assert.equal(undoDepth(view.state), 1);
    assert.equal(undo({ state: view.state, dispatch: spec => view.dispatch(spec) }), true);
    assert.equal(view.state.doc.toString(), original);
  } finally { app.editor = null; }
});

test('formats env blocks and fences only in their own scopes and preserves line endings', async () => {
  const before = 'list: Tasks\r\nPLAIN : leave\r\n:::inkflit env\nBLOCK : value\r\n:::end\r\n  ~~~env\r\n  FENCED = a:b=c\r\n  ~~~\r\n~~~text\r\nCODE : leave\r\n~~~\r\n';
  const preview = await previewNoteFormat(before, 'spaces2');
  assert.equal(preview.content, before.replace('BLOCK : ', 'BLOCK=').replace('FENCED = ', 'FENCED='));
  assert.equal(await previewNoteFormat(preview.content, 'spaces2'), null);
});

test('formats fenced and native code independently of surrounding env entries', async () => {
  const before = [
    'env', 'TOKEN : sample:a=b', '', '```ts', 'const    dasdf=83', 'dasdf =  84', '```',
    ':::inkflit code json', '{"port":83}', ':::end', 'PATH = /a:b', '',
    '~~~python', 'example  =  42', '~~~',
  ].join('\n');
  const after = [
    'env', 'TOKEN=sample:a=b', '', '```ts', 'const dasdf = 83;', 'dasdf = 84;', '```',
    ':::inkflit code json', '{ "port": 83 }', ':::end', 'PATH=/a:b', '',
    '~~~python', 'example  =  42', '~~~',
  ].join('\n');
  const preview = await previewNoteFormat(before, 'spaces2');
  assert.equal(preview.content, after);
  assert.ok(preview.diff.includes('+dasdf = 84;'));
  assert.doesNotMatch(preview.diff, /sample:a=b|\/a:b/);
  assert.equal(await previewNoteFormat(after, 'spaces2'), null);
});

test('formats eligible blocks together using the code preference and one undo step', async () => {
  const source = [
    'Prose  with   spacing', ':::inkflit code ts', 'if(true){', '', 'const x:number=1', '}', ':::end',
    ':::inkflit list', 'root', '      child', ':::end',
    '  ```json', '  {"x":1}', '  ```',
    '```math', 'sin( 30 deg )=', '```',
    '```python', 'print(  1 )', '```',
    '```js', 'const =', '```',
    '```js', 'const x=1',
  ].join('\n');
  const editor = {
    state: EditorState.create({ doc: source, extensions: [history(), blockProtection, listPasteRules] }),
    dispatch(spec) { this.state = this.state.update(spec).state; },
  };
  app.editor = editor; app.codeIndentation = 'spaces4';
  try {
    await formatCurrentNote();
    const formatted = [
      'Prose  with   spacing', ':::inkflit code ts', 'if (true) {', '    const x: number = 1;', '}', ':::end',
      ':::inkflit list', 'root', '      child', ':::end',
      '  ```json', '  { "x": 1 }', '  ```',
      '```math', 'sin(30 deg) =', '```',
      '```python', 'print(  1 )', '```',
      '```js', 'const =', '```',
      '```js', 'const x=1',
    ].join('\n');
    assert.equal(editor.state.doc.toString(), formatted);
    assert.deepEqual(await planNoteFormat(editor.state.doc, 'spaces4'), []);
    assert.equal(undoDepth(editor.state), 1);
    assert.equal(undo({ state: editor.state, dispatch: spec => editor.dispatch(spec) }), true);
    assert.equal(editor.state.doc.toString(), source);
  } finally { app.editor = null; app.codeIndentation = 'spaces2'; }
});

test('all non-code note types format each embedded block identically in the palette and preview', async () => {
  const blocks = [
    ['code ts', 'code:ts example', 'const  n:number=1', 'const n: number = 1;'],
    ['math', 'math', 'n : 1+2', 'n: 1 + 2'],
    ['env', 'env', 'N : "a=b"  ', 'N="a=b"  '],
    ['list', 'list', '    [x]  keep   spaces', '    [x]  keep   spaces'],
    ['sum', 'sum', 'Coffee   2.00', 'Coffee   2.00'],
    ['avg', 'avg', 'Test    3.00', 'Test    3.00'],
    ['count', 'count', ' a  b ', ' a  b '],
  ];
  for (const [header, body, formatted] of [
    ['Mixed notes', 'Text   here', 'Text   here'],
    ['list: Tasks', '    child', '    child'],
    ['sum', 'Coffee   12', 'Coffee   12'], ['avg', '  2.00', '  2.00'],
    ['count', 'a   b', 'a   b'], ['math: Trip', '1+1=', '1 + 1 ='],
    ['env: Project', 'TOKEN : private-value', 'TOKEN=private-value'],
  ]) {
    const original = [header, body], expected = [header, formatted];
    for (const [type, language, input, output] of blocks) {
      for (const [open, close] of [[`:::inkflit ${type}`, ':::end'], [`~~~${language}`, '~~~']]) {
        original.push(open, input, close, body);
        expected.push(open, output, close, formatted);
      }
    }
    const source = original.join('\n'), result = expected.join('\n');
    const preview = await previewNoteFormat(source, 'spaces4');
    assert.equal(preview.content, result, header);
    assert.doesNotMatch(preview.diff, /a=b|private-value/);
    const editor = {
      state: EditorState.create({doc:source, extensions:[history(), blockProtection, listPasteRules, environmentEditor]}),
      dispatch(spec) { this.state = this.state.update(spec).state; },
    };
    app.editor = editor;
    try {
      syncEnvironmentVimMode(editor, 'normal');
      assert.equal(await formatCurrentNote(), true);
      assert.equal(editor.state.doc.toString(), result, header);
      assert.equal(await formatCurrentNote(), false);
      assert.equal(undo({state:editor.state, dispatch:spec=>editor.dispatch(spec)}), true);
      assert.equal(editor.state.doc.toString(), source, header);
    } finally { app.editor = null; }
  }
});

test('supported code languages produce the same body in a code page, native block and fence', async () => {
  for (const [language, input] of [
    ['JS', 'const  x=1'], ['jsx', 'const a=<p> x </p>'], ['ts', 'let a:number=1'],
    ['tsx', 'const a=<b>x</b>'], ['json', '{"a":1}'], ['jsonc', '{"a":1,}'],
    ['html', '<div a = "b">hello</div>'], ['css', 'a{color:red}'], ['scss', '$x:red; a{color:$x}'],
    ['less', '@x:red; a{color:@x}'], ['mkd', '#    Title'], ['yaml', 'x: [1,2]'],
  ]) {
    const page = await previewNoteFormat(`code ${language}: Example\n${input}`, 'spaces2');
    assert.ok(page, language);
    const body = page.content.slice(page.content.indexOf('\n') + 1);
    for (const [open, close] of [[`:::inkflit code ${language}`, ':::end'], [`~~~code:${language} title`, '~~~']]) {
      const preview = await previewNoteFormat([open, input, close].join('\n'), 'spaces2');
      assert.equal(preview.content, [open, body, close].join('\n'), language);
      assert.equal(await previewNoteFormat(preview.content, 'spaces2'), null);
    }
  }
  assert.equal(await previewNoteFormat('code\n~~~env\nKEY : value\n~~~', 'spaces2'), null);
});

test('unfinished blocks are left for editing in every note mode', async () => {
  for (const header of ['Plain', 'list', 'sum', 'avg', 'count', 'math', 'env']) {
    for (const [open, input] of [[':::inkflit math', 'a : 1+2'], ['~~~env', 'A : x'], ['~~~ts', 'a =  42']]) {
      assert.equal(await previewNoteFormat([header, open, input].join('\n')), null, header + ' / ' + open);
    }
  }
});

test('does not apply a format computed for an older document', async () => {
  const editor = {
    state: EditorState.create({ doc: 'code js\nconst x=1' }),
    dispatch() { assert.fail('the formatter overwrote a newer edit'); },
  };
  app.editor = editor;
  try {
    const formatting = formatCurrentNote();
    editor.state = editor.state.update({ changes: { from: editor.state.doc.length, insert: '0' } }).state;
    await formatting;
  } finally { app.editor = null; }
});

test('format preview describes only the affected lines and preserves stored line endings', async () => {
  const before = 'Prose  stays\r\n:::inkflit code js\r\nif(true){f(1)}\r\n:::end\r\n:::inkflit math\r\n3+4=\r\n:::end';
  const after = 'Prose  stays\r\n:::inkflit code js\r\nif (true) {\r\n  f(1);\r\n}\r\n:::end\r\n:::inkflit math\r\n3 + 4 =\r\n:::end';
  const preview = await previewNoteFormat(before, 'spaces2');
  assert.equal(preview.content, after);
  assert.equal(preview.diff, [
    '--- before', '+++ after',
    '@@ -3,1 +3,3 @@', '-if(true){f(1)}', '+if (true) {', '+  f(1);', '+}',
    '@@ -6,1 +8,1 @@', '-3+4=', '+3 + 4 =', ''
  ].join('\n'));
  assert.equal(await previewNoteFormat(after, 'spaces2'), null);
  const noFinalNewline = await previewNoteFormat('math\n1+2=', 'spaces2');
  assert.match(noFinalNewline.diff, /-1\+2=\n\\ No newline at end of file\n\+1 \+ 2 =\n\\ No newline at end of file/);
});
