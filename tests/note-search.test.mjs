import test from 'node:test';
import assert from 'node:assert/strict';
import { lang, setLanguage, t } from '../web/i18n.js';
import { searchNotes, notePreview, noteRows } from '../web/note-search.js';
test('search finds all notes in order and returns editable source offsets',()=>{
  const notes=[{id:'1',content:'First\nChinese 中文'},{id:'2',content:'hello\nCHINESE text'},{id:'3',content:'unrelated'}];
  const result=searchNotes(notes,'chinese');
  assert.deepEqual(result.map(x=>[x.id,x.index]),[['1',1],['2',2]]);
  for(const item of result) assert.equal(notes[item.index-1].content.slice(item.at,item.at+item.length).toLowerCase(),'chinese');
  assert.equal(searchNotes(notes,'中文')[0].id,'1');
  assert.deepEqual(searchNotes(notes,'  '),[]);
});
test('search treats query as literal, including regex punctuation',()=>{
  const notes=[{id:'1',content:'Price (USD) [20] + 3'}, {id:'2',content:'Price USD 20'}];
  assert.deepEqual(searchNotes(notes,'[20]').map(x=>x.id),['1']);
  assert.deepEqual(searchNotes(notes,'(USD)').map(x=>x.id),['1']);
});
test('search and previews exclude hidden feature markers but include their content',()=>{
  const note={id:'1',content:':::inkflit code javascript\nconst code = 2;\n:::end\nbody'};
  assert.equal(notePreview(note.content),'const code = 2;');
  assert.deepEqual(searchNotes([note],'inkflit'),[]);
  const match=searchNotes([note],'code')[0];
  assert.equal(note.content.slice(match.at,match.at+match.length),'code');
  assert.ok(match.at>note.content.indexOf('\n'));
  assert.equal(notePreview(':::inkflit list\n\n:::end'),'');
});

test('environment previews mask values and preserve editable search offsets', () => {
  const note = {id:'env', content:':::inkflit env\n  export KEY = demo:a=b  \n:::end\nKEY = public'};
  assert.equal(notePreview(note.content), '  export KEY = ******');
  const [hit] = searchNotes([note], 'key');
  assert.equal(hit.snippet, '  export KEY = ******');
  assert.equal(hit.at, note.content.indexOf('KEY'));
  assert.deepEqual(searchNotes([note], 'demo'), []);
  assert.equal(searchNotes([note], 'public')[0].snippet, 'KEY = public');
  assert.equal(searchNotes([{id:'page',content:'ENV: Config\nHOST: example.test'}], 'HOST')[0].snippet, 'HOST: ******');
  const mixed = { id:'page', content:'env\nHOST=masked\n~~~ts\ncount = 42\n~~~\nPORT=masked' };
  assert.equal(searchNotes([mixed], '42')[0].snippet, 'count = 42');
  assert.deepEqual(searchNotes([mixed], 'masked'), []);
});


test('browse selects the active page and never requests a cursor reset', () => {
  const pages = [{id:'a', content:'# First\n\n- [ ] todo'}, {id:'b', content:'# Second\r\nChinese 中文'}];
  const rows = noteRows(pages, 'b', '');
  assert.equal(rows[0].title, 'First');
  assert.equal(rows[0].preview, 'todo');
  assert.equal(rows[1].current, true);
  assert.equal(rows[1].at, null);
  const [hit] = noteRows(pages, 'b', '中文');
  assert.equal(hit.title, 'Second');
  assert.equal(hit.preview.trim(), 'Chinese 中文');
  assert.equal(hit.at, '# Second\nChinese '.length);
  assert.equal(hit.current, false);
});

test('the switcher hides locked content, environment values and managed paths', () => {
  const image = '![sketch.png](../attachments/demo/11111111-2222-3333-4444-555555555555.png)';
  const pages = [{id:'a', content:image}, {id:'b', content:'\u001eInkflit encrypted note v1\nprivate'},
    {id:'c', content:'env: Test\nKEY = private'}, {id:'d', content:':::inkflit env\nHOST='+image+'\n:::end'}];
  const rows = noteRows(pages, 'a', '');
  assert.equal(rows[0].title, 'sketch.png');
  assert.equal(rows[0].file.image, true);
  assert.equal(rows[1].type, 'locked');
  assert.equal(rows[2].preview, 'KEY = ******');
  assert.equal(rows[3].file, undefined);
  assert.doesNotMatch(JSON.stringify(rows), /private|11111111|attachments/);
  assert.deepEqual(noteRows(pages, 'b', '11111111'), []);
  assert.deepEqual(noteRows(pages, 'a', 'private'), []);
  const [hit] = noteRows(pages, 'a', 'sketch');
  assert.equal(hit.at, 2);
  assert.equal(hit.length, 6);
});

test('mixed previews keep escaped filenames and search only visible matches', () => {
  const link = '[report \\[2\\].pdf](../attachments/n/11111111-2222-3333-4444-555555555555.pdf)';
  const content = link + '\n:::inkflit env\nKEY=hidden\n:::end\n' + link + '\nhidden in plain text';
  const notes = [{id:'a', content}];
  assert.equal(noteRows(notes, 'a', '')[0].title, 'report [2].pdf');
  const [result] = searchNotes(notes, 'hidden');
  assert.equal(result.at, content.lastIndexOf('hidden'));
  assert.equal(result.snippet, 'hidden in plain text');
  assert.deepEqual(Object.keys(result).sort(), ['at','id','index','length','snippet']);
  assert.deepEqual(searchNotes(notes, 'attachments'), []);
});

test('a mixed note keeps a clean task preview and literal syntax searches', () => {
  const pages = [{id:'a', content:'# Meeting\nMinutes\n- [ ] export\n:::inkflit sum\n3\n:::end'}];
  assert.equal(noteRows(pages, 'a', '')[0].type, '');
  assert.equal(noteRows(pages, 'a', 'export')[0].preview, 'export');
  assert.equal(noteRows(pages, 'a', '[ ]')[0].preview, '- [ ] export');
});

test('cached picker rows follow edits, masking, selection and language changes', () => {
  const a = {id:'a',content:'env: demo\nFOO=hidden'}, b = {id:'b',content:'demo'};
  const cache = new WeakMap();
  const before = noteRows([a,b], 'b', '', cache);
  const original = cache.get(a);
  assert.equal(before[0].preview, 'FOO=******');
  assert.deepEqual(noteRows([b,a], 'a', 'hidden', cache), []);
  assert.equal(noteRows([b,a], 'a', '', cache)[1].current, true);
  assert.equal(cache.get(a), original);
  a.content = 'New title\nhidden in plain text';
  assert.equal(noteRows([a], 'a', 'hidden', cache)[0].title, 'New title');
  a.content = '\u001eInkflit encrypted note v1\nprivate';
  const language = lang();
  try {
    for (const value of ['en', 'ja', 'zh-Hans']) {
      setLanguage(value);
      assert.equal(noteRows([a], 'a', '', cache)[0].title, t('protection.locked'));
    }
  } finally { setLanguage(language); }
});
