import { isolateHistory } from '@codemirror/commands';
import { StateField } from '@codemirror/state';
import { app, current, updateCachedEditor } from './app.js';
import { draft, isProtected } from './note-protection.js';
import { deferAutoSave, flushScheduledSave, latestRevision } from './persistence.js';
import { showScriptToast, showToast } from './toast.js';
import { copyText } from './clipboard.js';
import { editableSelection } from './block-protection.js';
import { lang } from './i18n.js';
import translations from '../Resources/Translations.json' with { type: 'json' };

const handler = () => window.webkit?.messageHandlers?.inkflitTextScripts;
const locked = note => isProtected(note.content) && draft?.note !== note;
const normalize = value => value.replace(/\r\n?/g, '\n');
export const scriptRanges = state => state.selection.ranges.map(({ from, to }) => ({ from, to }));

// Compare complete lines, including unknown types, orphan ends and whitespace.
// Combining replacements can create a marker that no single result contains.
const markers = doc => doc.toString().split('\n').filter(line => /^:::(?:inkflit|end)/.test(line));
export function scriptTransaction(state, ranges, results) {
  const targets = ranges.some(r => r.from !== r.to) ? ranges : [{ from: 0, to: state.doc.length }];
  if (!ranges.length || state.readOnly || targets.length !== results.length) throw new Error('Invalid script edit');
  const changes = state.changes(targets.map(({ from, to }, i) => ({ from, to, insert: results[i] })));
  const next = changes.apply(state.doc);
  const before = markers(state.doc), after = markers(next);
  if (isProtected(next.toString()) || before.length !== after.length || before.some((line, i) => line !== after[i])) {
    throw new Error('Protected script edit');
  }
  // Like formatting, apply precisely the validated changes. Never let the block
  // filter split a whole-document edit or let the listener enqueue a second save.
  const selection = editableSelection(next, state.selection.map(changes), state.selection, true);
  return { changes, selection, filter: false, userEvent: 'input.script',
    annotations: [isolateHistory.of('full'), deferAutoSave.of(true)] };
}

export async function listTextScripts() {
  return await handler()?.postMessage({ action: 'list' }) ?? [];
}

// Catalog identity, overrides and order use the original metadata name. Keep
// every language searchable so switching languages cannot change the matches
// under the keyboard selection. Never substitute a user script's description.
export function scriptRow(row) {
  const source = translations['script.source.' + row.source];
  const key = 'script.builtin.' + row.label;
  const names = translations[key];
  const details = row.source === 'bundled' ? translations[key + '.detail'] : undefined;
  return {
    ...row,
    group: source[lang()],
    label: row.source === 'bundled' ? names?.[lang()] ?? row.label : row.label,
    detail: details?.[lang()] ?? row.detail,
    aliases: [row.tags, row.label, row.detail, ...Object.values(source),
      ...Object.values(names ?? {}), ...Object.values(details ?? {})],
  };
}

// Script writebacks can share a timestamp and bypass the autosave revision.
// An opaque token changes on every edit (including undo), never on focus.
export const scriptDocumentVersion = StateField.define({
  create: () => Symbol(),
  update: (version, tr) => tr.docChanged ? Symbol() : version,
});

// The palette moves focus away from CodeMirror. Snapshot offsets before
// WebKit changes the DOM selection, without retaining an unlocked document.
export function scriptTarget() {
  const note = current();
  const { state } = app.editor;
  return { id: note.id, version: state.field(scriptDocumentVersion), locked: locked(note), ranges: scriptRanges(state) };
}

export async function runTextScript(scriptId, remember, target = scriptTarget()) {
  const note = current(), editor = app.editor;
  if (!note || !editor || target.locked || locked(note) || editor.state.readOnly) return showToast('script.locked');
  if (note.id !== target.id || editor.state.field(scriptDocumentVersion) !== target.version) return showToast('script.conflict');
  if (!scriptId) return showToast('script.noRecent');
  if (editor.composing || !handler()) return showToast('script.unavailable');
  flushScheduledSave();
  const { state } = editor;
  try {
    const status = await handler().postMessage({ action: 'runTextScript', scriptId, noteId: note.id,
      revision: latestRevision(), fullText: state.doc.toString(), ranges: target.ranges });
    if (status === 'ok') remember(scriptId);
    else if (current() === note && !locked(note)) showToast(status);
  } catch {
    if (current() === note) showToast('script.failed');
  }
}

export function showTextScriptNotice(notice) {
  const note = current();
  if (!note || note.id !== notice?.noteId || locked(note)) return;
  showScriptToast(notice.status, notice.message, notice.copy, text => {
    if (current() === note && !locked(note)) copyText(text, 'script');
  });
}

export async function checkScriptNotice() {
  const note = current();
  if (!handler() || !note || locked(note)) return;
  try {
    const notice = await handler().postMessage({ action: 'notice', noteId: note.id });
    if (notice && current() === note) showTextScriptNotice(notice);
  } catch { /* The window may have closed. */ }
}

// A synchronous rendezvous with the native writer, as for refreshNotes. The
// prompt conveys no output, path or write target. A later save cannot overtake
// this patch while it is being committed and mirrored into editor state.
export function finishTextScript(jobId, noteId) {
  const note = app.state.notes.find(n => n.id === noteId);
  const active = current() === note;
  const editor = active ? app.editor : app.editorCache.get(noteId);
  const original = active && draft ? draft.text : note?.content;
  const ready = note && (!active || (editor && !editor.composing && !locked(note))) &&
    (!editor || editor.state.doc.toString() === normalize(original));
  flushScheduledSave();
  const raw = window.prompt('inkflit-script-result', JSON.stringify({ jobId, revision: ready ? latestRevision() : -1 }));
  if (!raw) return;
  const { patch, notice } = JSON.parse(raw);
  if (patch && ready && patch.noteId === noteId) {
    if (editor && patch.results) {
      const spec = scriptTransaction(editor.state, patch.ranges, patch.results);
      if (active) {
        app.mergeFirstInsert = false;
        editor.dispatch(spec);
        if (draft) draft.dirty = false;
      } else updateCachedEditor(editor, spec);
    }
    note.content = patch.content;
    note.updated = patch.updated;
  }
  if (notice) showTextScriptNotice(notice);
}
