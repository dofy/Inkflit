import { Vim } from '@replit/codemirror-vim';
import { app, nativeHandler } from './app.js';
import { visibleCopiedText } from './block-protection.js';
import { environmentCommandBlocked } from './environment-view.js';

// Preserve clipboard integration across protected note sessions.
const registers = Object.getPrototypeOf(Vim.getRegisterController());
const defaultClipboard = Symbol('default clipboard');
const explicitClipboard = Symbol('explicit clipboard');
let synchronize = false;

export function setVimClipboardSync(value) { synchronize = !!value; }

const unnamed = name => !name || name === '"';

function writeClipboard(text, linewise, blockwise) {
  window.prompt('inkflit-vim-clipboard-write', JSON.stringify({ text, linewise: !!linewise, blockwise: !!blockwise }));
}

function clipboardText(text, operator, linewise, blockwise) {
  if (!linewise) return text;
  // Vim includes the preceding separator when deleting the sole final line.
  if (operator === 'delete' && !blockwise && text.startsWith('\n') && app.keyStartDoc) {
    const before = app.keyStartDoc;
    const last = before.line(before.lines);
    if (app.editor?.state.doc.length === last.from - 1 && text === '\n' + last.text) text = last.text;
  }
  return text.endsWith('\n') ? text : text + '\n';
}

// Vim always runs its own paste action, including its cursor and history handling.
// A system register is resolved only when that action asks for its text.
function readClipboardRegister() {
  const stored = JSON.parse(window.prompt('inkflit-vim-clipboard-read') ?? 'null');
  const text = stored?.text.replace(/\r\n?/g, '\n') ?? '';
  const linewise = stored?.linewise ?? text.endsWith('\n');
  const value = linewise && text && !text.endsWith('\n') ? text + '\n' : text;
  return { linewise, blockwise: !!stored?.blockwise, toString: () => value };
}

const getRegister = registers.getRegister;
registers.getRegister = function (name) {
  if (name === explicitClipboard || (name === defaultClipboard && synchronize)) return readClipboardRegister();
  return getRegister.call(this, name === defaultClipboard ? undefined : name);
};

const pushText = registers.pushText;
registers.pushText = function (name, operator, text, linewise, blockwise) {
  if ((operator === 'delete' || operator === 'change') && environmentCommandBlocked(app.editor)) return;
  if (app.editor && typeof text === 'string') text = visibleCopiedText(text, app.editor.state);
  const native = (name === '+' || synchronize) && nativeHandler();
  if (name === '+' && native) {
    text = clipboardText(text, operator, linewise, blockwise);
    this.getRegister('+').setText(text, linewise, blockwise);
    this.unnamedRegister.setText(text, linewise, blockwise);
    if (text) writeClipboard(text, linewise, blockwise);
    return;
  }
  pushText.call(this, name, operator, text, linewise, blockwise);
  if (native && synchronize && unnamed(name) && ['yank', 'delete', 'change'].includes(operator)) {
    const copied = clipboardText(text, operator, linewise, blockwise);
    if (copied) writeClipboard(copied, linewise, blockwise);
  }
};

const findKey = Vim.findKey;
Vim.findKey = function (cm, key, origin) {
  const mode = cm.state.vim, input = mode?.inputState;
  const put = (key === 'p' || key === 'P') && input && !input.operator && !mode.insertMode && !mode.expectLiteralNext
    && /^\d*[\[\]]?$/.test(input.keyBuffer.join(''));
  const name = input?.registerName;
  const clipboard = put && (name === '+' ? explicitClipboard : synchronize && unnamed(name) && defaultClipboard);
  const run = findKey.call(this, cm, key, origin);
  if (!run || !clipboard || !nativeHandler()) return run;
  return () => {
    if (mode.inputState !== input) return run();
    input.registerName = clipboard;
    try { return run(); }
    finally {
      // The completed action saves its input state for dot-repeat.
      if (mode.inputState === input) input.registerName = name;
    }
  };
};
