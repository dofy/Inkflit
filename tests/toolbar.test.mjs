import test from 'node:test';
import assert from 'node:assert/strict';
import { app } from '../web/app.js';
import { refreshNav } from '../web/toolbar.js';

test('page progress tracks the selected note across reordering and returning to a single note', t => {
  const style = new Map();
  const progress = { style: { setProperty: (name, value) => style.set(name, String(value)) } };
  const position = { setAttribute(name, value) { this[name] = value; }, getAttribute(name) { return this[name]; } };
  const elements = { 'page-progress': progress, position, previous: {}, next: {}, created: {} };
  globalThis.document = { getElementById: id => elements[id] };
  t.after(() => { delete globalThis.document; app.state = null; });

  const selected = { id: 'selected' };
  const notes = [selected];
  app.state = { notes, selected: selected.id };
  refreshNav();
  assert.equal(progress.hidden, true);
  assert.equal(style.size, 0);

  notes.push(...Array.from({ length: 50 }, (_, i) => ({ id: String(i) })));
  for (const index of [0, 13, 25, 50]) {
    notes.splice(notes.indexOf(selected), 1);
    notes.splice(index, 0, selected);
    refreshNav();
    assert.equal(progress.hidden, false);
    assert.equal(style.get('--page-count'), '51');
    assert.equal(Number(style.get('--page-fraction')), index / 50);
    assert.equal(position.textContent, `${index + 1} / 51`);
    assert.ok(position.title.endsWith(position.textContent));
    assert.equal(elements.previous.disabled, index === 0);
    assert.equal(elements.next.disabled, index === 50);
  }
  notes.splice(0, 50);
  refreshNav();
  assert.equal(progress.hidden, true);
  assert.equal(position.textContent, '1 / 1');
});
