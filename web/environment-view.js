import { EditorState, StateEffect, StateField } from '@codemirror/state';
import { Decoration, EditorView, ViewPlugin, WidgetType } from '@codemirror/view';
import { Vim } from '@replit/codemirror-vim';
import { environmentEntry, environmentMask, environmentValueForCopy } from './environment.js';
import { environmentValueTokens } from './environment-highlighting.js';
import { scopeAt, scopesOf } from './features.js';
import { lang, t } from './i18n.js';
import { copyText } from './clipboard.js';

const reveal = StateEffect.define();
const changeMode = StateEffect.define();
const vimMode = StateField.define({
  create: () => 'off',
  update: (mode, tr) => tr.effects.find(effect => effect.is(changeMode))?.value ?? mode
});

export function syncEnvironmentVimMode(view, mode) {
  const next = mode === 'visual' ? 'normal' : mode === 'replace' ? 'insert' : mode;
  if (view.state.field(vimMode) !== next) view.dispatch({ effects: changeMode.of(next) });
}

function environmentLineAt(doc, pos) {
  const line = doc.lineAt(pos);
  return scopeAt(doc, line.number)?.mode === 'env' ? line.from : null;
}

const revealedLine = StateField.define({
  create: () => null,
  update(position, tr) {
    const currentLine = () => environmentLineAt(tr.newDoc, tr.newSelection.main.head);
    for (const effect of tr.effects) {
      if (effect.is(reveal)) return effect.value;
      if (effect.is(changeMode)) return effect.value === 'insert' ? currentLine() : null;
    }
    if (tr.startState.field(vimMode) === 'insert') {
      // An explicit hide lasts until the caret enters another line.
      const current = currentLine();
      if (current === null || position !== null) return current;
      const previous = environmentLineAt(tr.startState.doc, tr.startState.selection.main.head);
      return previous !== null && tr.changes.mapPos(previous) === current ? null : current;
    }
    if (position === null || !tr.docChanged) return position;
    // Only edits within the revealed value retain visibility. A replacement
    // or a line split must never transfer the reveal to another entry.
    const line = tr.startState.doc.lineAt(position), entry = environmentEntry(line.text);
    let keep = !!entry;
    tr.changes.iterChanges((from, to, _fromB, _toB, inserted) => {
      if (!entry || from < line.from + entry.valueFrom || to > line.to || inserted.lines > 1) keep = false;
    });
    return keep ? position : null;
  }
});

export function hideEnvironmentValue(view) {
  if (view && view.state.field(revealedLine) !== null) view.dispatch({ effects: reveal.of(null) });
}

// Vim writes deleted text to its registers and can enter Insert even when
// CodeMirror rejects the edit. Keep that bookkeeping with the actual command.
let activeCommand;
export const environmentCommandBlocked = view => activeCommand?.blocked && activeCommand.view === view;
export function runEnvironmentCommand(cm, run) {
  const view = cm.cm6;
  if (activeCommand || cm.state.vim?.insertMode || !scopesOf(view.state.doc).some(scope => scope.mode === 'env')) return run();
  const { selection, doc } = view.state;
  activeCommand = { view, blocked: false };
  try {
    const result = run();
    if (activeCommand.blocked) {
      if (cm.state.vim?.insertMode) Vim.exitInsertMode(cm, true);
      if (view.state.doc === doc && !view.state.selection.eq(selection)) view.dispatch({ selection });
    }
    return result;
  } finally { activeCommand = null; }
}

// Let Vim own spacing, counts, cursor placement and undo. Only its Normal J
// action may extend a masked value, never gJ, a literal J or a raw edit.
Vim.defineAction('joinEnvironmentLines', function (cm, args, vim) {
  const command = activeCommand;
  if (!command || command.view !== cm.cm6) return this.joinLines(cm, args, vim);
  const doc = command.view.state.doc, line = cm.getCursor().line + 1;
  // Vim otherwise moves to column zero when there is no next line.
  if (line === doc.lines && scopeAt(doc, line)?.mode === 'env') return;
  command.joining = true;
  try { return this.joinLines(cm, args, vim); }
  finally { command.joining = false; }
});
Vim.mapCommand('J', 'action', 'joinEnvironmentLines', {}, { context: 'normal', isEdit: true });

function safeEnvironmentJoin(tr, from, to, inserted) {
  const doc = tr.startState.doc, first = doc.lineAt(from), second = doc.lineAt(to);
  // Only the newline and the next line's indentation can be replaced.
  if (from !== first.to || second.number !== first.number + 1) return false;
  const tail = second.text.trimStart();
  if (to !== second.to - tail.length || inserted.toString() !== (tail ? ' ' : '')) return false;

  const left = scopeAt(doc, first.number), right = scopeAt(doc, second.number);
  if (left?.mode !== 'env' && right?.mode !== 'env') {
    // Headers and fences have no body scope, even next to other markers.
    const touches = n => n === first.number || n === second.number;
    return !scopesOf(doc).some(s => s.mode === 'env' && (touches(s.start) || s.closed && touches(s.end)));
  }
  if (left !== right || scopeAt(tr.newDoc, first.number)?.mode !== 'env') return false;
  // Joining a comment to an entry, for example, would unmask the second value.
  if (!environmentEntry(first.text) && !environmentEntry(second.text)) return true;
  return environmentEntry(tr.newDoc.line(first.number).text) !== null;
}

// Check the whole transaction, including edits that start in a key or on the
// previous line. Removing a delimiter or joining lines can expose a value
// without directly replacing any of its characters.
const protectHiddenValues = EditorState.changeFilter.of(tr => {
  const state = tr.startState;
  if (!tr.docChanged || state.field(vimMode) === 'off' || tr.isUserEvent('input.block') ||
      tr.isUserEvent('undo') || tr.isUserEvent('redo')) return true;
  const command = activeCommand?.view.state === state ? activeCommand : null;
  if (command?.blocked) return false;
  const doc = state.doc, shown = state.field(revealedLine);
  let allowed = true;
  tr.changes.iterChanges((from, to, _fromB, _toB, inserted) => {
    if (command?.joining) {
      allowed &&= safeEnvironmentJoin(tr, from, to, inserted);
      return;
    }
    const last = doc.lineAt(to).number;
    for (let n = doc.lineAt(from).number; allowed && n <= last; n++) {
      if (scopeAt(doc, n)?.mode !== 'env') continue;
      const line = doc.line(n), entry = environmentEntry(line.text);
      if (!entry || shown === line.from) continue;
      // dd includes the following separator, or the preceding one at EOF.
      if (!inserted.length && from <= line.from && to >= line.to && (from < line.from || to > line.to)) continue;
      const after = tr.newDoc.lineAt(tr.changes.mapPos(line.from + entry.valueFrom, -1));
      const next = environmentEntry(after.text);
      allowed = !!next && scopeAt(tr.newDoc, after.number)?.mode === 'env' &&
        after.text.slice(next.valueFrom) === line.text.slice(entry.valueFrom);
    }
  });
  if (!allowed && command) command.blocked = true;
  return allowed;
});

function button(label, content, action) {
  const element = document.createElement('button');
  element.type = 'button';
  element.title = t(label);
  element.setAttribute('aria-label', element.title);
  element.append(content);
  element.addEventListener('mousedown', event => event.preventDefault());
  element.addEventListener('click', event => { event.preventDefault(); action(element); });
  return element;
}

class ValueToggle extends WidgetType {
  constructor(shown, empty) { super(); this.shown = shown; this.empty = empty; this.language = lang(); }
  eq(other) { return this.shown === other.shown && this.empty === other.empty && this.language === other.language; }
  toDOM(view) {
    const label = this.shown ? 'env.hide' : 'env.show';
    const content = this.shown ? envIcon('hide') : this.empty ? '∅' : environmentMask;
    const toggle = button(label, content, element => {
      const line = view.state.doc.lineAt(view.posAtDOM(element));
      view.dispatch({ effects: reveal.of(this.shown ? null : line.from), selection: { anchor: line.to } });
      view.focus();
    });
    toggle.className = 'env-toggle';
    toggle.setAttribute('aria-expanded', String(this.shown));
    return toggle;
  }
}

const envIconPaths = {
  hide: 'M3 3l18 18 M9.5 5.5A10 10 0 0 1 12 5c6 0 10 7 10 7a20 20 0 0 1-3 3.8 M6.1 6.1A22 22 0 0 0 2 12s4 7 10 7a12 12 0 0 0 5.5-1.5 M10 10a2.8 2.8 0 0 0 4 4',
  key: 'M11.3 10.5a4.5 4.5 0 1 0 0 3H15V16h3v-2.5h3v-3Z M6 12h.01',
  value: 'M9 4H8a2 2 0 0 0-2 2v3a3 3 0 0 1-3 3 3 3 0 0 1 3 3v3a2 2 0 0 0 2 2h1 M15 4h1a2 2 0 0 1 2 2v3a3 3 0 0 0 3 3 3 3 0 0 0-3 3v3a2 2 0 0 1-2 2h-1',
  pair: 'M7 16H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h9a2 2 0 0 1 2 2v2 M10 8h9a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2h-9a2 2 0 0 1-2-2v-9a2 2 0 0 1 2-2Z M12 14.5h5',
};

function envIcon(name) {
  const ns = 'http://www.w3.org/2000/svg';
  const svg = document.createElementNS(ns, 'svg'), path = document.createElementNS(ns, 'path');
  svg.setAttribute('viewBox', '0 0 24 24');
  svg.setAttribute('aria-hidden', 'true');
  path.setAttribute('d', envIconPaths[name]);
  svg.append(path);
  return svg;
}

class CopyEntry extends WidgetType {
  constructor() { super(); this.language = lang(); }
  eq(other) { return this.language === other.language; }
  toDOM(view) {
    const group = document.createElement('span');
    group.className = 'env-copy';
    for (const part of ['key', 'value', 'pair']) {
      const label = 'env.copy.' + part;
      group.append(button(label, envIcon(part), () => {
        const line = view.state.doc.lineAt(view.posAtDOM(group)), entry = environmentEntry(line.text);
        if (!entry) return;
        let text = line.text;
        if (part === 'key') text = entry.key;
        else if (part === 'value') text = environmentValueForCopy(line.text.slice(entry.valueFrom));
        copyText(text, 'env');
      }));
    }
    return group;
  }
}

const keyMark = Decoration.mark({ class: 'cm-env-key' });
const envLine = Decoration.line({ class: 'cm-env-line' });
const valueMarks = new Map();
function valueMark(kind) {
  if (!valueMarks.has(kind)) valueMarks.set(kind, Decoration.mark({ class: 'cm-env-value cm-env-' + kind }));
  return valueMarks.get(kind);
}

function decorate(view) {
  const { state } = view, doc = state.doc, shown = state.field(revealedLine), ranges = [];
  const copy = Decoration.widget({ widget: new CopyEntry(), side: 2 });
  for (const scope of scopesOf(doc)) {
    if (scope.mode !== 'env') continue;
    for (let n = scope.start + 1; n <= scope.last; n++) {
      if (scopeAt(doc, n) !== scope) continue;
      const line = doc.line(n), entry = environmentEntry(line.text);
      if (!entry) continue;
      const keyFrom = line.from + entry.keyFrom, valueFrom = line.from + entry.valueFrom;
      ranges.push(envLine.range(line.from), keyMark.range(keyFrom, keyFrom + entry.key.length), copy.range(line.to));
      const visible = shown === line.from, widget = new ValueToggle(visible, valueFrom === line.to);
      if (visible) {
        const value = line.text.slice(entry.valueFrom);
        for (const { from, to, kind } of environmentValueTokens(entry.key, value)) {
          ranges.push(valueMark(kind).range(valueFrom + from, valueFrom + to));
        }
      }
      if (!visible && valueFrom < line.to) ranges.push(Decoration.replace({ widget }).range(valueFrom, line.to));
      else ranges.push(Decoration.widget({ widget, side: 1 }).range(line.to));
    }
  }
  return Decoration.set(ranges, true);
}

// Vim draws its own copy of the character under its block cursor, outside the line DOM.
const cursorMask = EditorView.editorAttributes.compute(['selection', 'doc', revealedLine], state => {
  const hidden = state.selection.ranges.some(({ anchor, head }) => {
    const pos = anchor < head && state.sliceDoc(head, head + 1) !== '\n' ? head - 1 : head;
    const line = state.doc.lineAt(pos);
    if (scopeAt(state.doc, line.number)?.mode !== 'env' || state.field(revealedLine) === line.from) return false;
    const entry = environmentEntry(line.text);
    return entry && pos >= line.from + entry.valueFrom && pos < line.to;
  });
  return hidden ? { class: 'cm-env-mask-cursor' } : {};
});

export const environmentEditor = [vimMode, revealedLine, protectHiddenValues, cursorMask, ViewPlugin.fromClass(class {
  constructor(view) {
    this.language = lang();
    this.decorations = decorate(view);
    this.hide = () => hideEnvironmentValue(view);
    this.focus = () => {
      if (view.state.field(vimMode) === 'insert') {
        view.dispatch({ effects: reveal.of(environmentLineAt(view.state.doc, view.state.selection.main.head)) });
      }
    };
    window.addEventListener('blur', this.hide);
    window.addEventListener('focus', this.focus);
  }
  update(update) {
    if (update.docChanged || this.language !== lang() || update.startState.field(revealedLine) !== update.state.field(revealedLine)) {
      this.language = lang();
      this.decorations = decorate(update.view);
    }
  }
  destroy() {
    window.removeEventListener('blur', this.hide);
    window.removeEventListener('focus', this.focus);
  }
}, { decorations: plugin => plugin.decorations })];
