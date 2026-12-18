import { lang, t } from './i18n.js';
import { app, $, current, nativeHandler, newNote } from './app.js';
import { isProtected, protectionRequest } from './note-protection.js';
import { persist, latestRevision } from './persistence.js';
import { changeEditor } from './editor-view.js';
import { refreshNav } from './toolbar.js';
import { notePreview } from './note-search.js';

// Deleted notes stay restorable for 12 seconds, each with its own notice.
// `deleteOrder` remembers where every note was, so a restored note returns
// to its old place even after other notes were deleted or restored.
const NOTICE_DURATION_MS = 12000;
const notices = new Map();
let deleteOrder = [], placeholderID = null, noticeTimer = null;
let deletionQueue = 0, deleting = false;

export const hasDeleteNotices = () => notices.size > 0;

export function resetDeleteNotices() {
  for (const entry of notices.values()) entry.element.remove();
  notices.clear();
  deleteOrder = [];
  placeholderID = null;
  stopDeletionQueue();
  updateDeleteNotices();
}

function syncDeleteOrder() {
  const active = app.state.notes.map(note => note.id);
  if (!notices.size) { deleteOrder = active; return; }
  const activeIDs = new Set(active);
  deleteOrder = deleteOrder.filter(id => activeIDs.has(id) || notices.has(id));
  // Keep pending deletions in their slots while the visible notes change order.
  const known = new Set(deleteOrder);
  const reordered = active.filter(id => known.has(id));
  let index = 0;
  deleteOrder = deleteOrder.map(id => activeIDs.has(id) ? reordered[index++] : id);
  for (let i = 0; i < active.length; i++) {
    const id = active[i]; if (known.has(id)) continue;
    const next = active.slice(i + 1).find(value => known.has(value));
    const previous = active.slice(0, i).reverse().find(value => known.has(value));
    const at = next ? deleteOrder.indexOf(next) : previous ? deleteOrder.indexOf(previous) + 1 : deleteOrder.length;
    deleteOrder.splice(at, 0, id);
    known.add(id);
  }
}

// Count down, drop expired notices, and mark the newest one as the ⌘U target.
export function updateDeleteNotices() {
  const now = Date.now();
  for (const [id, entry] of notices) {
    const remaining = Math.max(0, Math.ceil((entry.expires - now) / 1000));
    if (!remaining) { entry.element.remove(); notices.delete(id); continue; }
    // WebKit may suspend animations while the window is hidden. The undo
    // deadline also governs a progress bar restarted after a motion change.
    const animation = entry.progress.getAnimations()[0];
    const elapsed = NOTICE_DURATION_MS - (entry.expires - now);
    if (animation && Math.abs(animation.currentTime - elapsed) > 50) animation.currentTime = elapsed;
    const time = `${remaining}${t('note.secondsUnit')}`;
    if (entry.time.textContent !== time) entry.time.textContent = time;
  }
  const next = [...notices.keys()].at(-1);
  for (const [id, entry] of notices) {
    const highlighted = id === next;
    if (entry.highlighted === highlighted && entry.language === lang()) continue;
    entry.highlighted = highlighted;
    entry.language = lang();
    entry.label.textContent = `${t('note.deleted')} · ${id.slice(0, 6)}`;
    entry.element.classList.toggle('is-next', highlighted);
    entry.button.setAttribute('aria-label', `${t('note.undo')} ${entry.title}`);
    entry.button.textContent = t('note.undo') + (highlighted ? ' ' : '');
    if (highlighted) {
      const key = document.createElement('kbd');
      key.textContent = '⌘U';
      entry.button.append(key);
    }
    entry.button.title = highlighted ? '⌘U' : '';
  }
  if (!notices.size && noticeTimer) { clearInterval(noticeTimer); noticeTimer = null; }
}

function addDeleteNotice(note, savedEditor, placeholder) {
  const element = document.createElement('div'); element.className = 'notice delete-notice';
  element.dataset.tone = 'delete';
  element.dataset.icon = 'trash';
  const icon = document.createElement('span'); icon.className = 'delete-notice-icon';
  icon.setAttribute('aria-hidden', 'true');
  const copy = document.createElement('div'); copy.className = 'delete-notice-copy';
  const label = document.createElement('div'); label.className = 'delete-notice-label';
  const title = document.createElement('div'); title.className = 'delete-notice-title';
  const display = Array.from(notePreview(note.content).trim() || t('note.empty')).slice(0, 80).join(''); title.textContent = display;
  const time = document.createElement('span'); time.className = 'delete-notice-time';
  const button = document.createElement('button'); button.type = 'button'; button.className = 'delete-notice-undo';
  button.addEventListener('mousedown', event => event.preventDefault());
  button.addEventListener('click', () => restoreDeletedNote(note.id));
  const progress = document.createElement('span'); progress.className = 'delete-notice-progress';
  progress.setAttribute('aria-hidden', 'true');
  progress.style.animationDuration = `${NOTICE_DURATION_MS}ms`;
  copy.append(label, title); element.append(icon, copy, time, button, progress);
  $('delete-notices').prepend(element); $('delete-notices').scrollTop = 0;
  notices.set(note.id, { note, savedEditor, placeholder, title: display, element, label, time, button, progress, expires: Date.now() + NOTICE_DURATION_MS });
  if (!noticeTimer) noticeTimer = setInterval(updateDeleteNotices, 250); updateDeleteNotices();
}

// Take the note at `index` out of the list and show an undo notice. The last
// note is replaced by an empty placeholder, which a restore removes again.
export function removeNote(index) {
  syncDeleteOrder();
  const [note] = app.state.notes.splice(index, 1); let placeholder = null;
  if (!app.state.notes.length) { const empty = newNote(); placeholder = placeholderID = empty.id; app.state.notes.push(empty); }
  if (app.state.selected === note.id) changeEditor(app.state.notes[Math.min(index, app.state.notes.length - 1)].id);
  else {
    if (isProtected(note.content) && nativeHandler()) protectionRequest('lock', note);
    refreshNav();
  }
  const savedEditor = app.editorCache.get(note.id); app.editorCache.delete(note.id);
  addDeleteNotice(note, savedEditor, placeholder);
  return note;
}

export function restoreDeletedNote(id) {
  const entry = notices.get(id); if (!entry || entry.expires <= Date.now() || !app.state) return;
  const notes = app.state.notes;
  if (notes.some(note => note.id === id)) { entry.element.remove(); notices.delete(id); updateDeleteNotices(); return; }
  syncDeleteOrder();
  const placeholderIndex = entry.placeholder ? notes.findIndex(note => note.id === entry.placeholder && !note.content) : -1;
  if (placeholderIndex >= 0) { notes.splice(placeholderIndex, 1); if (placeholderID === entry.placeholder) placeholderID = null; }
  const rank = deleteOrder.indexOf(id), next = deleteOrder.slice(rank + 1).find(candidate => notes.some(note => note.id === candidate));
  const previous = deleteOrder.slice(0, rank).reverse().find(candidate => notes.some(note => note.id === candidate));
  const position = next ? notes.findIndex(note => note.id === next) : previous ? notes.findIndex(note => note.id === previous) + 1 : notes.length;
  notes.splice(position, 0, entry.note); if (entry.savedEditor) app.editorCache.set(id, entry.savedEditor);
  changeEditor(id); if (placeholderIndex >= 0) app.editorCache.delete(entry.placeholder);
  entry.element.remove(); notices.delete(id); updateDeleteNotices(); persist(true);
}

// The newest notice that has not expired: what ⌘U restores.
export function lastDeletedId() { updateDeleteNotices(); return [...notices.keys()].at(-1); }
export function restoreLastDeleted() { const id = lastDeletedId(); if (id) restoreDeletedNote(id); }

// ⌘D. Deletions queue up so separate key presses each save before the next delete.
export function deleteNote() {
  if (!app.state) return;
  deletionQueue++; processDeletionQueue();
}
function stopDeletionQueue() { deletionQueue = 0; deleting = false; }
function processDeletionQueue() {
  if (deleting || !app.state || deletionQueue === 0) return;
  deletionQueue--; deleting = true;
  const deleted = app.state.selected;
  if (app.state.notes.length === 1 && deleted === placeholderID && !current().content) { stopDeletionQueue(); return; }
  const saveBeforeDelete = () => persist(true, (ok, revision) => {
    if (!ok || !app.state || app.state.selected !== deleted) { stopDeletionQueue(); return; }
    if (revision < latestRevision()) { saveBeforeDelete(); return; }
    const index = app.state.notes.findIndex(note => note.id === deleted);
    if (index < 0) { stopDeletionQueue(); return; }
    removeNote(index);
    persist(true, success => { if (!success) deletionQueue = 0; deleting = false; processDeletionQueue(); });
  });
  saveBeforeDelete();
}
