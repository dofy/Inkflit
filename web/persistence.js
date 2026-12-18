import { draft, sealDraft } from './note-protection.js';
import { Annotation } from '@codemirror/state';
import { t } from './i18n.js';
import { app, $, focusNoteInput, nativeHandler } from './app.js';

// Every save gets a revision; the native side answers with saveResult(ok,
// error, revision). Only the newest revision updates the footer.
let saveRevision = 0;
const saveCallbacks = new Map();
// Automation publishes the final snapshot explicitly after updating the stored note.
export const deferAutoSave = Annotation.define();

export const latestRevision = () => saveRevision;

// Defer the full JSON snapshot and WebKit transfer, not just the file write.
// Revisions still advance synchronously so a delete can detect intervening edits.
const idleDelay = 500, maximumDelay = 2000;
let idleTimer, deadlineTimer;

function cancelScheduledSave() {
  clearTimeout(idleTimer);
  clearTimeout(deadlineTimer);
  idleTimer = deadlineTimer = undefined;
}

export function flushScheduledSave() {
  if (idleTimer !== undefined) sendSnapshot(true);
}

function sendSnapshot(force = false) {
  cancelScheduledSave();
  const revision = saveRevision;
  const json = JSON.stringify(app.state);
  if (nativeHandler()) nativeHandler().postMessage({ type: 'save', json, revision, force });
  else {
    try { localStorage.setItem('inkflit-test', json); saveResult(true, null, revision); }
    catch (error) { saveResult(false, error.message, revision); }
  }
}

export function persist(force = false, onResult = null) {
  const revision = ++saveRevision;
  // A protected draft must already be sealed if the window loses focus.
  try { sealDraft(); } catch {
    cancelScheduledSave();
    saveResult(false, t('protection.saveError'), revision);
    onResult?.(false, revision);
    return;
  }
  if (onResult) saveCallbacks.set(revision, onResult);
  if (force || onResult || !nativeHandler()) return sendSnapshot(force);
  clearTimeout(idleTimer);
  idleTimer = setTimeout(sendSnapshot, idleDelay);
  deadlineTimer ??= setTimeout(sendSnapshot, maximumDelay);
}

export function saveResult(ok, error, revision) {
  const callback = saveCallbacks.get(revision);
  if (callback) { saveCallbacks.delete(revision); callback(ok, revision); }
  if (Number.isInteger(revision) && revision < saveRevision) return;
  const message = ok ? '' : (error || t('error.saveFailed'));
  showSaveError(message);
}

export function showSaveError(message) {
  const button = $('save');
  button.textContent = button.title = $('save-detail').textContent = message;
  button.className = message ? 'error' : '';
  if (!message && $('save-detail').hidden === false) toggleSaveDetail(false);
}

function toggleSaveDetail(open) {
  $('save-detail').hidden = !open;
  $('save').setAttribute('aria-expanded', String(open));
}

export function installSaveDetail() {
  $('save').onmousedown = event => event.preventDefault();
  $('save').onclick = () => toggleSaveDetail($('save-detail').hidden);
  document.addEventListener('pointerdown', event => {
    if (!$('save-detail').hidden && !event.target.closest('#save, #save-detail')) toggleSaveDetail(false);
  });
  window.addEventListener('keydown', event => {
    if (event.key !== 'Escape' || $('save-detail').hidden || event.isComposing) return;
    toggleSaveDetail(false);
    event.preventDefault();
    event.stopPropagation();
    focusNoteInput();
  }, true);
}

// Resolves after a forced save, or rejects with a message for automation callers.
export const persistNow = () => new Promise((resolve, reject) => persist(true, ok => ok ? resolve() : reject(new Error('Save failed; changes remain in the editor'))));

export function snapshotForFlush() {
  sealDraft();
  cancelScheduledSave();
  return app.state ? { json: JSON.stringify(app.state), revision: saveRevision } : null;
}

// Native checks the revision as well, covering a flush or save message which
// has already left WebKit. An unchanged store keeps the editor and its history.
export function refreshNotes(load, quitting = false) {
  if (!app.state || saveCallbacks.size || idleTimer !== undefined || draft?.dirty || app.editor?.composing) return false;
  const result = window.prompt(quitting ? 'inkflit-quit-conflict' : 'inkflit-refresh-notes', String(saveRevision));
  if (result === null) return false;
  if (result.startsWith('error:')) { showSaveError(result.slice(6)); return false; }
  return !result || quitting || load(result);
}

// Called only from the native confirmation sheet. A synchronous handoff keeps
// edits out of the interval between the final snapshot and the reload.
export function rebuildNoteIndex(load) {
  if (saveCallbacks.size) return false;
  const snapshot = snapshotForFlush() ?? { revision: 0, json: '' };
  const result = window.prompt('inkflit-rebuild-index', JSON.stringify(snapshot));
  if (!result) return false;
  if (result.startsWith('error:')) return result.slice(6);
  return load(result);
}
