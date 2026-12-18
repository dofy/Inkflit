import { el, filter, load, ok, view } from './checks.js';
import { contrast } from './colors.js';

const form = () => el('note-password-form');
const password = () => el('note-password');
const sealed = '\u001eInkflit encrypted note v1\n';
const locked = (size = 1) => load({ trip: sealed + 'fixture'.repeat(size) });

function messageStub() {
  const original = window.prompt, webkit = window.webkit;
  const actions = [];
  window.webkit = { messageHandlers: { inkflit: { postMessage() {} } } };
  window.prompt = (name, json) => {
    if (name === 'inkflit-input-mode' || name === 'inkflit-completion-input') return null;
    ok(name === 'inkflit-note-protection', 'unexpected prompt');
    const { action, password } = JSON.parse(json);
    actions.push(action);
    if (action === 'unlock') return password === 'fixture' ? 'ok:# Private fixture\nSample body' : 'password-rejected';
    if (action === 'resume') return null;
    return 'ok:';
  };
  return { actions, restore() {
    window.prompt = original;
    if (webkit === undefined) delete window.webkit;
    else window.webkit = webkit;
  } };
}

function protectionCases() {
  locked();
  const stub = messageStub();
  try {
    form().requestSubmit();
    ok(password().getAttribute('aria-invalid') === 'true' && document.activeElement === password() &&
      el('protection-error').textContent === 'Enter a password.' && !stub.actions.length, 'required password');
    filter(password(), 'wrong');
    ok(el('protection-error').textContent === '', 'input clears the error');
    el('protection-submit').click();
    ok(!form().hidden && el('protection-error').textContent && !el('protection-submit').disabled, 'rejection remains locked');
    filter(password(), 'fixture');
    form().requestSubmit();
    ok(form().hidden && !password().value && el('editor').textContent.includes('Sample body'), 'mock unlock resets form');
    window.lockNotesForBlur();
    ok(stub.actions.includes('lock-all') && !form().hidden && !password().value &&
      !el('editor').textContent.includes('Sample body') && !form().textContent.includes('Private fixture'), 'blur re-lock');
    filter(password(), 'unfinished');
    window.prepareToHide();
    ok(!password().value && !el('confirm-password').value && !form().hidden, 'hide clears inputs');
  } finally { stub.restore(); }
}

export function writingAndLock() {
  window.setLanguage('en');
  protectionCases();
  cancellable();
  writing();
  window.showProtectionCase = showProtectionCase;
}

export function showProtectionCase(action, language) {
  window.setLanguage('en');
  if (action === 'unlock') locked();
  else openProtection(action === 'encrypt');
  window.setLanguage(language);
  ok(!form().hidden && el('editor').hidden && el('protection-cancel').hidden === (action === 'unlock'),
    'unexpected protection form');
}

// The command palette and the lock screen share this form. Exercise the two
// cancellable actions without invoking any native or cryptographic operation.
export function openProtection(encrypt) {
  if (encrypt) load({ trip: 'Example note' }); else locked();
  const stub = messageStub();
  try {
    window.openCommands();
    filter(el('command-input'), encrypt ? 'set note password' : 'decrypt remove password');
    const label = encrypt ? 'Encrypt Note' : 'Remove Note Encryption';
    const row = [...el('command-results').querySelectorAll('button')]
      .find(button => button.querySelector('.palette-row-title')?.textContent === label);
    ok(row, 'protection command available');
    row.click();
    ok(!form().hidden && !el('protection-cancel').hidden && el('confirm-password').hidden !== encrypt,
      'cancellable form fields');
  } finally { stub.restore(); }
}

function cancellable() {
  for (const encrypt of [true, false]) {
    openProtection(encrypt);
    ok(el('protection-detail').textContent && el('protection-submit').textContent, 'keep the instructions and action');
    if (encrypt) {
      filter(password(), 'sample');
      filter(el('confirm-password'), 'different');
      form().requestSubmit();
      ok(el('confirm-password').getAttribute('aria-invalid') === 'true', 'mismatch on confirmation');
    }
    el('protection-cancel').click();
    ok(form().hidden === encrypt && !password().value && !el('confirm-password').value, 'cancel resets form');
  }
}

function writing() {
  window.setVimEnabled(false);
  window.setEditorTypography('', 14, { focusWriting: true });
  load({ trip: 'Example note' });
  const root = document.documentElement;
  const type = () => {
    window.focusEditor();
    view().dispatch({ changes: { from: view().state.doc.length, insert: '!' }, userEvent: 'input.type' });
    ok(root.classList.contains('writing'), 'editing begins focus writing');
  };
  for (const leave of [
    () => document.dispatchEvent(new PointerEvent('pointermove', { clientY: 15 })),
    () => document.dispatchEvent(new PointerEvent('pointermove', { clientY: innerHeight - 5 })),
    () => document.dispatchEvent(new PointerEvent('pointerdown')),
    () => el('pin-window').focus(),
    () => window.dispatchEvent(new Event('blur')),
    () => window.setEditorTypography('', 14, { focusWriting: false }),
  ]) {
    type();
    leave();
    ok(!root.classList.contains('writing'), 'leave writing focus');
  }
  load({ trip: 'Example note', next: 'Another note' });
  window.focusEditor();
  const header = document.querySelector('header'), footer = document.querySelector('footer');
  const opacity = node => getComputedStyle(node).opacity;
  ok(header.contains(document.querySelector('.page-progress')), 'progress belongs to writing chrome');
  root.classList.add('writing');
  ok(opacity(header) === '0.28' && opacity(footer) === '0.28', 'dim both bars');
  el('more').setAttribute('aria-expanded', 'true');
  el('save').classList.add('error');
  ok(opacity(header) === '1' && opacity(footer) === '1', 'expanded and error states remain readable');
  el('more').setAttribute('aria-expanded', 'false');
  el('save').classList.remove('error');
  el('pin-window').focus();
  root.classList.add('writing');
  ok(opacity(header) === '1' && opacity(footer) === '0.28', 'keyboard focus restores header');
  root.classList.remove('writing');
}

export function focusStyles() {
  const style = getComputedStyle;
  const reduced = matchMedia('(prefers-reduced-motion: reduce)').matches;
  for (const bar of document.querySelectorAll('header, footer')) {
    ok(style(bar).transitionDuration === (reduced ? '0s' : '0.3s'), 'respect reduced motion');
  }
  locked();
  const rect = () => form().getBoundingClientRect().toJSON();
  const initial = JSON.stringify([form().outerHTML, rect()]);
  locked(8192);
  ok(initial === JSON.stringify([form().outerHTML, rect()]) && !el('note-page').innerText.includes('fixture'),
    'ciphertext must not affect the lock card');
  openProtection(true);
  form().requestSubmit();
  ok((password().getAnimations().length === 0) === reduced, 'password error motion');
  for (const animation of password().getAnimations()) animation.finish();
  const card = style(form()).backgroundColor;
  const field = style(password()), submit = style(el('protection-submit')), cancel = style(el('protection-cancel'));
  const icon = style(form().querySelector('svg'));
  const colors = {
    title: contrast(style(el('protection-title')).color, card),
    detail: contrast(style(el('protection-detail')).color, card),
    error: contrast(style(el('protection-error')).color, card),
    lock: contrast(icon.color, icon.backgroundColor),
    input: contrast(field.color, field.backgroundColor),
    placeholder: contrast(style(password(), '::placeholder').color, field.backgroundColor),
    submit: contrast(submit.color, submit.backgroundColor),
    cancel: contrast(cancel.color, cancel.backgroundColor),
  };
  for (const [name, ratio] of Object.entries(colors)) ok(ratio >= 4.5, name + ' contrast ' + ratio);
  el('protection-cancel').click();
  return colors;
}
