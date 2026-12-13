import { app, newNote } from './app.js';
import { persist } from './persistence.js';
import { changeEditor } from './editor-view.js';
import { nudgePageEdge } from './page-slide.js';
import { refreshNav } from './toolbar.js';

export function select(id, direction = 0) { if (!app.state || app.state.selected === id) return; changeEditor(id, direction); persist(true); }
export function createNote({ content = '', id, position = 'last' } = {}) {
  if (!app.state) return;
  const note = newNote(content, id);
  if (position === 'first') app.state.notes.unshift(note);
  else app.state.notes.push(note);
  changeEditor(note.id);
  persist(true);
}

export function moveCurrentNote(direction) {
  if (!app.state) return;
  const { notes, selected } = app.state;
  const index = notes.findIndex(note => note.id === selected);
  const next = index + direction;
  if (next < 0 || next >= notes.length) {
    nudgePageEdge(direction);
    return;
  }
  moveNoteTo(selected, next);
}

// Reordering changes only the index. Keep the current editor and its undo history.
export function moveNoteTo(id, destination) {
  const { notes } = app.state;
  const index = notes.findIndex(note => note.id === id);
  if (index < 0 || index === destination || !Number.isInteger(destination) || !notes[destination]) return;
  notes.splice(destination, 0, ...notes.splice(index, 1));
  refreshNav();
  persist(true);
}

export function addGuideNotes(contents) {
  const notes = contents.map(content => newNote(content));
  app.state.notes.unshift(...notes);
  changeEditor(notes[0].id);
  persist(true);
  return notes.length;
}

export function navigate(direction) {
  if (!app.state) return;
  const index = app.state.notes.findIndex(note => note.id === app.state.selected), next = index + direction;
  if (next >= 0 && next < app.state.notes.length) select(app.state.notes[next].id, direction);
  else nudgePageEdge(direction);
}
// ⌘1–⌘9: the note at a 1-based position, if there is one.
export function selectAt(position) {
  const note = app.state?.notes[position - 1];
  if (!note) return;
  const index = app.state.notes.findIndex(note => note.id === app.state.selected);
  select(note.id, Math.sign(position - 1 - index));
}
// ⌘⇧[ and ⌘⇧]: the first and the last note.
export function selectFirst() { selectAt(1); }
export function selectLast() { selectAt(app.state?.notes.length ?? 0); }
