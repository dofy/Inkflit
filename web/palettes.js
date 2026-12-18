import { t } from './i18n.js';
import { app, $, focusNoteInput, focusNotePassword, nativeCommand, nativeHandler } from './app.js';
import { createPalette } from './palette.js';
import { commandIcon, paletteIcon } from './palette-icons.js';
import { filterCommands, rankCommands } from './command-palette.js';
import { installPicker, pickerRows, renderNoteRow, clearPickerCache } from './note-picker.js';
import { blockMenuOpen, closeBlockMenu } from './block-menu.js';
import { closeLanguageMenu, languageMenuOpen } from './language-menu.js';
import { select } from './notes.js';
import { availableCommands, bindPaletteActions, commandShortcutLabel, runCommand, updateCommandState } from './commands.js';
import { attachmentAt } from './attachments.js';
import { attachmentPalette } from './attachment-palette.js';
import { listTextScripts, runTextScript, scriptRow, scriptTarget } from './text-scripts.js';

export function activePalette() {
  return [commandPalette, scriptPalette, searchPalette, attachmentPalette].find(palette => palette.open);
}

export function restoreLockedNoteFocus() {
  if ($('note-lock').dataset.locked === 'true' && document.activeElement !== $('note-password') &&
      !activePalette() && !blockMenuOpen() && !languageMenuOpen()) focusNotePassword();
}

function showPalette(palette, query) {
  const active = activePalette();
  if (active !== palette) active?.close();
  closeBlockMenu();
  closeLanguageMenu();
  palette.show(query);
}

export const searchPalette = createPalette({
  id: 'search',
  rowHeight: 52,
  actions: $('reorder'),
  rows: pickerRows,
  renderRow: renderNoteRow,
  empty: query => t(query.trim() ? 'palette.noMatchingNotes' : 'palette.typeToSearch'),
  choose: result => {
    if (!app.state.notes.some(note => note.id === result.id)) return;
    select(result.id);
    if (focusNotePassword() || !result.length) return;
    const state = app.editor.state;
    const from = Math.min(result.at, state.doc.length);
    // A filename match belongs to one atomic widget. Never put the caret
    // inside its backing Markdown, where typing could break the attachment.
    const file = attachmentAt(state, from);
    const anchor = file?.from ?? from, head = file?.to ?? Math.min(from + result.length, state.doc.length);
    app.editor.dispatch({ selection: { anchor, head }, scrollIntoView: true });
    app.editor.focus();
  },
  closed: () => {
    cancelDrag();
    clearPickerCache();
    focusNoteInput();
  }
});
const cancelDrag = installPicker(searchPalette);

export function openSearch(query = '') { if (app.state) showPalette(searchPalette, query); }

export function setCommandState(value) { updateCommandState(value); if (commandPalette.open) commandPalette.render(); }

let commandHistory = [];
export function setCommandHistory(history) {
  commandHistory = Array.isArray(history) ? [...new Set(history)] : [];
}
function chooseCommand(command) {
  if (!runCommand(command)) return;
  // Keep the confirmed color on screen while AppKit applies it.
  if (command.themeId) document.documentElement.dataset.editorTheme = command.themeId;
  restoreLockedNoteFocus();
  rememberCommand(command.id);
}
function rememberCommand(id) {
  commandHistory = [id, ...commandHistory.filter(previous => previous !== id)];
  nativeHandler()?.postMessage({ type: 'commandHistory', ids: commandHistory });
}

const recentScript = () => commandHistory.find(id => id.startsWith('script.'));
let scripts = [], scriptRequest = 0, scriptStatus, paletteTarget;
const scriptPalette = createPalette({
  id: 'script',
  rowHeight: 36,
  prompt: '›',
  rows: query => filterCommands(rankCommands(scripts.map(scriptRow), commandHistory), query),
  empty: () => t(scriptStatus ?? (scripts.length ? 'palette.noMatchingCommands' : 'script.empty')),
  renderRow: (row, item) => {
    const name = document.createElement('bdi');
    name.className = 'palette-row-title';
    name.textContent = item.label;
    const source = document.createElement('span');
    source.className = 'palette-row-group';
    source.dataset.source = item.source;
    source.textContent = item.group;
    row.append(paletteIcon(item.icon), name, source);
    if (item.id === recentScript()) {
      const key = document.createElement('kbd');
      key.textContent = item.shortcut;
      row.append(key);
    }
  },
  selectionChanged: item => { $('script-hint').textContent = item?.detail || t('script.choose'); },
  choose: item => runTextScript(item.id, rememberCommand, item.target),
  closed: () => {
    scriptRequest++; scripts = []; paletteTarget = null; focusNoteInput();
    window.webkit?.messageHandlers?.inkflitTextScripts?.postMessage({ action: 'closed' })?.catch(() => {});
  }
});

export function syncScriptCatalog(rows) {
  if (!scriptPalette.open) return;
  // A reload must never leave Return pointing at a different script.
  const selectedId = scriptPalette.selectedId;
  if (selectedId && !rows.some(row => row.id === selectedId)) return scriptPalette.close();
  scriptRequest++;
  scripts = rows.map(row => ({ ...row, target: paletteTarget,
    shortcut: row.id === recentScript() ? commandShortcutLabel('repeat-text-script') : '' }));
  scriptStatus = null;
  scriptPalette.render({ selectedId, reset: !selectedId });
}

async function toggleScripts() {
  if (scriptPalette.open) return scriptPalette.close();
  paletteTarget = scriptTarget();
  const request = ++scriptRequest;
  scriptStatus = 'script.loading';
  showPalette(scriptPalette);
  try {
    const rows = await listTextScripts();
    if (request !== scriptRequest) return;
    return syncScriptCatalog(rows);
  } catch {
    if (request !== scriptRequest) return;
    scriptStatus = 'script.unavailable';
  }
  scriptPalette.render({ reset: true });
}

// First level: the commands, or while typing also every second-level option
// ("Language: English") so a value can be reached in one step.
function commandRows(query, parent) {
  if (parent) {
    const options = parent.children(), typed = parent.children.typed?.(query);
    const matches = filterCommands(options, query);
    const rows = typed && !matches.some(option => option.label === typed.label) ? [typed, ...matches] : matches;
    return rows.map(option => ({ ...option, id: parent.id, group: parent.group }));
  }
  const commands = rankCommands(availableCommands(), commandHistory);
  if (!query.trim()) return commands;
  const flattened = commands.flatMap(command => command.children
    ? command.children().map(option => ({ ...option, id: command.id, label: `${command.label}：${option.label}`, group: command.group, aliases: [...(command.aliases || []), ...(option.aliases || [])] }))
    : []);
  return filterCommands([...commands, ...flattened], query);
}

function previewCommand(command, parent) {
  const { dataset } = document.documentElement;
  if (command?.themeId) dataset.previewTheme = command.themeId;
  else delete dataset.previewTheme;
  const hint = command?.themeId ? 'palette.previewTheme'
    : !parent ? 'palette.chooseCommand'
    : parent.children.typed ? 'palette.chooseOrTypeNumber' : 'palette.chooseOption';
  $('command-hint').textContent = t(hint);
}

export const commandPalette = createPalette({
  id: 'command',
  prompt: '›',
  rows: commandRows,
  renderRow: (row, command) => {
    row.classList.add('command-row');
    const title = document.createElement('span'); title.className = 'palette-row-title'; title.textContent = command.label;
    const group = document.createElement('span'); group.className = 'palette-row-group'; group.textContent = command.group || '';
    const label = document.createElement('span');
    label.className = 'command-label';
    label.append(paletteIcon(commandIcon(command.id)), title);
    row.append(label, group);
    if (command.shortcut) {
      const shortcut = document.createElement('kbd'); shortcut.textContent = command.shortcut;
      row.append(shortcut);
    }
    const indicator = document.createElement('span'); indicator.className = 'palette-row-indicator'; indicator.setAttribute('aria-hidden', 'true');
    if (command.current) { row.setAttribute('aria-current', 'true'); indicator.classList.add('palette-row-check'); indicator.textContent = '✓'; }
    if (command.children) { indicator.classList.add('palette-row-more'); indicator.textContent = '›'; }
    row.append(indicator);
  },
  empty: () => t('palette.noMatchingCommands'),
  selectionChanged: previewCommand,
  selectOnHover: (item, selected) => item.themeId || selected?.themeId,
  choose: chooseCommand,
  closed: () => {
    delete document.documentElement.dataset.previewTheme;
    focusNoteInput();
  }
});

export function cancelThemePreview() {
  if (document.documentElement.dataset.previewTheme) commandPalette.close();
}

export function openCommands() { if (app.state) { nativeCommand('state'); showPalette(commandPalette); } }

bindPaletteActions({
  toggleScripts,
  repeatScript: () => {
    const target = paletteTarget ?? scriptTarget();
    activePalette()?.close();
    runTextScript(recentScript(), rememberCommand, target);
  },
  toggleSearch: () => { if (searchPalette.open) searchPalette.close(); else openSearch(); },
  toggleCommands: () => { if (commandPalette.open) commandPalette.close(); else openCommands(); },
  toggleAttachments: () => { if (attachmentPalette.open) attachmentPalette.close(); else showPalette(attachmentPalette); },
  close: () => activePalette()?.close()
});

export function applyPaletteLanguage() {
  for (const [id, label, placeholder, hint] of [
    ['search', 'palette.searchNotes', 'palette.searchAllNotes', 'palette.chooseNote'],
    ['command', 'palette.commandPalette', 'palette.searchCommands', 'palette.chooseCommand'],
    ['script', 'script.palette', 'script.search', 'script.choose'],
    ['attachment', 'attachment.list', 'attachment.filter', 'attachment.chooseFromList']
  ]) {
    const input = $(id + '-input');
    $(id + '-panel').setAttribute('aria-label', t(label));
    input.placeholder = t(placeholder);
    input.setAttribute('aria-label', input.placeholder);
    $(id + '-hint').textContent = t(hint);
  }
  activePalette()?.render();
}
