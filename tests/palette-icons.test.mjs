import test from 'node:test';
import assert from 'node:assert/strict';
import { entries } from './builtin-runtime.mjs';
import { iconName } from '../web/palette-icons.js';
import icons from '../web/lucide-icons.json' with { type: 'json' };

const scripts = {
  'binary': 'Base64Decode Base64Encode',
  'arrow-up-down': 'ReverseLines',
  'fingerprint-pattern': 'SHA1 SHA256 MD5',
  'table-2': 'CSVtoJSON JSONtoCSV',
  'case-sensitive': 'CamelCase SnakeCase KebabCase',
  'braces': 'FormatJSON',
  'arrow-down-a-z': 'SortJSON SortLines',
  'code-xml': 'HTMLDecode HTMLEncode',
  'chart-no-axes-column': 'Statistics',
  'type': 'TitleCase',
  'arrow-left-right': 'JSONtoYAML YAMLtoJSON',
  'link': 'URLDecode URLEncode',
  'key-round': 'JWTDecode',
  'funnel': 'UniqueLines',
  'case-upper': 'Uppercase',
  'case-lower': 'Lowercase',
  'minimize-2': 'MinifyJSON',
};
const boop = {
  'code-xml': 'html',
  'link': 'link',
  'calculator': 'abacus',
  'arrow-left-right': 'metamorphose',
  'sparkles': 'broom',
  'percent': 'percentage',
  'case-sensitive': 'camel snake kebab',
  'braces': 'pineapple',
  'minimize-2': 'collapse',
  'quote': 'quote',
  'palette': 'color-wheel',
  'hash': 'roman',
  'landmark': 'colosseum',
  'scissors': 'scissors',
  'command': 'command',
  'chart-no-axes-column': 'counter',
  'arrow-down-a-z': 'sort-characters',
  'dices': 'dice',
  'arrow-down-0-1': 'sort-numbers',
  'database': 'elephant',
  'table-2': 'table',
  'funnel': 'filtration',
  'terminal': 'term unknown',
  'fingerprint-pattern': 'fingerprint',
  'languages': 'translation',
  'flask-conical': 'flask',
  'type': 'type',
  'arrow-up-down': 'flip',
  'globe': 'globe website',
  'clock': 'watch',
  'key-round': 'identification',
};

test('every built-in selects its intended icon without relying on the localized label', () => {
  const expected = new Map(Object.entries(scripts).flatMap(([icon, names]) =>
    names.split(' ').map(name => [name, icon])));
  assert.equal(expected.size, 27);
  assert.deepEqual(new Set(entries.keys()), new Set(expected.keys()));
  for (const [name, { metadata }] of entries) assert.equal(metadata.icon, expected.get(name), name);
});

test('Boop and older Lucide names resolve locally and unknown values use the terminal', () => {
  for (const [icon, aliases] of Object.entries(boop)) {
    for (const alias of aliases.split(' ')) assert.equal(iconName(alias), icon, alias);
  }
  assert.equal(iconName(' HTML '), 'code-xml');
  const legacy = ['filter', 'link-2', 'link-horizontal', 'fingerprint', 'bar-chart-2', 'trash-2'];
  assert.deepEqual(legacy.map(iconName), ['funnel', 'link', 'link', 'fingerprint-pattern', 'chart-no-axes-column', 'trash']);
  for (const value of [undefined, null, [], 1, '', 'constructor', '__proto__', 'doc.text', '<img src=x>']) {
    assert.equal(iconName(value), 'terminal');
  }
});

test('the offline subset covers exactly the scripts, aliases, block actions and note lock', () => {
  const actions = 'list-checks calculator sigma percent hash code-xml key-round pilcrow trash lock copy'.split(' ');
  const used = new Set([...Object.keys(scripts), ...Object.keys(boop), ...actions]);
  assert.deepEqual(new Set(Object.keys(icons)), used);
  for (const key of used) assert.equal(iconName(key), key);
});
