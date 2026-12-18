import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { EditorState, EditorSelection } from '@codemirror/state';
import { scriptRanges, scriptRow, scriptTransaction, listTextScripts } from '../web/text-scripts.js';
import { filterCommands, rankCommands } from '../web/command-palette.js';
import { lang, setLanguage } from '../web/i18n.js';
import { entries, execute, resources, run } from './builtin-runtime.mjs';

const read = file => readFileSync(new URL('../' + file, import.meta.url), 'utf8');
const pretty = value => JSON.stringify(value, null, 2);
const header = { alg: 'example' }, payload = { label: '例😀' };
// Synthetic, deliberately not signed. Only the test caller has Buffer.
const segment = value => Buffer.from(JSON.stringify(value)).toString('base64url');
const sample = [segment(header), segment(payload), 'AA'].join('.');
const verification = 'Signature not verified';
const notice = 'JWT decoded only. Signature not verified.';
const csv = 'name,note,code\n猫,"a,""b""\nc",001\n山,,2';
const table = [{ name: '猫', note: 'a,"b"\nc', code: '001' }, { name: '山', note: '', code: '2' }];
const data = { item: '001', data: [true, null, '水'] };
const yaml = "item: '001'\ndata:\n  - true\n  - null\n  - 水\n";
const identifier = 'HTTPServer café_猫';
const stats = '😀 a\n水\n';
const info = 'Lines 2 · Words (split on whitespace) 3 · Code points 6';

// File -> input, expected output, expected empty-input output (null means
// reject), optional expected information messages.
const cases = {
  Base64Encode: ['你好😀', '5L2g5aW98J+YgA==', ''],
  Base64Decode: ['5L2g5aW98J+YgA==', '你好😀', ''],
  URLEncode: ['猫 +/?', '%E7%8C%AB%20%2B%2F%3F', ''],
  URLDecode: ['%E7%8C%AB%20+%2F%3F', '猫 +/?', ''],
  HTMLEncode: ['<é😀>&"', '&lt;&eacute;&#x1F600;&gt;&amp;&quot;', ''],
  HTMLDecode: ['&lt;&eacute;&#128512;&gt;&amp;&quot;', '<é😀>&"', ''],
  FormatJSON: ['{"雪":[true,null]}', pretty({ 雪: [true, null] }), null],
  MinifyJSON: [' { "雪" : [true, null, " a "] } ', '{"雪":[true,null," a "]}', null],
  SortJSON: ['{"雪":[{"z":2,"a":1},0],"a":3}', pretty({ a: 3, 雪: [{ a: 1, z: 2 }, 0] }), null],
  JSONtoYAML: [JSON.stringify(data), yaml, null],
  YAMLtoJSON: [yaml, pretty(data), null],
  CSVtoJSON: [csv, pretty(table), null],
  JSONtoCSV: [JSON.stringify(table), csv, null],
  MD5: ['你好😀', '56dcab568c0fc000bdfedeb246359476', 'd41d8cd98f00b204e9800998ecf8427e'],
  SHA1: ['你好😀', 'b63375125b2a8390fdc85789a3573e6ce25fcbfa', 'da39a3ee5e6b4b0d3255bfef95601890afd80709'],
  SHA256: ['你好😀', '3fe21f1528f50ff70f66dcc897c54e682d482fb0b40155d0b6b3b90d5dd0c17f',
    'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855'],
  JWTDecode: [sample, pretty({ verification, header, payload }), null, [notice]],
  Uppercase: ['Straße 水', 'STRASSE 水', ''],
  Lowercase: ['ÉCOLE 水', 'école 水', ''],
  CamelCase: [identifier, 'httpServerCafé猫', ''],
  SnakeCase: [identifier, 'http_server_café_猫', ''],
  KebabCase: [identifier, 'http-server-café-猫', ''],
  TitleCase: ['hello, world.\nfoo', 'Hello, World.\nFoo', ''],
  SortLines: ['猫\nb\n\na\n', '\na\nb\n猫\n', ''],
  UniqueLines: ['猫\n\nb\n猫\n\n', '猫\n\nb\n', ''],
  ReverseLines: ['猫\n\nb\n', 'b\n\n猫\n', ''],
  Statistics: [stats, stats, '', [info]],
};

const stateFor = (doc, ranges) => EditorState.create({
  doc, selection: EditorSelection.create(ranges.map(([a, b = a]) => EditorSelection.range(a, b))),
  extensions: [EditorState.allowMultipleSelections.of(true)],
});
function twoSelections(first, last) {
  const doc = '😀' + first + '|' + last + '!';
  return stateFor(doc, [[2, 2 + first.length], [3 + first.length, doc.length - 1]]);
}
function apply(file, state) {
  const ranges = scriptRanges(state);
  const { results, infos, errors } = run(file, state.doc.toString(), ranges);
  assert.deepEqual(errors, []);
  const next = state.update(scriptTransaction(state, ranges, results)).state;
  return { text: next.doc.toString(), infos };
}

test('every top-level entry has an API v1 header, a unique canonical name and an I/O case', () => {
  assert.deepEqual([...entries.keys()].sort(), Object.keys(cases).sort());
  const names = new Set();
  for (const { metadata } of entries.values()) {
    assert.equal(metadata.api, 1);
    assert.ok(metadata.name && metadata.description && metadata.tags);
    names.add(metadata.name);
  }
  assert.equal(names.size, 27);
});

for (const [file, [input, expected, empty, infos = []]] of Object.entries(cases)) {
  test(`${file} on whole text, two selections and empty input`, () => {
    assert.deepEqual(apply(file, stateFor(input, [[1]])), { text: expected, infos });
    assert.deepEqual(apply(file, twoSelections(input, input)), {
      text: '😀' + expected + '|' + expected + '!', infos: [...infos, ...infos],
    });
    const blank = stateFor('', [[0]]);
    if (empty === null) assert.throws(() => apply(file, blank), /Expected|Invalid/);
    else assert.deepEqual(apply(file, blank), {
      text: empty, infos: file === 'Statistics' ? ['Lines 0 · Words (split on whitespace) 0 · Code points 0'] : [],
    });
  });
}

test('Title Case preserves layout, acronyms, mixed case and Unicode spelling in place', () => {
  const before = "  hello,  HTTPServer.\tfoo_BAR!\n\n\técole e\u0301lan—мир 𐐨bc 😀 XML don't";
  const after = "  Hello,  HTTPServer.\tFoo_BAR!\n\n\tÉcole E\u0301lan—Мир 𐐀bc 😀 XML Don't";
  assert.equal(apply('TitleCase', stateFor(before, [[2]])).text, after);
  assert.equal(apply('TitleCase', stateFor('keep hello, world.\nfoo end', [[5, 22]])).text,
    'keep Hello, World.\nFoo end');
  assert.equal(apply('TitleCase', twoSelections(before, 'iOS')).text, '😀' + after + '|IOS!');
  assert.deepEqual(run('TitleCase', ' \t---\r\n  aPI\r\n...').results, [' \t---\r\n  API\r\n...']);
});

test('Statistics counts whitespace-separated runs in CJK text and leaves it intact', () => {
  const text = '你好世界　東京\n汉字\tかな';
  assert.deepEqual(apply('Statistics', stateFor(text, [[0]])), {
    text, infos: ['Lines 2 · Words (split on whitespace) 4 · Code points 13'],
  });
});

const badJSON = ['{"PRIVATE":}', '{"PRIVATE":1,"\\u0050RIVATE":2}', '9007199254740993',
  '1e999', '-0', '1e-999', '0.1234567890123456789', '['.repeat(129) + ']'.repeat(129)];
const rejected = {
  Base64Decode: ['PRIVATE!', 'QQ=', 'QU==', 'wK8=', '7aCA', '/w==', 'Y', 'QQ==QQ=='],
  URLDecode: ['PRIVATE%ZZ', '%ed%a0%80', '%C0%AF'],
  HTMLEncode: ['PRIVATE\u0000'],
  HTMLDecode: ['&PRIVATE;', '&amp', '&#0;', '&#xD800;'],
  FormatJSON: badJSON, MinifyJSON: badJSON, SortJSON: badJSON, JSONtoYAML: badJSON,
  CSVtoJSON: ['PRIVATE', 'a,a\n1,2', 'a,\n1,2', 'a,b\n1', 'a\n1,2', 'a\n"PRIVATE',
    'a\nPR"IVATE', 'a\n"PRIVATE"junk', 'a,b\n1,2\n\n3,4'],
  JSONtoCSV: [...badJSON, '[]', '[{}]', '[{"a":null}]', '[{"a":1},{"b":2}]',
    '[{"PRIVATE":{"a":1}}]', '[{"a":[1]}]', '[{"a":1},{"a":2,"b":3}]', '[{"a":"\\ud800"}]'],
  YAMLtoJSON: [' \n  ', '# PRIVATE\n', 'PRIVATE: [', 'a: 1\na: 2', 'a: 1\n---\nb: 2', 'a: .inf', 'a: .NaN',
    'a: &x [*x]', 'a: &x [1]\nb: [*x,*x]', 'a: 9007199254740993', '? [PRIVATE, b]\n: 1',
    'a: !!js/function "function () { return 1 }"', 'a: !!binary YQ=='],
  JWTDecode: ['PRIVATE', sample + '.extra', sample.slice(0, -1), sample + '=',
    [segment(header), segment(['PRIVATE']), 'AA'].join('.'),
    [segment({}), segment(payload), 'AA'].join('.'),
    [segment(header), 'wK8', 'AA'].join('.')],
};

for (const [file, invalid] of Object.entries(rejected)) {
  test(`${file} rejects malformed or lossy data without echo or partial edits`, () => {
    for (const text of invalid) {
      for (let state of [stateFor(text, [[0]]), twoSelections(cases[file][0], text)]) {
        const before = state.doc.toString();
        assert.throws(() => { state = apply(file, state); }, error => {
          assert.match(error.message, /^(Expected|Invalid|Cannot|Text contains)/);
          assert.doesNotMatch(error.message, /PRIVATE|例|😀/);
          assert.ok(!error.message.includes(sample.split('.')[0]));
          return true;
        });
        assert.equal(state.doc.toString(), before);
      }
    }
  });
}

test('UTF-8, line endings, mixed carets, marker protection and large multi-selection batches', () => {
  assert.deepEqual(run('Base64Decode', '5L2g\n5aW98J+YgA').results, ['你好😀']);
  assert.deepEqual(run('ReverseLines', 'a\r\nb\r\n').results, ['b\r\na\r\n']);
  assert.deepEqual(run('UniqueLines', 'A\ra\rA').results, ['A\ra']);
  assert.equal(apply('Uppercase', stateFor('a猫b', [[0, 1], [2]])).text, 'A猫b');
  assert.throws(() => apply('Uppercase', stateFor(':::inkflit code\nhi\n:::end', [[1]])), /Protected/);
  assert.throws(() => apply('Lowercase', stateFor(':::END', [[3, 6]])), /Protected/);
  const batch = Array.from({ length: 300 }, (_, i) => ({ from: i * 2, to: i * 2 + 1 }));
  assert.deepEqual(run('Base64Encode', 'a '.repeat(300), batch).results, Array(300).fill('YQ=='));
});

test('format conversions preserve identifiers, literal keys, quoted cells and empty strings', () => {
  const output = (file, text) => run(file, text).results[0];
  assert.equal(output('SortJSON', '{"2":0,"10":0}'), '{\n  "10": 0,\n  "2": 0\n}');
  assert.equal(output('MinifyJSON', '[1.00,1e+0,"999999999999999999"]'), '[1,1,"999999999999999999"]');
  assert.equal(output('YAMLtoJSON', 'code: 001\nwhen: 2026-01-02'), pretty({ code: '001', when: '2026-01-02' }));
  assert.equal(output('YAMLtoJSON', '__proto__: {x: 1}'), pretty({ ['__proto__']: { x: 1 } }));
  assert.equal(output('CSVtoJSON', '\uFEFF__proto__,constructor\r\n"雪\n山","x""y"\r\n'),
    pretty([{ ['__proto__']: '雪\n山', constructor: 'x"y' }]));
  assert.equal(output('JSONtoCSV', '[{"a":true,"b":2},{"b":3,"a":false}]'), 'a,b\ntrue,2\nfalse,3');
  const one = [{ a: '' }];
  assert.equal(output('CSVtoJSON', output('JSONtoCSV', pretty(one))), pretty(one));
  const unsigned = [segment({ alg: 'none' }), segment(payload), ''].join('.');
  assert.deepEqual(run('JWTDecode', unsigned).infos, [notice]);
});

test('all seven upstream modules resolve in the runner wrapper without ambient APIs', () => {
  const code = `function main(state) {
    const hashes = require('@boop/hashes');
    const yaml = require('@boop/js-yaml');
    state.text = JSON.stringify([
      require('@boop/base64').encode('猫'),
      new hashes.MD5().hex('abc'),
      require('@boop/he').decode('&amp;'),
      yaml.safeLoad(yaml.safeDump({ a: 1 })).a,
      require('@boop/lodash.boop').camelCase('One two'),
      require('@boop/papaparse.js').parse('one,two', { delimiter: ',' }).data[0],
      require('@boop/vkBeautify').sqlmin('SELECT   a   FROM   b'),
      typeof process, typeof Buffer, typeof window, typeof fetch, typeof console,
      typeof module, typeof global, typeof globalThis.require.resolve
    ]);
  }`;
  assert.deepEqual(JSON.parse(execute(code).results[0]), [
    '54yr', '900150983cd24fb0d6963f7d28e17f72', '&', 1, 'oneTwo', ['one', 'two'],
    'SELECT a FROM b', ...Array(8).fill('undefined'),
  ]);
  for (const path of ['node:fs', 'buffer', '@boop/../Uppercase', '@boop/missing', '/tmp/foo']) {
    assert.throws(() => execute(`function main() { require('${path}') }`), /Unknown module/);
  }
  assert.throws(() => execute("function main() { try { require('buffer') } catch {} }"), /Unknown module/);
});

const rows = [...entries].map(([file, { metadata }]) => ({
  id: 'script.fixture.' + file, source: 'bundled', label: metadata.name,
  detail: metadata.description, tags: metadata.tags,
}));

test('localized palette search, source, selection order and history stay stable across languages', () => {
  const translations = JSON.parse(read(resources + '/Translations.json'));
  const previous = lang();
  const history = ['script.fixture.SortJSON', 'script.fixture.SHA1'];
  const search = (items, query) => filterCommands(rankCommands(items, history), query).map(row => row.id);
  const queries = ['JSON', '内置', '署名未検証', 'camelCase', '校驗', '按行去重', 'UTF-8'];
  const baseline = queries.map(query => search(rows.map(scriptRow), query));
  try {
    for (const language of ['en', 'zh-Hans', 'zh-Hant', 'ja']) {
      setLanguage(language);
      const localized = rows.map(scriptRow);
      for (const [i, { id, label, detail, group }] of localized.entries()) {
        const key = 'script.builtin.' + rows[i].label;
        assert.ok(label && detail && group);
        assert.equal(id, rows[i].id);
        assert.equal(label, translations[key][language]);
        assert.equal(detail, translations[key + '.detail'][language]);
        assert.equal(group, translations['script.source.bundled'][language]);
        assert.equal(rows[i].label, translations[key].en);
        assert.equal(rows[i].detail, translations[key + '.detail'].en);
        assert.ok(search(localized, label).includes(id));
        assert.ok(search(localized, rows[i].label).includes(id));
      }
      assert.deepEqual(search(localized, '').slice(0, 2), history);
      assert.deepEqual(queries.map(query => search(localized, query)), baseline);
      assert.deepEqual(search(localized, '按行去重'), ['script.fixture.UniqueLines']);
      assert.deepEqual(search(localized, 'Uppercase'), ['script.fixture.Uppercase']);
      assert.deepEqual(search(localized, '署名未検証'), ['script.fixture.JWTDecode']);
    }
  } finally {
    setLanguage(previous);
  }
});

test('catalog contract keeps an override distinct from a localized name collision and a stale rerun', async () => {
  // Check the Swift source contract separately from the simulated bridge
  // response. Live discovery and SHA generation require the native suite.
  const catalog = read('Sources/ScriptCatalog.swift');
  assert.match(catalog, /\[\(resources, false\), \(notesDirectory, true\)\]/);
  assert.match(catalog, /let name = metadata\.name\.trimmingCharacters/);
  assert.match(catalog, /let key = \[notesDirectory\.path, script\.preferenceKey, name, version\]/);
  assert.match(catalog, /ScriptListing\(id: "script\." \+ ScriptListing\.digest\(key\)/);
  assert.match(catalog, /entries\[item\.label\] = item/);
  assert.match(catalog, /item\.issue == nil && !disabled\.contains\(item\.script\.preferenceKey\)/);
  assert.match(catalog, /case \.user: source = "user"/);
  assert.match(catalog, /case \.bundled: source = "bundled"/);
  assert.match(catalog, /"source": source/);
  assert.match(read('Sources/TextScriptJobs.swift'), /entries\.first\(where: \{ \$0\.id == job\.scriptID \}\)/);
  const original = rows.find(row => row.label === 'Uppercase');
  const override = { ...original, id: 'script.user', source: 'user', detail: '<b>fixture</b>', tags: 'fixture' };
  const collision = { ...override, label: '转为大写', id: 'script.local' };
  const previous = lang();
  const log = [];
  globalThis.window = { webkit: { messageHandlers: { inkflitTextScripts: {
    postMessage(request) { log.push(request); return [override, collision]; },
  } } } };
  try {
    setLanguage('zh-Hans');
    const items = (await listTextScripts()).map(scriptRow);
    assert.deepEqual(log, [{ action: 'list' }]);
    assert.equal(items[0].label, original.label);
    assert.equal(items[0].detail, override.detail);
    assert.equal(items[0].group, '用户');
    assert.equal(items[1].label, scriptRow(original).label);
    assert.equal(scriptRow(original).group, '内置');
    assert.deepEqual(filterCommands(items, '转为大写').map(item => item.id), [override.id, collision.id]);
    assert.deepEqual(filterCommands(items, '内置'), []);
    assert.equal(rankCommands(items, [original.id, collision.id])[0].id, collision.id);
  } finally {
    setLanguage(previous);
    delete globalThis.window;
  }
});

test('resource paths, module inventory, licenses and packaging match the catalog', () => {
  const build = read('scripts/build.sh');
  assert.match(build, /rsync -r --delete Resources\/scripts\/ "\$APP\/Contents\/Resources\/scripts\/"/);
  assert.match(build, /cp THIRD-PARTY-NOTICES\.md "\$APP\/Contents\/Resources\/THIRD-PARTY-NOTICES\.md"/);
  const files = read('Sources/ScriptFiles.swift');
  assert.match(files, /path\.hasPrefix\("@boop\/"\)/);
  assert.match(files, /location == \.library \? "\/scripts\/lib\/" : "\/scripts\/"/);
  assert.match(files, /parts\.count == 1, name\.hasSuffix\("\.js"\)/);
  const library = new URL('../' + resources + '/scripts/lib/', import.meta.url);
  const names = readdirSync(library).filter(name => name.endsWith('.js')).sort();
  assert.deepEqual(names, ['base64.js', 'hashes.js', 'he.js', 'js-yaml.js', 'lodash.boop.js', 'papaparse.js', 'vkBeautify.js']);
  const notices = read('THIRD-PARTY-NOTICES.md');
  for (const name of names) assert.ok(notices.includes('| ' + name.slice(0, -3) + ' |'));
  if (resources !== 'Resources') {
    assert.equal(read(resources + '/THIRD-PARTY-NOTICES.md'), notices);
    assert.equal(read(resources + '/Translations.json'), read('Resources/Translations.json'));
    for (const file of readdirSync(new URL('../Resources/scripts/', import.meta.url), { recursive: true })) {
      if (file.endsWith('.js')) assert.equal(read(resources + '/scripts/' + file), read('Resources/scripts/' + file));
    }
  }
});
