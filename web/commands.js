import editorThemes from '../Resources/EditorThemes.json' with { type: 'json' };
import { draft } from './note-protection.js';
import { lockSelectedNote } from './editor-view.js';
import { displayProtection, noteIsProtected } from './protected-note-view.js';
import { Vim, getCM } from '@replit/codemirror-vim';
import { isolateHistory, selectParentSyntax, toggleLineComment } from '@codemirror/commands';
import { app, nativeCommand, nativeHandler, nextWindowPinMode } from './app.js';
import { t } from './i18n.js';
import { selectAt, createNote, moveCurrentNote, navigate, selectFirst, selectLast } from './notes.js';
import { deleteNote, hasDeleteNotices, restoreLastDeleted } from './delete-notices.js';
import { formatCurrentNote } from './note-format.js';
import { copyText } from './clipboard.js';
import { showToast } from './toast.js';
import { blockMenuOpen, closeBlockMenu, currentBlockScope, openInsertBlockMenu, canInsertBlock, deleteCurrentBlock, openCurrentBlockMenu, planAdjacentBlockLine, planAdjacentTextLine } from './block-menu.js';
import { closeLanguageMenu, languageMenuOpen, openCurrentLanguageMenu, currentLanguageScope } from './language-menu.js';
import { scopeAt, scopesOf } from './features.js';
import { commentChanges, blockCodeCommentChanges, isCodeAt, selectedLines } from './comments.js';
import { planTaskToggle } from './tasks.js';
import { canFormatMarkdown, planMarkdownInline, planMarkdownLines } from './markdown-editing.js';
import { attachmentUnderCursor, canChooseAttachments, chooseAttachments, hasAttachments, openAttachment } from './attachments.js';

let commandState = {};
export function updateCommandState(value) { commandState = value && typeof value === 'object' ? value : {}; }
let paletteActions;
export function bindPaletteActions(actions) { paletteActions = actions; }

const note = 'note.notes', edit = 'app.edit', setting = 'settings.title', windowGroup = 'app.window';
const focused = editor => editor.hasFocus;
const editorMenusClosed = () => !blockMenuOpen() && !languageMenuOpen();
const focusedWithoutMenus = editor => focused(editor) && editorMenusClosed();
const markdownAvailable = editor => canFormatMarkdown(editor.state);
const markdownAction = (plan, format) => editor => {
  const transaction = plan(editor.state, format);
  if (!transaction) return false;
  editor.dispatch(transaction);
  return true;
};
const editorCommands = [
  { id: 'text-scripts', label: 'script.palette', group: 'script.group', aliases: ['text script palette', '脚本', '腳本'],
    key: 'b', shift: true, phase: 'palette', run: () => paletteActions?.toggleScripts() },
  { id: 'manage-scripts', label: 'scripts.manage', group: 'script.group', aliases: ['script settings', '脚本设置', '腳本設定'],
    run: () => nativeCommand('manage-scripts') },
  { id: 'reload-scripts', label: 'scripts.reloadCommand', group: 'script.group', aliases: ['reload scripts', '刷新脚本', '重新載入腳本'],
    run: () => nativeCommand('reload-scripts') },
  { id: 'repeat-text-script', label: 'script.repeat', group: 'script.group', aliases: ['repeat last script', '重跑'],
    key: 'r', shift: true, phase: 'palette', run: () => paletteActions?.repeatScript() },
  { id: 'toggle-window-pin', label: () => `windowPin.${nextWindowPinMode()}`, group: windowGroup,
    aliases: ['toggle pin window', 'stay always on top', '图钉 固定窗口 置顶', '圖釘 固定視窗 置頂', 'ウインドウを固定'],
    key: 't', shift: true, phase: 'palette', run: () => {
      const mode = nextWindowPinMode();
      window.setWindowPinMode(mode);
      nativeCommand('pin-window', mode);
      showToast(`windowPin.${mode}`);
    } },
  { id: 'increase-editor-font-size', label: 'palette.increaseFontSize', group: setting,
    aliases: ['increase font size', '放大字号', '放大字號'], key: '+', alternateKeys: [{ key: '=' }, { key: '+', shift: true }],
    phase: 'palette', repeat: true, run: () => nativeCommand('editor-font-size', 'increase') },
  { id: 'decrease-editor-font-size', label: 'palette.decreaseFontSize', group: setting,
    aliases: ['decrease font size', '减小字号', '縮小字號'], key: '-', phase: 'palette', repeat: true,
    run: () => nativeCommand('editor-font-size', 'decrease') },
  { id: 'encrypt-note', label: 'protection.encrypt', group: note, aliases: ['encrypt set note password'], when: () => !!app.state && !!globalThis.window?.webkit?.messageHandlers?.inkflit && !noteIsProtected(), run: () => displayProtection('encrypt', true) },
  { id: 'unlock-note', label: 'protection.unlock', group: note, aliases: ['unlock protected note'], when: () => noteIsProtected() && !draft, run: () => displayProtection('unlock', true) },
  { id: 'lock-note', label: 'protection.lock', group: note, aliases: ['manual relock note'], when: () => !!draft, run: lockSelectedNote },
  { id: 'decrypt-note', label: 'protection.decrypt', group: note, aliases: ['decrypt remove password'], when: noteIsProtected, run: () => displayProtection('decrypt', true) },
  { id: 'new-note', label: 'note.newAtEnd', group: note, aliases: ['new create note last end append'], key: 'n', repeat: true, run: () => createNote() },
  { id: 'new-note-first', label: 'note.newAtStart', group: note, aliases: ['new create note first start beginning prepend', '开头 开始', '開頭 開始'], key: 'n', shift: true, run: () => createNote({ position: 'first' }) },
  { id: 'move-note-earlier', label: 'note.moveEarlier', group: note, aliases: ['reorder move note earlier backward up', '排序 前移 上移', '並べ替え'], key: '[', code: 'BracketLeft', alt: true, repeat: true, run: () => moveCurrentNote(-1) },
  { id: 'move-note-later', label: 'note.moveLater', group: note, aliases: ['reorder move note later forward down', '排序 后移 後移 下移', '並べ替え'], key: ']', code: 'BracketRight', alt: true, repeat: true, run: () => moveCurrentNote(1) },
  { id: 'find-note', label: 'palette.searchNotes', group: note, aliases: ['search find note'],
    key: 'f', shift: true, phase: 'palette', run: () => paletteActions?.toggleSearch() },
  { id: 'list-attachments', label: 'attachment.list', group: note, aliases: ['list note attachments', '附件列表', '添付ファイル一覧'],
    key: 'a', shift: true, phase: 'palette', when: editor => hasAttachments(editor.state), run: () => paletteActions?.toggleAttachments() },
  { id: 'previous-note', label: 'note.previous', group: note, aliases: ['previous note'], key: '[', repeat: true, run: () => navigate(-1) },
  { id: 'next-note', label: 'note.next', group: note, aliases: ['next note'], key: ']', repeat: true, run: () => navigate(1) },
  { id: 'first-note', label: 'note.first', group: note, aliases: ['go to first note top start'], key: '[', code: 'BracketLeft', shift: true, run: () => selectFirst() },
  { id: 'restore-last-note', label: 'note.restoreLastDeleted', group: note, aliases: ['restore undo deleted note'], key: 'u', phase: 'early', when: () => hasDeleteNotices(), run: () => restoreLastDeleted() },
  { id: 'last-note', label: 'note.last', group: note, aliases: ['go to last note bottom end'], key: ']', code: 'BracketRight', shift: true, run: () => selectLast() },
  { id: 'format-note', label: 'palette.formatNote', group: note, aliases: ['format note code math env beautify'], run: async () => {
    const changed = await formatCurrentNote();
    if (changed !== undefined) showToast(changed ? 'toast.noteFormatted' : 'toast.noFormattingChanges');
  } },
  { id: 'delete-note', label: 'note.delete', group: note, aliases: ['delete current note trash'], key: 'd', run: () => deleteNote() },
  { id: 'add-attachments', label: 'attachment.choose', group: edit, aliases: ['add attachments', 'insert image', '添加图片', '插入圖片'],
    key: 'a', code: 'KeyA', alt: true, phase: 'palette', when: canChooseAttachments, run: editor => {
      paletteActions?.close();
      closeBlockMenu();
      closeLanguageMenu();
      chooseAttachments(editor);
    } },
  { id: 'open-attachment', label: 'attachment.open', group: edit, aliases: ['open attachment at cursor', 'preview current image', '打开图片', '預覽圖片'],
    key: 'enter', shift: true, phase: 'palette', when: editor => !!attachmentUnderCursor(editor.state), run: editor => {
      paletteActions?.close();
      openAttachment(attachmentUnderCursor(editor.state).widget);
    } },
  { id: 'insert-block', label: 'palette.insertBlock', group: edit, aliases: ['insert new feature block'], when: canInsertBlock, run: openInsertBlockMenu },
  { id: 'change-block', label: 'palette.changeBlockType', group: edit, aliases: ['change feature block type convert'], key: 'k', phase: 'before-menu', keyboardWhen: focused, when: editor => !!currentBlockScope(editor.state), run: editor => {
    if (!openCurrentBlockMenu(editor)) return false;
    closeLanguageMenu();
    return true;
  } },
  { id: 'delete-block', label: 'palette.deleteBlock', group: edit, aliases: ['delete current feature block', '删除块', '刪除區塊'], key: 'd', shift: true, phase: 'before-menu', capture: true,
    when: editor => !!currentBlockScope(editor.state), run: deleteCurrentBlock },
  { id: 'code-language', label: 'palette.chooseCodeLanguage', group: edit, aliases: ['choose code block language', '代码语言', '程式碼語言'], key: 'l', code: 'KeyL', shift: true, phase: 'before-menu', closePalette: true,
    keyboardWhen: focused, when: editor => !!currentLanguageScope(editor.state), run: openCurrentLanguageMenu },
  { id: 'expand-syntax-selection', key: 'i', code: 'KeyI', shift: true, phase: 'after-menu', repeat: true,
    keyboardWhen: focusedWithoutMenus, run: selectParentSyntax },
  ...[
    ['bold', 'palette.markdownBold', ['toggle bold'], 'b', false],
    ['italic', 'palette.markdownItalic', ['toggle italic'], 'i', false],
    ['strike', 'palette.markdownStrike', ['toggle strikethrough'], 'x', true]
  ].map(([format, label, aliases, key, shift]) => ({
    id: `markdown-${format}`, label, aliases, group: edit, key, shift, phase: 'after-menu',
    when: markdownAvailable, keyboardWhen: focusedWithoutMenus, captureMulti: true, run: markdownAction(planMarkdownInline, format)
  })),
  { id: 'markdown-heading', label: 'palette.markdownHeading', group: edit, aliases: ['markdown heading'], when: markdownAvailable,
    children: () => Array.from({ length: 6 }, (_, index) => {
      const level = index + 1;
      return { label: t('palette.markdownHeadingLevel').replace('{level}', String(level)), aliases: [`h${level}`, String(level)], run: markdownAction(planMarkdownLines, '#'.repeat(level)) };
    }) },
  ...[
    ['bullet', 'palette.markdownBulletList', ['bullet list', 'unordered list'], '8'],
    ['ordered', 'palette.markdownOrderedList', ['numbered list', 'ordered list'], '7'],
    ['quote', 'palette.markdownQuote', ['markdown blockquote']]
  ].map(([format, label, aliases, key]) => ({
    id: `markdown-${format}`, label, aliases, group: edit, ...(key && { key, code: `Digit${key}`, shift: true, phase: 'after-menu' }),
    when: markdownAvailable, keyboardWhen: focusedWithoutMenus, captureMulti: true, run: markdownAction(planMarkdownLines, format)
  })),
  { id: 'copy-code-block', label: () => app.editor && copyScope(app.editor)?.mode === 'env' ? 'palette.copyEnvBlock' : 'palette.copyCodeBlock', group: edit, aliases: ['copy whole code block', 'copy env block'], key: 'c', repeat: true,
    keyboardWhen: editor => editor.state.selection.ranges.every(range => range.empty), captureMulti: true, when: editor => !!copyScope(editor), run: copyCurrentBlock },
  { id: 'toggle-task', label: 'palette.toggleTask', group: edit, aliases: ['toggle checklist markdown task checkbox'], key: 'enter', phase: 'after-menu',
    keyboardWhen: focusedWithoutMenus, captureMulti: true, when: editor => !!planTaskToggle(editor.state), run: editor => {
      const plan = planTaskToggle(editor.state);
      if (!plan) return false;
      editor.dispatch(plan);
    } },
  { id: 'toggle-comment', label: 'palette.toggleComment', group: edit, aliases: ['comment uncomment lines'], key: '/', repeat: true, run: toggleComments },
  ...[false, true].map(above => ({
    id: above ? 'insert-line-above' : 'insert-line-below', label: above ? 'palette.insertLineAbove' : 'palette.insertLineBelow', group: edit,
    aliases: [above ? 'insert blank line above' : 'insert blank line below'], key: 'o', shift: above, phase: 'before-menu', closePalette: !above,
    keyboardWhen: focusedWithoutMenus, when: editor => !!adjacentLine(editor, above), run: editor => insertAdjacentLine(editor, above)
  })),
  ...Array.from({ length: 9 }, (_, index) => ({
    id: `note-position-${index + 1}`, key: String(index + 1), repeat: true, run: () => selectAt(index + 1)
  })),
  { id: 'open-command-palette', phase: 'palette', key: 'p', shift: true, run: () => paletteActions?.toggleCommands() }
];

const native = (id, label, aliases, group = setting, nativeShortcut = false) =>
  ({ id, label, aliases, group, nativeShortcut, run: () => nativeCommand(id) });
const nativeCommands = [
  { ...native('hide-window', 'palette.hideWindow', ['hide close window', '关闭窗口 立即收起窗口', '關閉視窗 立即收起視窗'], windowGroup, true), when: () => app.windowPinMode === 'off', run: () => {
    if (nativeHandler()) nativeCommand('hide-window');
    else window.inkflitHideRequested = (window.inkflitHideRequested || 0) + 1;
  } },
  native('quit', 'app.quit', ['quit exit inkflit'], windowGroup, true),
  native('settings', 'palette.openSettings', ['settings preferences'], setting, true),
  { ...native('check-for-updates', 'palette.checkForUpdates', ['check for updates', '检查更新', '檢查更新']),
    when: () => commandState['check-for-updates'] === 'on' },
  native('mcp-settings', 'mcp.openSettings', ['mcp server configuration stdio codex claude code json']),
  native('toggle-vim', () => app.vimEnabled ? 'palette.disableVim' : 'palette.enableVim', ['vim mode toggle']),
  native('record-shortcut', 'palette.recordShortcut', ['record change global keyboard shortcut']),
  native('clear-shortcut', 'settings.clearGlobalShortcut', ['clear remove global keyboard shortcut']),
  native('reset-shortcut', 'palette.resetShortcut', ['reset restore default global keyboard shortcut']),
  native('login-settings', 'palette.openLoginSettings', ['open macos login items settings']),
  native('choose-notes-folder', 'settings.chooseNotesFolder', ['change choose notes storage directory', '更换笔记文件夹', '變更筆記資料夾']),
  { ...native('restore-version', 'settings.restorePreviousVersion', ['restore previous backup history version', '恢复历史版本', '還原歷史版本']),
    run: () => nativeCommand('restore-version', app.state?.selected ?? '') },
  native('restore-trash', 'settings.restoreDeletedNote', ['restore deleted note from trash', '从回收站恢复', '從回收站還原']),
  native('rebuild-index', 'settings.rebuildIndex', ['rebuild notes index recovery']),
  native('snippet-add', 'settings.snippetAdd', ['add create new snippet']),
  native('snippet-remove', 'settings.snippetRemove', ['delete remove snippet']),
  native('snippet-placeholder', 'settings.insertPlaceholder', ['insert snippet placeholder'])
];

function adjacentLine(editor, above) {
  return planAdjacentBlockLine(editor.state, above) ?? planAdjacentTextLine(editor.state, above);
}

function insertAdjacentLine(editor, above) {
  let plan = adjacentLine(editor, above);
  if (!plan) return false;
  const cm = getCM(editor);
  if (cm?.state?.vim?.visualMode) {
    Vim.handleKey(cm, '<Esc>', 'user');
    plan = adjacentLine(editor, above);
  }
  if (!plan) return false;
  editor.dispatch(plan);
  if (cm && !cm.state.vim?.insertMode) Vim.handleKey(cm, 'i', 'user');
  editor.focus();
}

function copyScope(editor) {
  const { doc, selection } = editor.state;
  if (selection.ranges.length > 1) return null;
  const line = doc.lineAt(selection.main.head).number;
  const scope = scopeAt(doc, line) ?? (line === 1 && scopesOf(doc).find(s => s.global && s.mode === 'env'));
  return scope?.mode === 'code' || scope?.mode === 'env' ? scope : null;
}

function copyCurrentBlock(editor) {
  const { doc } = editor.state, scope = copyScope(editor);
  if (!scope) return false;
  const from = scope.start < doc.lines ? doc.line(scope.start + 1).from : doc.length;
  const to = doc.line(scope.last).to;
  return copyText(doc.sliceString(from, to), scope.mode);
}

function toggleComments(editor) {
  const lines = selectedLines(editor.state);
  const customCode = blockCodeCommentChanges(editor.state);
  if (editor.state.selection.ranges.length > 1) {
    // No fallback to a partial line comment across code and prose.
    if (!customCode && lines.some(line => isCodeAt(editor.state, line.from))) return;
    const changes = customCode ?? commentChanges(editor.state);
    if (changes.length) editor.dispatch({ changes, userEvent:'input.comment', annotations:isolateHistory.of('full') });
    return;
  }
  if (customCode) {
    if (customCode.length) editor.dispatch({ changes: customCode, userEvent: 'input.comment' });
    return;
  }
  const inCode = lines.length && lines.every(line => isCodeAt(editor.state, line.from));
  if (!inCode || !toggleLineComment(editor)) {
    const changes = commentChanges(editor.state, { includeCode: !!inCode });
    if (changes.length) editor.dispatch({ changes, userEvent: 'input.comment' });
  }
}

// Options with several values open a second level of the palette;
// `current` marks the value in commandState.
const choices = (action, pairs) => () => pairs.map(([value, label, aliases = []]) => ({ label: t(label), aliases: [value, ...aliases], current: commandState[action] === value, run: () => nativeCommand(action, value) }));
// Presets plus the current value when it is not one of them.
const withCurrent = (values, action) => { const value = Number(commandState[action]); return Number.isInteger(value) && !values.includes(value) ? [...values, value].sort((a, b) => b - a) : values; };
const versions = count => t('palette.keepVersions').replace('%d', String(count));
const backups = Object.assign(() => [
  { label: t('settings.off'), aliases: ['off'], current: commandState.backup === 'off', run: () => nativeCommand('backup', 'off') },
  { label: t('settings.backupUnlimited'), aliases: ['unlimited'], current: commandState.backup === 'unlimited', run: () => nativeCommand('backup', 'unlimited') },
  ...withCurrent([10, 20, 50, 100], 'backup').sort((a, b) => a - b).map(count => ({ label: versions(count), aliases: [String(count)], current: commandState.backup === String(count), run: () => nativeCommand('backup', String(count)) }))
], { typed: query => { const count = Number(query.trim()); return Number.isInteger(count) && count >= 1 && count <= 1_000_000 ? { label: versions(count), run: () => nativeCommand('backup', String(count)) } : null; } });

const onOff = [['on', 'palette.on'], ['off', 'settings.off']];
const settingsCommands = [
  { id: 'editor-theme', label: 'settings.editorTheme', group: setting,
    aliases: ['color theme palette style', '配色 主题 样式 切换配色', '配色 主題 樣式 切換配色', 'カラーテーマ スタイル'],
    children: () => {
      // The saved theme is already on the page before the native command state arrives.
      const saved = globalThis.document?.documentElement?.dataset?.editorTheme ?? commandState['editor-theme'];
      return editorThemes.map(theme => ({ label: theme.name, themeId: theme.id,
        aliases: [theme.id, theme.appearance, t(theme.appearance === 'light' ? 'settings.lightThemes' : 'settings.darkThemes')],
        current: saved === theme.id, run: () => nativeCommand('editor-theme', theme.id) }));
    } },
  { id: 'vim-double-escape', label: 'settings.vimDoubleEscape', group: setting, aliases: ['vim escape esc double single hide window', '两次 Esc 退出窗口 关闭窗口', '兩次 Esc 關閉視窗'], children: choices('vim-double-escape', onOff) },
  { id: 'indent', label: 'settings.codeIndentation', group: setting, aliases: ['code indentation indent'], children: choices('indent', [['spaces2', 'settings.indentTwoSpaces'], ['spaces4', 'settings.indentFourSpaces'], ['tabs', 'Tab']]) },
  { id: 'code-line-numbers', label: 'settings.codeLineNumbers', group: setting,
    aliases: ['code line numbers', '绝对行号', '絕對行號'],
    children: choices('code-line-numbers', onOff) },
  { id: 'relative-line-numbers', label: 'settings.relativeCodeLineNumbers', group: setting,
    aliases: ['relative line numbers'], when: () => commandState['code-line-numbers'] === 'on',
    children: choices('relative-line-numbers', onOff) },
  { id: 'language', label: 'settings.language', group: setting, aliases: ['language locale'], children: choices('language', [['system', 'settings.languageSystem'], ['en', 'English'], ['zh-Hans', '简体中文'], ['zh-Hant', '繁體中文'], ['ja', '日本語']]) },
  { id: 'reset-window-size', label: 'settings.resetWindowSize', group: setting, aliases: ['restore reset default window size', '恢复窗口预设大小 恢复默认窗口大小', '恢復視窗預設大小'], run: () => nativeCommand('reset-window-size') },
  { id: 'backup', label: 'settings.automaticBackups', group: setting, aliases: ['automatic backup versions'], children: backups },
  { id: 'login', label: 'settings.launchAtLogin', group: setting, aliases: ['launch at login startup'], children: choices('login', onOff) },
  { id: 'snippets', label: 'palette.manageSnippets', group: setting, aliases: ['snippets text replacement @'], run: () => nativeCommand('snippets') },
  { id: 'onboarding', label: 'settings.restoreGuideNotes', group: setting, aliases: ['restore guide notes onboarding'], run: () => nativeCommand('onboarding') },
  { id: 'help', label: 'settings.openHelp', group: setting, aliases: ['help guide documentation'], run: () => nativeCommand('help') }
];

const definitions = [...editorCommands, ...nativeCommands, ...settingsCommands];
const byId = new Map(definitions.map(command => [command.id, command]));
const bindingKey = (phase, alt, shift, key) => `${phase}:${alt ? 'alt' : ''}:${shift ? 'shift' : ''}:${key}`;
const bindings = new Map(editorCommands.filter(command => command.key).flatMap(command => {
  const keys = [{ key: command.code || command.key, shift: command.shift }, ...(command.alternateKeys || [])];
  return keys.map(({ key, shift }) => [bindingKey(command.phase || 'main', command.alt, shift, key), command]);
}));

// Prefer an explicit physical key when a layout changes the shifted character.
export function commandShortcut(event, phase) {
  if (!event.metaKey || event.ctrlKey) return null;
  return bindings.get(bindingKey(phase, event.altKey, event.shiftKey, event.code))
    ?? bindings.get(bindingKey(phase, event.altKey, event.shiftKey, event.key.toLowerCase())) ?? null;
}

function shortcutLabel(command) {
  if (command.nativeShortcut) return commandState[`${command.id}-shortcut`] || '';
  if (!command.key) return '';
  return `⌘${command.alt ? '⌥' : ''}${command.shift ? '⇧' : ''}${command.key === 'enter' ? '↩' : command.key.toUpperCase()}`;
}
export function commandShortcutLabel(id) { return shortcutLabel(byId.get(id)); }

export function runCommand(command) {
  if (typeof command === 'string') command = byId.get(command);
  const editor = app.editor;
  if (!editor || !command?.run || (command.when && !command.when(editor))) return false;
  return command.run(editor) !== false;
}

export function runShortcut(event, phase) {
  const command = commandShortcut(event, phase), editor = app.editor;
  if (!command || !editor || (command.keyboardWhen && !command.keyboardWhen(editor))) return false;
  // A refused multi-range command must not fall through to a different
  // action, e.g. ⌘Enter inserting blank lines or ⌘C copying masked lines.
  const captureMulti = command.captureMulti && editor.state.selection.ranges.length > 1;
  if (command.when && !command.when(editor) && !command.capture) return !!captureMulti;
  return (event.repeat && !command.repeat) || command.run(editor) !== false || command.capture === true || !!captureMulti;
}

export function availableCommands({ includeUnavailable = false } = {}) {
  const editor = app.editor;
  return definitions.filter(command => command.label && (includeUnavailable || !command.when || (editor && command.when(editor))))
    .map(command => ({ ...command, label: t(typeof command.label === 'function' ? command.label() : command.label),
      group: t(command.group), shortcut: shortcutLabel(command) }));
}
