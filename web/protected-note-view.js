import { forgetFormatPreviews } from './automation.js';
import { $, app, current, focusNotePassword } from './app.js';
import { t } from './i18n.js';
import { persistNow } from './persistence.js';
import { draft, isProtected, NotePasswordRejected, openDraft, protectionRequest } from './note-protection.js';
import { remountProtectedNote } from './editor-view.js';

let action = null, generation = 0;
let passwordShake;
const selected = () => app.state && current();
export function noteIsProtected() { return isProtected(selected()?.content); }

function clearPasswordFeedback() {
  passwordShake?.cancel();
  passwordShake = null;
  $('note-password-form').querySelector('[aria-invalid]')?.removeAttribute('aria-invalid');
  $('protection-error').textContent = '';
}

function showPasswordError(field, message) {
  clearPasswordFeedback();
  field.setAttribute('aria-invalid', 'true');
  $('protection-error').textContent = t(message);
  field.focus({ preventScroll: true });
  field.select();
  if (!window.matchMedia('(prefers-reduced-motion: reduce)').matches) {
    const swing = [0, -14, 13, -10, 7, -3, 0];
    passwordShake = field.animate(swing.map(x => ({ transform: `translateX(${x}px)`, easing: 'ease-in-out' })), 400);
  }
}

export function displayProtection(next = null, focus = false) {
  generation++;
  const protectedNote = noteIsProtected(), locked = protectedNote && !draft;
  action = next || (locked ? 'unlock' : null);
  const form = $('note-password-form'), button = $('note-lock');
  form.reset();
  clearPasswordFeedback();
  form.hidden = !action;
  $('editor').hidden = !!action;
  $('insights').style.visibility = action ? 'hidden' : '';
  button.hidden = !protectedNote;
  button.dataset.locked = String(locked);
  button.title = t(locked ? 'protection.unlock' : 'protection.lock');
  button.setAttribute('aria-label', button.title);
  if (!action) return;
  const password = $('note-password'), confirm = $('confirm-password');
  const label = t('protection.' + action);
  $('protection-title').textContent = t(action === 'unlock' ? 'protection.locked' : 'protection.' + action);
  password.placeholder = t('protection.password');
  password.setAttribute('aria-label', password.placeholder);
  password.autocomplete = action === 'encrypt' ? 'new-password' : 'current-password';
  confirm.placeholder = t('protection.confirm');
  confirm.setAttribute('aria-label', confirm.placeholder);
  confirm.hidden = action !== 'encrypt';
  confirm.required = !confirm.hidden;
  $('protection-submit').textContent = label;
  $('protection-submit').disabled = false;
  $('protection-cancel').hidden = action === 'unlock';
  $('protection-cancel').textContent = t('app.cancel');
  $('protection-detail').textContent = action === 'unlock' ? '' : t('protection.' + action + 'Detail');
  if (focus) focusNotePassword();
}

export function lockSelectedNote() {
  if (draft) remountProtectedNote();
  else displayProtection(null, true);
}

export function installProtection() {
  $('note-lock').onclick = lockSelectedNote;
  $('note-password-form').oninput = clearPasswordFeedback;
  $('protection-cancel').onclick = () => { displayProtection(null, true); if (!action) app.editor?.focus(); };
  $('note-password-form').onsubmit = async event => {
    event.preventDefault();
    const note = selected(), operation = action, ticket = generation;
    if (!note || !operation || $('protection-submit').disabled) return;
    const field = $('note-password'), password = field.value;
    if (!password) return showPasswordError(field, 'protection.passwordRequired');
    if (operation === 'encrypt') {
      const confirm = $('confirm-password');
      if (!confirm.value) return showPasswordError(confirm, 'protection.confirmRequired');
      if (password !== confirm.value) return showPasswordError(confirm, 'protection.mismatch');
    }
    clearPasswordFeedback();
    $('protection-submit').disabled = true;
    try {
      if (operation !== 'unlock') await persistNow();
      if (ticket !== generation || note !== selected()) return;
      const result = protectionRequest(operation, note, { content: note.content, password });
      if (operation === 'unlock') {
        remountProtectedNote(() => openDraft(note, result));
      } else {
        forgetFormatPreviews(note);
        remountProtectedNote(() => { note.content = result; });
      }
    } catch (error) {
      if (ticket === generation) {
        if (error instanceof NotePasswordRejected) showPasswordError(field, 'protection.openError');
        else {
          clearPasswordFeedback();
          $('protection-error').textContent = t(operation === 'encrypt' ? 'protection.saveError' : 'protection.openError');
        }
      }
    } finally { if (ticket === generation) $('protection-submit').disabled = false; }
  };
}

export function refreshProtectionLanguage() {
  if (selected()) displayProtection(action);
}
