import test from 'node:test';
import assert from 'node:assert/strict';
import { app, $ } from '../web/app.js';
import { setLanguage, t } from '../web/i18n.js';
import { showToast, showScriptToast, clearScriptToast, renderEscapeHint } from '../web/toast.js';
import { showTextScriptNotice, checkScriptNotice } from '../web/text-scripts.js';
import { removeNote, resetDeleteNotices, updateDeleteNotices, lastDeletedId } from '../web/delete-notices.js';

const languages = ['en', 'zh-Hans', 'zh-Hant', 'ja'];

// Minimal DOM for inspecting nodes, listeners and animation time without a browser.
class Element extends EventTarget {
  constructor(tag) { super(); this.tag = tag; }
  dataset = {};
  attrs = {};
  style = { setProperty(name, value) { this[name] = value; }, removeProperty(name) { delete this[name]; } };
  classList = {
    toggle: (name, on) => { this[name] = on; },
    add: name => { this[name] = true; },
    remove: name => { delete this[name]; },
  };
  nodes = [];
  animations = [];
  getAnimations() { return this.animations; }
  get children() { return this.nodes.filter(node => node instanceof Element); }
  get textContent() { return this.nodes.map(node => node.textContent ?? node).join(''); }
  set textContent(text) { this.replaceChildren(text); }
  replaceChildren(...nodes) { this.nodes = nodes; }
  append(...nodes) { this.nodes.push(...nodes); }
  prepend(node) { this.nodes.unshift(node); node.parent = this; }
  remove() { this.parent.nodes = this.parent.nodes.filter(node => node !== this); }
  setAttribute(key, value) { this.attrs[key] = value; }
  getAttribute(key) { return this.attrs[key]; }
  matches(selector) { return selector === ':hover' && this.hover; }
}

function fixture(context) {
  const elements = {};
  globalThis.document = {
    getElementById: id => elements[id] ??= new Element('div'),
    createElement: tag => new Element(tag),
  };
  globalThis.window = {};
  context.mock.timers.enable({ apis: ['setTimeout', 'setInterval', 'Date'] });
  context.mock.method(performance, 'now', () => Date.now());
  setLanguage('en');
  context.after(() => {
    resetDeleteNotices();
    showToast('');
    app.state = null;
    delete globalThis.document;
    delete globalThis.window;
    delete globalThis.XMLSerializer;
  });
  return $('command-toast');
}

test('commands map to semantic icons, preserve substitutions and clear the live region', context => {
  const toast = fixture(context);
  const pin = new Element('svg');
  pin.querySelector = () => pin;
  $('pin-window').querySelector = () => ({ cloneNode: () => pin });
  globalThis.XMLSerializer = class { serializeToString() { return JSON.stringify(pin.attrs); } };
  const cases = [
    ['success', 'check', 'toast.copied', 'toast.codeCopied', 'toast.noteFormatted'],
    ['info', 'info', 'toast.noFormattingChanges', 'unknown'],
    ['info', 'type', 'toast.editorFontSize'],
    ['success', 'keyboard', 'toast.globalShortcutRestored'],
    ['info', 'keyboard', 'settings.globalShortcutCleared'],
    ['info', 'pin-off', 'windowPin.off'], ['success', 'pin', 'windowPin.keepOpen'],
    ['success', 'pin-top', 'windowPin.alwaysOnTop'],
    ['error', 'error', 'toast.copyFailed', 'toast.codeCopyFailed', 'toast.linkOpenFailed',
      'attachment.openFailed', 'attachment.importFailed'],
    ['info', 'script', 'script.done', 'script.noRecent', 'script.busy'],
    ['error', 'error', ...['warning', 'failed', 'conflict', 'locked', 'missing', 'unavailable',
      'timeout', 'limit', 'markers'].map(status => 'script.' + status)],
  ];
  for (const [tone, icon, ...keys] of cases) for (const key of keys) {
    showToast(key, '$&');
    assert.deepEqual(toast.dataset, { tone, icon }, key);
    assert.equal(toast.textContent, t(key).replace(/%[ds]/, () => '$&'));
    if (icon.startsWith('pin')) assert.equal(toast.style['--notice-icon'].includes('currentColor'), icon === 'pin-top');
    const duration = tone === 'error' ? 3600 : icon === 'script' ? 2600 : 1800;
    context.mock.timers.tick(duration - 1);
    assert.ok(toast.textContent);
    context.mock.timers.tick(1);
    assert.deepEqual(toast.dataset, {});
    assert.equal(toast.nodes.length, 0);
    assert.equal(toast.style['--notice-icon'], undefined);
  }
  showToast('Custom', '', { tone: 'success', icon: 'check', duration: 50 });
  clearScriptToast();
  assert.deepEqual(toast.dataset, { tone: 'success', icon: 'check' });
  context.mock.timers.tick(50);
  assert.equal(toast.textContent, '');
});

test('only the current toast starts its entrance after synchronous layout', async context => {
  const toast = fixture(context);
  showToast('toast.copied');
  assert.ok(!toast['is-ready']);
  await Promise.resolve();
  assert.equal(toast['is-ready'], true);
  showScriptToast('script.done');
  assert.ok(!toast['is-ready']);
  clearScriptToast();
  await Promise.resolve();
  assert.ok(!toast['is-ready']);
  assert.equal(toast.nodes.length, 0);
});

test('errors pause, resume the balance with a one second minimum and discard old listeners', context => {
  const toast = fixture(context);
  const tick = ms => context.mock.timers.tick(ms);
  showToast('toast.copyFailed');
  tick(1200);
  toast.onmouseenter();
  tick(8000);
  toast.onmouseleave();
  tick(2399);
  assert.equal(toast.textContent, t('toast.copyFailed'));
  toast.onmouseenter();
  tick(8000);
  toast.onmouseleave();
  tick(999);
  assert.ok(toast.textContent);
  tick(1);
  assert.equal(toast.textContent, '');
  showToast('script.failed');
  toast.onmouseenter();
  const oldLeave = toast.onmouseleave;
  showToast('toast.copied');
  oldLeave();
  assert.equal(toast.onmouseleave, null);
  tick(1800);
  assert.equal(toast.textContent, '');
  showToast('toast.copyFailed');
  tick(3500);
  showScriptToast('script.done');
  tick(2599);
  assert.equal(toast.textContent, t('script.done'));
  tick(1);
  assert.equal(toast.textContent, '');
});

test('script messages are text-only bdi previews and copy actions keep full results for 15s', context => {
  const toast = fixture(context);
  const message = '<svg onload="bad()">\nאבג\n' + 'x'.repeat(200);
  showScriptToast('script.done', message);
  assert.equal(toast.children.length, 1);
  const [detail] = toast.children;
  assert.equal(detail.tag, 'bdi');
  assert.equal(detail.className, 'script-message');
  assert.equal(detail.textContent, message.slice(0, 179) + '…');
  assert.equal(detail.children.length, 0);
  context.mock.timers.tick(2600);
  assert.equal(toast.textContent, '');
  for (const [status, preview] of [['done', null], ['done', message], ['warning', message], ['conflict', null]]) {
    let copied;
    showScriptToast('script.' + status, preview, message, text => { copied = text; });
    assert.deepEqual(toast.children.map(node => node.tag), preview ? ['bdi', 'button'] : ['button']);
    assert.equal(toast.dataset.icon, status === 'done' ? 'script' : 'error');
    const button = toast.children.at(-1);
    assert.equal(button.textContent, t('script.copy'));
    context.mock.timers.tick(14999);
    button.onclick();
    assert.equal(copied, message);
    context.mock.timers.tick(1);
    assert.equal(button.onclick, null);
    assert.equal(toast.nodes.length, 0);
  }
});

test('navigation, locking and replacement revoke script actions, including delayed replies', async context => {
  const toast = fixture(context);
  const note = { id: 'a', content: 'sample' };
  app.state = { selected: 'a', notes: [note, { id: 'b', content: 'other' }] };
  const sent = [];
  const notice = { noteId: 'a', status: 'script.warning', message: 'detail', copy: 'result' };
  window.webkit = { messageHandlers: {
    inkflit: { postMessage: value => sent.push(value) },
    inkflitTextScripts: { postMessage: async () => notice },
  } };
  showTextScriptNotice(notice);
  const button = toast.children.at(-1), stale = button.onclick;
  stale();
  assert.deepEqual(sent, [{ type: 'copyText', content: 'result', kind: 'script' }]);
  const pending = checkScriptNotice();
  app.state.selected = 'b';
  stale();
  toast.onmouseenter();
  clearScriptToast();
  assert.equal(button.onclick, null);
  assert.equal(toast.onmouseleave, null);
  await pending;
  showTextScriptNotice(notice);
  assert.equal(toast.nodes.length, 0);
  app.state.selected = 'a';
  stale();
  showTextScriptNotice(notice);
  const previous = toast.children.at(-1);
  showToast('toast.copied');
  assert.equal(previous.onclick, null);
  showTextScriptNotice(notice);
  note.content = '\u001eInkflit encrypted note v1\nsealed';
  toast.children.at(-1).onclick();
  clearScriptToast();
  showTextScriptNotice(notice);
  assert.equal(toast.nodes.length, 0);
  assert.equal(sent.length, 1);
});

test('Esc and undo preserve all translations, independent deadlines and progress through redraws', context => {
  fixture(context);
  const stack = $('delete-notices'), hint = $('escape-hint');
  app.state = { selected: 'active', notes: ['active', 'abcdefg', 'older'].map(id => ({ id, content: id })) };
  removeNote(1);
  const first = stack.children[0];
  assert.deepEqual(first.dataset, { tone: 'delete', icon: 'trash' });
  assert.deepEqual(first.children.map(node => node.className),
    ['delete-notice-icon', 'delete-notice-copy', 'delete-notice-time', 'delete-notice-undo', 'delete-notice-progress']);
  const [, copy, time, undo, progress] = first.children;
  assert.equal(progress.style.animationDuration, '12000ms');
  assert.equal(progress.getAttribute('aria-hidden'), 'true');
  const animation = { currentTime: 0 };
  progress.animations.push(animation);
  context.mock.timers.tick(3000);
  assert.equal(animation.currentTime, 3000);
  removeNote(1);
  const second = stack.children[0];
  assert.equal(first['is-next'], false);
  assert.equal(undo.children.length, 0);
  assert.equal(second['is-next'], true);
  for (const language of languages) {
    setLanguage(language);
    renderEscapeHint(hint);
    assert.equal(hint.textContent, t('editor.escapeToHide'));
    assert.equal(hint.children[0].tag, 'kbd');
    assert.equal(hint.children[0].textContent, 'Esc');
    updateDeleteNotices();
    assert.equal(copy.children[0].textContent, t('note.deleted') + ' · abcdef');
    assert.equal(time.textContent, '9' + t('note.secondsUnit'));
    assert.equal(undo.textContent, t('note.undo'));
    const button = second.children[3];
    assert.equal(button.textContent, t('note.undo') + ' ⌘U');
    assert.equal(button.nodes[0], t('note.undo') + ' ');
    assert.equal(button.children[0].tag, 'kbd');
    assert.equal(button.children[0].textContent, '⌘U');
    assert.equal(first.children.at(-1), progress);
    assert.equal(animation.currentTime, 3000);
  }
  context.mock.timers.tick(9000);
  assert.equal(stack.children.length, 1);
  assert.equal(lastDeletedId(), 'older');
  context.mock.timers.tick(3000);
  assert.equal(lastDeletedId(), undefined);
  assert.equal(stack.children.length, 0);
});
