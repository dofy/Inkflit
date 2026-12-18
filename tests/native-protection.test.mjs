import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { app } from '../web/app.js';
import { finishProtectionTurn } from './native-protection.js';

// Use the real page-slide module, including its private activeSlide and
// onfinish callback. The peer exposes no display, clock or animation frames.
const media = { matches: false, addEventListener() {} };
globalThis.matchMedia = () => media;
const { replaceNotePage, cancelPageMotion } = await import('../web/page-slide.js');
delete globalThis.matchMedia;

function fixture(t, timeline = 'silent') {
  const calls = [];
  const main = {};
  let outgoing;
  function node(name) {
    const animations = [];
    const classes = new Set();
    return {
      hidden: true, parentElement: main, isConnected: true,
      cloneNode: () => node('exit'),
      classList: { add: value => classes.add(value), contains: value => classes.has(value) },
      append() {}, setAttribute() {}, removeAttribute() {}, querySelectorAll: () => [], querySelector: () => null,
      after(other) { outgoing = other; },
      remove() { calls.push('remove'); this.isConnected = false; },
      getAnimations: () => animations.filter(a => a.playState !== 'idle'),
      animate(frames, timing) {
        const animation = {
          effect: { target: this, getTiming: () => timing, getKeyframes: () => frames },
          playState: 'running',
          finish() {
            calls.push('finish ' + name);
            this.currentTime = timing.duration;
            this.playState = timeline === 'paused' ? 'paused' : 'finished';
            if (timeline === 'immediate') this.onfinish?.();
          },
          cancel() { calls.push('cancel ' + name); this.playState = 'idle'; },
        };
        animations.push(animation);
        return animation;
      },
    };
  }
  const page = node('enter'), field = node('password');
  const shake = field.animate([], { duration: 400 });
  globalThis.document = { getElementById: id => id === 'note-page' ? page : node(id) };
  app.editor = { lineBlockAtHeight() {}, scrollDOM: {} };
  t.after(() => {
    cancelPageMotion();
    media.matches = false;
    delete globalThis.document;
    app.editor = null;
  });
  const turn = direction => {
    replaceNotePage(direction, () => calls.push('replace'), false);
    return [page, outgoing, page.getAnimations()[0], outgoing?.getAnimations()[0]];
  };
  return { turn, calls, shake };
}

for (const timeline of ['silent', 'paused', 'immediate']) {
  test('protection runs original slide cleanup once, timeline ' + timeline, t => {
    const { turn, calls, shake } = fixture(t, timeline);
    for (const direction of [1, -1]) {
      const pair = turn(direction);
      const [page, outgoing, enter, exit] = pair;
      enter.currentTime = exit.currentTime = enter.effect.getTiming().duration * .4;
      finishProtectionTurn(...pair);
      assert.deepEqual(calls.splice(0), ['replace', 'finish exit', 'finish enter', 'cancel enter', 'cancel exit', 'remove']);
      assert.equal(outgoing.isConnected, false);
      assert.deepEqual(page.getAnimations(), []);
      assert.equal(shake.playState, 'running');
      // A deferred browser event must be harmless after the manual callback.
      enter.onfinish();
      assert.deepEqual(calls, []);
    }
  });
}

test('protection rejects stale, unrelated and broken animations without removing the clone itself', t => {
  const { turn, calls, shake } = fixture(t);
  const old = turn(1);
  const pair = turn(-1);
  calls.length = 0;
  assert.throws(() => finishProtectionTurn(...old), /Unexpected page slide/);
  assert.throws(() => finishProtectionTurn(pair[0], pair[1], shake, pair[3]), /Unexpected page slide/);
  assert.deepEqual(calls, []);
  pair[2].onfinish = () => {};
  assert.throws(() => finishProtectionTurn(...pair), /did not clean up/);
  assert.equal(pair[1].isConnected, true);
  assert.deepEqual(calls, ['finish exit', 'finish enter']);
});

test('a stalled finish cannot run the callback prematurely', t => {
  const { turn, calls } = fixture(t);
  const pair = turn(1);
  pair[3].finish = () => {};
  assert.throws(() => finishProtectionTurn(...pair), /Incomplete page slide/);
  assert.equal(pair[1].isConnected, true);
  assert.deepEqual(calls, ['replace', 'finish enter']);
});

test('reduced motion produces no pair and leaves password feedback alone', t => {
  const { turn, calls, shake } = fixture(t);
  media.matches = true;
  const [, outgoing, enter, exit] = turn(1);
  assert.deepEqual([outgoing, enter, exit], [undefined, undefined, undefined]);
  assert.deepEqual(calls, ['replace']);
  assert.equal(shake.playState, 'running');
});

test('protection script parses in both hosts and uses only allowlisted stages', () => {
  const read = path => readFileSync(new URL(path, import.meta.url), 'utf8');
  const swift = read('NativeCodeEditingTest.swift').split('private func testProtectedNote()')[1];
  const body = swift.split('callAsyncJavaScript(#"""')[1].split('"""#')[0];
  const bindings = name => [...swift.matchAll(new RegExp('let ' + name + ' = "(.+)"', 'g'))].map(match => match[1]);
  const stages = new Set([...body.matchAll(/stage\('(\w+)'\)/g)].map(match => match[1]));
  const allowed = read('NativeProtectionTest.swift').split('enum Step: String {')[1].split('}')[0];
  assert.deepEqual(stages, new Set([...allowed.matchAll(/case (.+)/g)].flatMap(match => match[1].split(', '))));
  const AsyncFunction = (async () => {}).constructor;
  for (const host of [0, 1]) {
    const script = body.replace('\\#(trace)', bindings('trace')[host]).replace('\\#(advance)', bindings('advance')[host]);
    assert.doesNotThrow(() => new AsyncFunction(script));
    assert.equal(script.includes('requestAnimationFrame'), host === 1);
    assert.equal(script.includes('nativeFinishProtectionTurn'), host === 0);
    assert.equal(script.includes('nativeProtectionTrace'), host === 0);
  }
});
