import { refreshProtectionLanguage } from './protected-note-view.js';
import { t, setLanguage, lang } from './i18n.js';
import { app, $, focusNoteInput, newNote, resolveNativeRequest, windowPinModes } from './app.js';
import { saveResult, snapshotForFlush, showSaveError, rebuildNoteIndex, refreshNotes } from './persistence.js';
import { loadNoteSnapshot, setVimEnabled, refreshBlockResults, prepareToHide, lockNotesForBlur } from './editor-view.js';
import { applyToolbarLanguage, updateWindowPinButton, refreshEmptyHint, stopWritingFocus } from './toolbar.js';
import { addGuideNotes, createNote, select } from './notes.js';
import { updateDeleteNotices, resetDeleteNotices } from './delete-notices.js';
import { activePalette, applyPaletteLanguage, cancelThemePreview, commandPalette, openCommands, openSearch, restoreLockedNoteFocus, setCommandHistory, setCommandState, syncScriptCatalog } from './palettes.js';
import { commandShortcutLabel } from './commands.js';
import { notesOperation } from './automation.js';
import { setUserSnippets, setSnippetPreferences, settingsSnippetControls, settingsSnippetPlaceholders } from './snippet-completion.js';
import { closeBlockMenu } from './block-menu.js';
import { closeLanguageMenu } from './language-menu.js';
import { setVimClipboardSync } from './vim-clipboard.js';
import { normalizeIndentation } from './code-editing.js';
import { setCodeLineNumbers } from './code-line-numbers.js';
import { clearEscapeHint, setVimDoubleEscape } from './keys.js';
import { showToast } from './toast.js';
import { finishTextScript, checkScriptNotice } from './text-scripts.js';

// Everything the native app calls on `window`, in one place.

const decodeBase64 = value => new TextDecoder('utf-8', { fatal: true }).decode(Uint8Array.from(atob(value), c => c.charCodeAt(0)));

function applyLanguage(value) {
  setLanguage(value); document.documentElement.lang = lang();
  applyToolbarLanguage(commandShortcutLabel('list-attachments')); refreshProtectionLanguage(); refreshEmptyHint();
  $('block-menu').setAttribute('aria-label', t('block.menuLabel')); $('language-menu').setAttribute('aria-label', t('editor.codeLanguage'));
  applyPaletteLanguage();
  document.querySelectorAll('.task-checkbox').forEach(box => box.setAttribute('aria-label', t(box.getAttribute('aria-checked') === 'true' ? 'editor.markIncomplete' : 'editor.markComplete')));
  updateDeleteNotices();
  if (app.editor) { closeBlockMenu(); closeLanguageMenu(); refreshBlockResults(); }
}

// Load the notes, or start with one empty note when there are none yet.
function loadNotesBase64(value) {
  try {
    const loaded = value ? JSON.parse(decodeBase64(value)) : null;
    if (loaded && (!Array.isArray(loaded.notes) || !loaded.notes.length || !loaded.notes.every(n => typeof n.id === 'string' && typeof n.content === 'string' && typeof n.updated === 'string') || !loaded.notes.some(n => n.id === loaded.selected))) throw new Error(t('error.invalidNotesFile'));
    if (loaded) {
      delete loaded.timer;
      activePalette()?.close();
      resetDeleteNotices();
      loadNoteSnapshot(loaded);
    } else {
      const note = newNote();
      loadNoteSnapshot({ notes: [note], selected: note.id });
    }
    showSaveError('');
    return true;
  } catch (error) { showSaveError(t('error.readFailed') + error.message); return false; }
}

export function installBridge() {
  Object.assign(window, {
    showToast,
    finishTextScript: (...args) => {
      finishTextScript(...args);
      activePalette()?.render();
    },
    checkScriptNotice,
    // Notes and saving
    loadNotesBase64,
    saveResult,
    snapshotForFlush,
    refreshNotes: quitting => refreshNotes(loadNotesBase64, quitting),
    rebuildNoteIndex: () => rebuildNoteIndex(loadNotesBase64),
    exportNotesJSON: () => app.state ? JSON.stringify(app.state) : null,
    inkflitNotesOperation: async request => {
      try { return await notesOperation(request); }
      finally {
        // A failed save still leaves the edited note in memory.
        if (['create', 'append', 'replace', 'delete', 'format-apply'].includes(request?.action)) activePalette()?.render();
      }
    },
    inkflitSelectNote: (id, reveal = false) => {
      if (!app.state?.notes.some(note => note.id === id)) return false;
      if (reveal) {
        activePalette()?.close(); closeBlockMenu(); closeLanguageMenu();
      }
      select(id);
      activePalette()?.render({reset:true});
      return true;
    },
    // A note restored from backups or the Trash goes last.
    restoreNoteBase64: (value, id) => {
      if (!app.state) throw new Error('No note state');
      activePalette()?.close();
      createNote({ content: decodeBase64(value), id });
    },
    // Regenerated guide notes go first and open the welcome note.
    addOnboardingNotesBase64: value => {
      if (!app.state) throw new Error('No note state');
      const contents = JSON.parse(decodeBase64(value));
      if (!Array.isArray(contents) || !contents.length || !contents.every(text => typeof text === 'string' && text.trim())) throw new Error('Invalid guide notes');
      activePalette()?.close();
      return addGuideNotes(contents);
    },
    // Window and panels
    focusEditor: () => { if (!activePalette()) focusNoteInput(); },
    restoreLockedNoteFocus,
    prepareToHide: () => { cancelThemePreview(); prepareToHide(); },
    lockNotesForBlur: () => { cancelThemePreview(); lockNotesForBlur(); },
    setWindowPinMode: mode => {
      if (!windowPinModes.includes(mode)) return;
      app.windowPinMode = mode;
      clearEscapeHint();
      updateWindowPinButton();
      if (commandPalette.open) commandPalette.render();
    },
    openCommands,
    openNoteSearch: openSearch,
    syncScriptCatalog,
    setCommandHistory,
    setCommandState,
    setUserSnippets,
    setSnippetPreferences,
    snippetControls: settingsSnippetControls,
    // Settings → Snippets: built-in rows as placeholders, in the app language.
    snippetPlaceholders: settingsSnippetPlaceholders,
    resolveNativeRequest,
    setShortcutLabel: (label, keys = []) => {
      const hint = $('shortcut');
      hint.title = label;
      hint.replaceChildren(...keys.map(key => {
        const cap = document.createElement('kbd');
        cap.textContent = key;
        return cap;
      }));
      if (!keys.length) hint.textContent = label;
    },
    // Settings
    setLanguage: applyLanguage,
    setVimEnabled,
    setVimClipboardSync,
    setVimDoubleEscape,
    setCodeIndentation: value => { app.codeIndentation = normalizeIndentation(value); },
    setCodeLineNumbers,
    setEditorTheme: id => { document.documentElement.dataset.editorTheme = id; },
    setEditorTypography: (family, size, options = {}) => {
      const root = document.documentElement;
      let changed = false;
      for (const name of ['systemBody', 'focusWriting', 'attachmentNames']) {
        if (typeof options[name] !== 'boolean' || root.dataset[name] === String(options[name])) continue;
        root.dataset[name] = String(options[name]);
        changed = true;
      }
      if (!options.focusWriting) stopWritingFocus();

      const style = document.documentElement.style;
      const font = family ? `${CSS.escape(family)}, monospace` : '';
      const fontSize = `${size}px`;
      if (!changed && style.getPropertyValue('--editor-font-family') === font && style.getPropertyValue('--editor-font-size') === fontSize) return;
      if (font) style.setProperty('--editor-font-family', font);
      else style.removeProperty('--editor-font-family');
      style.setProperty('--editor-font-size', fontSize);
      app.editor?.requestMeasure();
    },
  });
}
