import { test } from 'node:test';
import assert from 'node:assert/strict';
import { environmentValueTokens } from '../web/environment-highlighting.js';

function parts(key, value) {
  let end = 0;
  return environmentValueTokens(key, value).map(({ from, to, kind }) => {
    assert.ok(end <= from && from < to && to <= value.length);
    end = to;
    return [kind, value.slice(from, to)];
  });
}

const content = (key, value) => parts(key, value).filter(([kind]) => kind !== 'punctuation');

test('database URL roles preserve literal source offsets through quotes, escapes and Unicode', () => {
  const url = 'postgresql://demo_user:p%40ss:演示@[2001:db8::1]:05432/📚_test?sslmode=require&opt=a=b#read';
  assert.deepEqual(parts('ANY_NAME', ' "' + url + '"  '), [
    ['punctuation', '"'], ['scheme', 'postgresql'], ['punctuation', '://'], ['username', 'demo_user'],
    ['punctuation', ':'], ['password', 'p%40ss:演示'], ['punctuation', '@'], ['host', '[2001:db8::1]'],
    ['punctuation', ':'], ['port', '05432'], ['punctuation', '/'], ['path', '📚_test'],
    ['punctuation', '?'], ['property', 'sslmode'], ['punctuation', '='], ['string', 'require'],
    ['punctuation', '&'], ['property', 'opt'], ['punctuation', '='], ['string', 'a=b'],
    ['punctuation', '#'], ['fragment', 'read'], ['punctuation', '"']
  ]);
});

test('URLs with optional components and replica sets retain component boundaries', () => {
  for (const [value, expected] of [
    ['MYSQL://127.0.0.1:3306', [['scheme','MYSQL'], ['host','127.0.0.1'], ['port','3306']]],
    ['redis://:sample@cache/0', [['scheme','redis'], ['password','sample'], ['host','cache'], ['path','0']]],
    ['mongodb+srv://reader@cluster.example/db', [['scheme','mongodb+srv'], ['username','reader'], ['host','cluster.example'], ['path','db']]],
    ['mongodb://db1:27017,db2:27018', [['scheme','mongodb'], ['host','db1'], ['port','27017'], ['host','db2'], ['port','27018']]],
    ['jdbc:postgresql://localhost:5432/demo', [['scheme','jdbc:postgresql'], ['host','localhost'], ['port','5432'], ['path','demo']]],
    ['file:///var/db', [['scheme','file'], ['path','var'], ['path','db']]],
    ['https://example.test?flag&empty=#', [['scheme','https'], ['host','example.test'], ['property','flag'], ['property','empty']]],
  ]) assert.deepEqual(content('KEY', value), expected);
});

test('configuration literals, network addresses and paths are highlighted as units', () => {
  for (const [key, value, expected] of [
    ['FLAG','"OFF"',[['literal','OFF']]], ['FLAG','null',[['literal','null']]],
    ['N','-1.25e+3',[['number','-1.25e+3']]], ['N','0xFF',[['number','0xFF']]],
    ['TIMEOUT','200ms',[['number','200'],['unit','ms']]],
    ['SIZE','1.5 GiB',[['number','1.5'],['unit','GiB']]],
    ['RATE','75%',[['number','75'],['unit','%']]],
    ['BUILD','v1.10.3-beta.2',[['version','v1.10.3-beta.2']]],
    ['AT','2026-12-01T09:30:00Z',[['date','2026-12-01T09:30:00Z']]],
    ['ID','00000000-0000-4000-8000-000000000001',[['identifier','00000000-0000-4000-8000-000000000001']]],
    ['BIND','[::1]:443',[['host','[::1]'],['port','443']]],
    ['HOST','[::1]',[['host','[::1]']]], ['HOST','::1',[['host','::1']]],
    ['HOST','app.example.test',[['host','app.example.test']]],
    ['ALLOW','192.0.2.0/24',[['host','192.0.2.0'],['number','24']]],
    ['ALLOW','2001:db8::/32',[['host','2001:db8::'],['number','32']]],
    ['MAIL','demo+alerts@example.test',[['username','demo+alerts'],['host','example.test']]],
    ['FILE','./Demo Folder/file.json',[['path','.'],['path','Demo Folder'],['path','file.json']]],
    ['PATH','bin:lib',[['path','bin'],['path','lib']]],
    ['PATH','${ROOT:-/usr/local}/bin:$PATH',[['reference','${ROOT:-/usr/local}'],['path','bin'],['reference','$PATH']]],
    ['NO_PROXY','localhost,.example.test,192.0.2.0/24',[['host','localhost'],['host','.example.test'],['host','192.0.2.0'],['number','24']]],
    ['PATH','/bin:/usr/local/bin',[['path','bin'],['path','usr'],['path','local'],['path','bin']]],
    ['PATH',String.raw`C:\tools;D:\bin`,[['path','C:'],['path','tools'],['path','D:'],['path','bin']]],
    ['TAGS','dev,test',[['string','dev'],['string','test']]],
    ['ALLOWED_ORIGINS','https://a.test/q?a=1,2, https://b.test',[['scheme','https'],['host','a.test'],['path','q'],['property','a'],['string','1,2'],['scheme','https'],['host','b.test']]],
    ['MESSAGE','Hello, 世界!',[['string','Hello, 世界!']]], ['EMPTY','',[]],
  ]) assert.deepEqual(content(key, value), expected, key + ' ' + value);
});

test('JSON uses code syntax colors and keeps strings and their escapes literal', () => {
  const value = String.raw`'{"名字":"a\"b","flags":[true,null,-1.25e2], "ref":"$NAME"}'`;
  assert.deepEqual(content('CONFIG', value), [
    ['property','"名字"'], ['string',String.raw`"a\"b"`], ['property','"flags"'],
    ['literal','true'], ['literal','null'], ['number','-1.25e2'], ['property','"ref"'], ['string','"$NAME"']
  ]);
  assert.ok(content('CONFIG', '{"enabled":').some(([kind]) => kind === 'property'));
});

test('references keep source delimiters, including defaults inside URL components', () => {
  assert.deepEqual(content('TOKEN', '$OTHER'), [['reference','$OTHER']]);
  assert.deepEqual(content('FILE', '"${ROOT}/$NAME.json"'), [['reference','${ROOT}'],['reference','$NAME'],['path','.json']]);
  assert.deepEqual(content('TEXT', String.raw`\$LITERAL $ACTIVE`), [['string',String.raw`\$LITERAL `],['reference','$ACTIVE']]);
  assert.deepEqual(content('TEXT', "'$LITERAL'"), [['string','$LITERAL']]);
  const url = 'postgres://${USER:-reader}:$PASS@${HOST:-db}:${PORT:-5432}/${DB}?path=${DIR:-/a?b}';
  assert.deepEqual(content('CONNECTION', url), [['scheme','postgres'],['reference','${USER:-reader}'],['reference','$PASS'],
    ['reference','${HOST:-db}'],['reference','${PORT:-5432}'],['reference','${DB}'],['property','path'],['reference','${DIR:-/a?b}']]);
});

test('opaque credentials keep the character-class colors, including complete Unicode graphemes', () => {
  assert.deepEqual(content('SERVICE_API_KEY', '"Aa\u0301３👩‍💻"'), [['upper','A'],['lower','a\u0301'],['digit','３'],['symbol','👩‍💻']]);
  assert.deepEqual(content('MONKEY', 'Abc123!'), [['string','Abc123!']]);
});
