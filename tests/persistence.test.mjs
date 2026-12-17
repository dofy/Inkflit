import test from 'node:test';
import assert from 'node:assert/strict';
import { app } from '../web/app.js';
import { latestRevision, persist, refreshNotes, saveResult, snapshotForFlush } from '../web/persistence.js';

test('typing coalesces before serialization, but force and flush publish the latest revision', context => {
  context.mock.timers.enable({ apis: ['setTimeout'] });
  let encodes = 0;
  const messages = [], note = { id:'a', content:'', updated:'1' };
  app.state = { notes:[note], selected:'a', toJSON() { encodes++; return { notes:this.notes, selected:this.selected }; } };
  globalThis.window = { webkit:{ messageHandlers:{ inkflit:{ postMessage: msg => messages.push(msg) } } } };
  globalThis.document = { getElementById: () => ({hidden:true}) };
  try {
    const type = () => { note.content += 'x'; persist(); };
    for (let i = 0; i < 20; i++) type();
    assert.equal(refreshNotes(assert.fail), false, 'never reload over a debounced edit');
    assert.equal(encodes, 0);
    context.mock.timers.tick(500);
    assert.equal(encodes, 1);
    assert.equal(JSON.parse(messages[0].json).notes[0].content, note.content);
    for (let i = 0; i < 10; i++) { type(); context.mock.timers.tick(200); }
    assert.equal(messages.length, 2);
    type();
    let saved;
    persist(true, ok => { saved = ok; });
    assert.equal(refreshNotes(assert.fail), false, 'do not interrupt a forced save');
    assert.equal(messages.length, 3);
    assert.equal(messages[2].force, true);
    saveResult(true, null, messages[2].revision);
    assert.equal(saved, true);
    type();
    const flush = snapshotForFlush();
    assert.equal(flush.revision, latestRevision());
    assert.equal(JSON.parse(flush.json).notes[0].content, note.content);
    context.mock.timers.tick(2500);
    assert.equal(messages.length, 3);
    window.prompt = (name, revision) => {
      assert.equal(name, 'inkflit-refresh-notes');
      assert.equal(revision, String(flush.revision));
      return '';
    };
    assert.equal(refreshNotes(assert.fail), true, 'no remount for an unchanged store');
  } finally {
    app.state = null;
    delete globalThis.window;
    delete globalThis.document;
  }
});
