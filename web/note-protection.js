import { nativeHandler } from './app.js';

// Persistence, search and automation always see the sealed representation.
// Only the currently unlocked editor owns a plaintext draft.
export const isProtected = content => typeof content === 'string' && content.startsWith('\u001eInkflit encrypted note v1\n');
export let draft = null;
export class NotePasswordRejected extends Error {}

export function protectionRequest(action, note, fields = {}) {
  if (!nativeHandler()) throw new Error('Note encryption requires the native app');
  const result = window.prompt('inkflit-note-protection', JSON.stringify({ action, id: note?.id, ...fields }));
  if (action === 'resume' && result === null) return null;
  if (result === 'password-rejected') throw new NotePasswordRejected();
  if (!result?.startsWith('ok:')) throw new Error('Note protection operation failed');
  return result.slice(3);
}

export function openDraft(note, text) { draft = { note, text, dirty: false }; }
export function resumeDraft(note) {
  if (!nativeHandler()) return;
  const text = protectionRequest('resume', note, { content: note.content });
  if (text !== null) openDraft(note, text);
}
export function sealDraft() {
  if (!draft?.dirty) return;
  const sealed = protectionRequest('seal', draft.note, { content: draft.text });
  if (!isProtected(sealed)) throw new Error('Could not encrypt note');
  draft.note.content = sealed;
  draft.dirty = false;
}
export function closeDraft(rememberUnlock = false) {
  if (!draft) return;
  sealDraft();
  protectionRequest(rememberUnlock ? 'leave' : 'lock', draft.note);
  draft = null;
}
