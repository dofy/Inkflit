import assert from 'node:assert/strict';
import test from 'node:test';
import { linksInLine } from '../web/note-links.js';

test('notes detect web URLs, app schemes, and common addresses without slashes', () => {
  const text = '（https://example.com/path_(one)）。 [site](https://example.com/a), ' +
    'shortcuts:// obsidian://open?vault=Notes mailto:editor@example.com tel:+18885550100';
  const expected = ['https://example.com/path_(one)', 'https://example.com/a',
    'shortcuts://', 'obsidian://open?vault=Notes', 'mailto:editor@example.com', 'tel:+18885550100'];
  const links = linksInLine(text);
  assert.deepEqual(links.map(link => link.url), expected);
  assert.deepEqual(links.map(({from, to}) => text.slice(from, to)), expected);
});

test('URL marking preserves balanced brackets and skips malformed or blocked schemes', () => {
  const text = 'http:// /relative key:value javascript://host data://host file:///tmp/file (http://[::1]/a[b]).';
  assert.deepEqual(linksInLine(text).map(({from, to}) => text.slice(from, to)), ['http://[::1]/a[b]']);
});
