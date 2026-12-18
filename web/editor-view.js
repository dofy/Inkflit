import { checkScriptNotice, scriptDocumentVersion } from './text-scripts.js';
import { clearScriptToast } from './toast.js';
import { closeDraft, draft, isProtected, protectionRequest, resumeDraft } from './note-protection.js';
import { displayProtection } from './protected-note-view.js';
import { EditorSelection, EditorState, Text, Transaction, Compartment, Prec } from '@codemirror/state';
import { EditorView, keymap, drawSelection, highlightActiveLine, rectangularSelection } from '@codemirror/view';
import { defaultKeymap, history, historyKeymap, selectParentSyntax } from '@codemirror/commands';
import { markdown, markdownLanguage } from '@codemirror/lang-markdown';
import { HighlightStyle, syntaxHighlighting, defaultHighlightStyle, syntaxTree } from '@codemirror/language';
import { classHighlighter, tags } from '@lezer/highlight';
import { Strikethrough } from '@lezer/markdown';
import { vim, Vim, getCM, CodeMirror } from '@replit/codemirror-vim';
import { app, $, current, nativeHandler } from './app.js';
import { deferAutoSave, persist } from './persistence.js';
import { preserveLineEndings } from './note-format.js';
import { refreshNav, refreshEmptyHint, startWritingFocus, stopWritingFocus } from './toolbar.js';
import { codeLanguage } from './code-languages.js';
import { blockProtection, nearestEditablePosition, visibleCopiedText, markerRanges } from './block-protection.js';
import { checklistPrefixProtection, listPasteRules } from './list-editing.js';
import { closeBlockMenu, updateBlockMenu, openMenuAfterInput } from './block-menu.js';
import { languageMenuOpen, closeLanguageMenu } from './language-menu.js';
import { tasks, taskContentPosition } from './tasks.js';
import { features, analyzeCurrent, setRateListener, rateEffect } from './feature-view.js';
import { environmentEditor, hideEnvironmentValue, runEnvironmentCommand, syncEnvironmentVimMode } from './environment-view.js';
import { codeLineNumbers } from './code-line-numbers.js';
import { scopeAt, calculationModes, markdownBlockMarkers } from './features.js';
import { noteComments, isCodeAt } from './comments.js';
import { noteHeadings, noteInlineCode, noteListIndent } from './typography.js';
import { noteLinks } from './note-links.js';
import { snippets } from './snippet-completion.js';
import { closeCompletion, completionStatus } from '@codemirror/autocomplete';
import { cancelPageMotion, replaceNotePage } from './page-slide.js';
import { noteScrollCues } from './scroll-cues.js';
import { indentVimSelection, shiftVimListSelection } from './vim-indent.js';
import { finishVimColumnMotion, vimColumnSelection } from './vim-column.js';
import { attachments, attachmentCharMotion, attachmentMotionLine, expandAttachmentSelection } from './attachments.js';
import { attachmentPalette, refreshAttachments } from './attachment-palette.js';

// Markdown tokens that defaultHighlightStyle colors for light mode only
// (#219 dark blue): give them theme colors. Scoped to Markdown, so code
// inside fenced blocks keeps its syntax theme.
const markdownColors = HighlightStyle.define([
  { tag: tags.meta, class: 'inkflit-md-meta' },
  { tag: tags.url, class: 'inkflit-md-url' },
  { tag: tags.labelName, class: 'inkflit-md-label' },          // ```ts info string, [link][label]
  { tag: tags.contentSeparator, class: 'inkflit-md-meta' },   // --- horizontal rule
  { tag: tags.strikethrough, class: 'inkflit-md-strike' }
], { scope: markdownLanguage });
const editorKeymap = defaultKeymap.filter(binding => binding.run !== selectParentSyntax);
const vimCompartment = new Compartment();
// Like Vim's scrolloff=3: keep three lines visible beyond the cursor while
// there is content past the viewport; at the ends CodeMirror clamps naturally.
// CodeMirror also hides tooltips inside these margins, so drop them while the
// snippet list is open, or it would vanish near the top and bottom.
const scrollOff = EditorView.scrollMargins.of(view => {
  if (completionStatus(view.state)) return null;
  const margin = view.defaultLineHeight * 3; return { top: margin, bottom: margin };
});

// An unindented line right after "- item" belongs to that item in Markdown
// (a lazy continuation), so Markdown's Enter would indent the next line into
// the item. Keep it unindented, as the line looks. List lines keep their
// usual continuation.
export function plainEnterAfterList(state) {
  if (state.selection.ranges.length > 1) return { ...state.replaceSelection('\n'), scrollIntoView: true, userEvent: 'input' };
  const selection = state.selection.main;
  if (!selection.empty) return null;
  const line = state.doc.lineAt(selection.head);
  // In math, sum, avg and count, "12. 0.2" is data: Return never continues a list.
  const mode = scopeAt(state.doc, line.number)?.mode;
  if (mode === 'env' || calculationModes.has(mode)) return { changes: { from: selection.head, insert: '\n' }, selection: { anchor: selection.head + 1 }, scrollIntoView: true, userEvent: 'input' };
  if (/^\s/.test(line.text) || /^(?:[-+*]|\d+[.)])(?:\s|$)/.test(line.text) || isCodeAt(state, selection.head)) return null;
  let inList = false;
  for (let node = syntaxTree(state).resolveInner(line.from, 1); node; node = node.parent) if (node.name === 'ListItem') { inList = true; break; }
  return inList ? { changes: { from: selection.head, insert: '\n' }, selection: { anchor: selection.head + 1 }, scrollIntoView: true, userEvent: 'input' } : null;
}
const plainEnter = Prec.highest(keymap.of([{ key: 'Enter', run: view => { const plan = plainEnterAfterList(view.state); if (plan) view.dispatch(plan); return !!plan; } }]));

// True when keystrokes insert text: Vim is off, or Vim is in insert mode.
export const isEditing = () => !app.vimEnabled || !!getCM(app.editor)?.state?.vim?.insertMode;

// Vim replays Normal commands one selection at a time, so a line operation
// (dd, >>, etc.) could hit the same line twice or partially edit a block.
// Narrow before the command. Keep native block mode and multi-caret Insert.
export function prepareVimKey(editor, mode, event) {
  if (!mode || mode.insertMode || mode.visualBlock || event.isComposing || event.keyCode === 229 ||
      event.metaKey || event.altKey || (event.ctrlKey && event.key !== 'r')) return;
  if (event.key.length !== 1 && !['Backspace','Delete','Enter'].includes(event.key)) return;
  const { selection } = editor.state;
  if (selection.ranges.length === 1) return;
  if (event.key === 'i' && !mode.visualMode && !mode.inputState?.operator && selection.ranges.every(r => r.empty)) return;
  editor.dispatch({ selection:selection.asSingle() });
}

export function lockNotesForBlur() {
  clearScriptToast();
  cancelPageMotion();
  if (draft) {
    attachmentPalette.close();
    remountProtectedNote(undefined, false);
  } else if (app.state) displayProtection();
  if (nativeHandler()) protectionRequest('lock-all');
}

export function prepareToHide() {
  stopWritingFocus();
  lockNotesForBlur();
  const editor = app.editor;
  if (!editor) return;
  closeBlockMenu();
  closeLanguageMenu();
  hideEnvironmentValue(editor);
  attachmentPalette.close();
  closeCompletion(editor);
  if (!app.vimEnabled) return;
  const cm = getCM(editor);
  if (cm?.state?.vim?.insertMode) Vim.handleKey(cm, '<Esc>', 'user');
  // WebKit can retain the DOM focus when AppKit orders the window out.
  editor.contentDOM.blur();
  editor.dispatch([]);
}

// Merge the first insert after a Vim command into a single undo step with it.
const mergeFirstInsert = EditorState.transactionFilter.of(tr => {
  if (!app.mergeFirstInsert || !tr.docChanged || !tr.isUserEvent('input.type')) return tr;
  app.mergeFirstInsert = false;
  if (tr.annotation(Transaction.userEvent) === 'input.type.compose') return tr;
  return { changes: tr.changes, selection: tr.selection, effects: tr.effects, scrollIntoView: tr.scrollIntoView,
    annotations: [Transaction.userEvent.of('input.type.compose'), ...tr.annotations.filter(a => a.type !== Transaction.userEvent)] };
});

const saveOnChange = EditorView.updateListener.of(update => {
  if (languageMenuOpen() && (update.docChanged || update.selectionSet)) closeLanguageMenu();
  if (update.selectionSet && update.state.selection.ranges.length > 1) closeBlockMenu();
  if (!update.docChanged || !app.state) return;
  const note = current();
  const preserveSeparators = update.transactions.some(tr => tr.isUserEvent('input.format') || tr.isUserEvent('undo') || tr.isUserEvent('redo'));
  if (isProtected(note.content) && draft?.note !== note) return;
  const text = preserveSeparators ? preserveLineEndings(draft?.text ?? note.content, update.startState.doc, update.state.doc, update.changes) : update.state.doc.toString();
  if (draft) { draft.text = text; draft.dirty = true; } else note.content = text;
  note.updated = new Date().toISOString();
  refreshEmptyHint();
  if (update.transactions.some(tr => tr.isUserEvent('input') || tr.isUserEvent('delete'))) startWritingFocus();
  refreshAttachments(update.state);
  refreshInsights(); updateBlockMenu(); if (isEditing()) openMenuAfterInput(update);
  if (!update.transactions.some(transaction => transaction.annotation(deferAutoSave))) persist();
});

function makeState(content, locked = false) {
  const initial = EditorState.create({ doc: content, selection: { anchor: nearestEditablePosition(Text.of(content.split('\n')), 0, 0, true) }, extensions: [
    ...(locked ? [EditorState.readOnly.of(true), EditorView.editable.of(false), EditorState.changeFilter.of(() => false)] : []),
    EditorState.allowMultipleSelections.of(true), rectangularSelection(), scriptDocumentVersion,
    vimCompartment.of(app.vimEnabled ? vim() : []), history(), blockProtection, checklistPrefixProtection, listPasteRules, EditorView.clipboardOutputFilter.of(visibleCopiedText), mergeFirstInsert,
    drawSelection(), highlightActiveLine(), markdown({ codeLanguages: codeLanguage, extensions: [markdownBlockMarkers, Strikethrough] }), tasks, features, environmentEditor, codeLineNumbers, noteComments, noteHeadings, noteInlineCode, noteListIndent,
    syntaxHighlighting(defaultHighlightStyle), syntaxHighlighting(markdownColors), syntaxHighlighting(classHighlighter), EditorView.lineWrapping, scrollOff, noteScrollCues, snippets, attachments, noteLinks,
    plainEnter, keymap.of([...editorKeymap, ...historyKeymap]), vimColumnSelection,
    saveOnChange
  ] });
  const position = taskContentPosition(initial, initial.selection.main.head);
  return position === initial.selection.main.head ? initial : initial.update({ selection: { anchor: position } }).state;
}

function unmountEditor(keepHistory) {
  clearScriptToast();
  closeBlockMenu(); closeLanguageMenu();
  if (!app.editor) return;
  refreshAttachments(null);
  closeCompletion(app.editor);
  if (keepHistory) app.editorCache.set(app.state.selected, { state: app.editor.state, scroll: app.editor.scrollSnapshot() });
  app.editor.destroy();
  app.editor = null;
}

// Only the isolated native harness defines this build flag. WebKit reports
// document.hasFocus() as false in a non-key window. Keep the active element
// check on this editor instance, including when a palette steals DOM focus.
const NoteEditorView = typeof INKFLIT_BACKGROUND !== 'undefined' && INKFLIT_BACKGROUND
  ? class extends EditorView {
      get hasFocus() { return this.root.activeElement === this.contentDOM; }
    }
  : EditorView;

function mountEditor(id, focus = true) {
  app.state.selected = id;
  const locked = isProtected(current().content) && !draft;
  const cached = app.editorCache.get(id);
  app.editor = new NoteEditorView({ parent: $('editor'), state: cached?.state ?? makeState(locked ? '' : draft?.text ?? current().content, locked), scrollTo: cached?.scroll });
  stopWritingFocus();
  bindVimMode();
  refreshNav(); refreshAttachments(app.editor.state); refreshInsights(); displayProtection(null, locked && focus);
  if (locked) $('mode').hidden = true; else if (focus) app.editor.focus();
  if (!locked) queueMicrotask(checkScriptNotice);
}

// Navigation retains each note's undo history and viewport.
export function changeEditor(id, direction = 0) {
  clearScriptToast();
  hideEnvironmentValue(app.editor);
  const protectedPage = !!draft || isProtected(app.state?.notes.find(n => n.id === app.state.selected)?.content);
  if (draft) {
    forgetDraft(!!current());
    if (direction) displayProtection();
  }
  replaceNotePage(direction, () => {
    unmountEditor(!protectedPage);
    const next = app.state.notes.find(note => note.id === id);
    if (isProtected(next?.content)) resumeDraft(next);
    mountEditor(id);
  }, protectedPage);
}

function forgetDraft(rememberUnlock = false) {
  closeDraft(rememberUnlock);
  app.keyStartDoc = null;
  app.mergeFirstInsert = false;
  Vim.resetVimGlobalState_();
}

export function lockSelectedNote() {
  if (draft) remountProtectedNote();
  else displayProtection(null, true);
}

export function remountProtectedNote(update, focus = true) {
  cancelPageMotion();
  if (draft) forgetDraft();
  else { app.keyStartDoc = null; app.mergeFirstInsert = false; Vim.resetVimGlobalState_(); }
  unmountEditor(false);
  app.editorCache.delete(app.state.selected);
  update?.();
  mountEditor(app.state.selected, focus);
}

export function loadNoteSnapshot(snapshot) {
  if (draft) forgetDraft();
  if (app.state && nativeHandler()) protectionRequest('lock-all');
  // Reloaded notes may reuse IDs with different content after rebuilding the index.
  cancelPageMotion();
  unmountEditor(false);
  app.editorCache.clear();
  app.state = snapshot;
  mountEditor(snapshot.selected);
}

function bindVimMode() {
  $('mode').hidden = !app.vimEnabled;
  refreshEmptyHint('normal');
  const view = app.editor, cm = getCM(view);
  syncEnvironmentVimMode(view, cm?.state.vim?.insertMode ? 'insert' : app.vimEnabled ? 'normal' : 'off');
  if (!app.vimEnabled || !cm) {
    if (nativeHandler()) window.prompt('inkflit-input-mode', 'insert');
    return;
  }
  cm.on('vim-mode-change', event => {
    if (view !== app.editor || !app.vimEnabled) return;
    if (event.mode === 'insert') app.mergeFirstInsert = !!app.keyStartDoc && app.editor.state.doc !== app.keyStartDoc;
    else app.mergeFirstInsert = false;
    const mode = event.mode || 'normal';
    syncEnvironmentVimMode(view, mode);
    $('mode').textContent = String(mode).toUpperCase();
    refreshEmptyHint(mode);
    // Wait for the native input source switch before the next keystroke can
    // reach the IME; a queued message can race with fast Vim/pinyin input.
    if (nativeHandler()) window.prompt('inkflit-input-mode', mode);
  });
  $('mode').textContent = 'NORMAL';
  if (nativeHandler()) window.prompt('inkflit-input-mode', 'normal');
}

export function setVimEnabled(value) {
  const enabled = !!value;
  if (enabled === app.vimEnabled) return;
  app.vimEnabled = enabled; app.mergeFirstInsert = false;
  closeBlockMenu(); closeLanguageMenu();
  for (const cached of app.editorCache.values()) cached.state = cached.state.update({ effects: vimCompartment.reconfigure(enabled ? vim() : []) }).state;
  if (app.editor) { closeCompletion(app.editor); app.editor.dispatch({ effects: vimCompartment.reconfigure(enabled ? vim() : []) }); bindVimMode(); }
}

// The summary line for feature blocks, shown under the editor.
export function refreshInsights() {
  if (!app.editor) return;
  const info = analyzeCurrent(app.editor.state.doc);
  $('insights').textContent = info.summary; $('insights').hidden = !info.summary;
}
// Recompute block results, for example after exchange rates arrive or the language changes.
export function refreshBlockResults() {
  if (!app.editor) return;
  app.editor.dispatch({ effects: rateEffect.of(null) }); refreshInsights();
}
setRateListener(refreshBlockResults);

Vim.defineEx('write', 'w', () => { if (app.state) persist(true); });
Vim.defineMotion('moveByCharacters', attachmentCharMotion);
const findVimKey = Vim.findKey;
Vim.findKey = function (cm, key, origin) {
  const mode = cm.state.vim;
  const wordMotion = !mode?.insertMode && !mode?.expectLiteralNext && /^[wWebBE]$/.test(key);
  const command = findVimKey.call(this, cm, key, origin);
  if (!command) return command;
  return () => runEnvironmentCommand(cm, () => {
    if (!wordMotion) {
      try { return command(); } finally { finishVimColumnMotion(cm); }
    }
    const getLine = cm.getLine;
    cm.getLine = line => attachmentMotionLine(cm.cm6.state, line, getLine.call(cm, line));
    try { return command(); } finally { cm.getLine = getLine; }
  });
};
const setVimSelections = CodeMirror.prototype.setSelections;
CodeMirror.prototype.setSelections = function (ranges, primary) {
  // Vim operators reuse these ranges for editing and yanking after dispatch.
  for (const range of ranges) {
    const original = EditorSelection.range(this.indexFromPos(range.anchor), this.indexFromPos(range.head));
    const selection = expandAttachmentSelection(this.cm6.state, original);
    if (selection !== original) {
      range.anchor = this.posFromIndex(selection.anchor);
      range.head = this.posFromIndex(selection.head);
    }
  }
  setVimSelections.call(this, ranges, primary);
};
const indentAuto = CodeMirror.commands.indentAuto;
CodeMirror.commands.indentAuto = cm => {
  if (!indentVimSelection(cm.cm6)) indentAuto(cm);
};
for (const [method, right] of [['indentMore', true], ['indentLess', false]]) {
  const indent = CodeMirror.prototype[method];
  CodeMirror.prototype[method] = function () {
    if (this.state.vim?.insertMode || !shiftVimListSelection(this.cm6, right)) indent.call(this);
  };
}

// Vim search (/ ? * # n N) skips matches in hidden block marker lines, so
// "list" is not found inside ":::inkflit list".
const searchCursor = CodeMirror.prototype.getSearchCursor;
CodeMirror.prototype.getSearchCursor = function (query, pos) {
  const cursor = searchCursor.call(this, query, pos), find = cursor.find.bind(cursor);
  cursor.find = back => {
    const doc = this.cm6.state.doc, markers = markerRanges(doc);
    const offset = position => doc.line(position.line + 1).from + position.ch;
    for (;;) {
      const found = find(back);
      if (!found) return found;
      const from = offset(cursor.from());
      if (!markers.some(marker => from >= marker.from && from <= marker.to)) return found;
    }
  };
  return cursor;
};
