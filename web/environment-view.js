import { StateEffect, StateField } from '@codemirror/state';
import { Decoration, EditorView, ViewPlugin, WidgetType } from '@codemirror/view';
import { environmentEntry, environmentMask } from './environment.js';
import { scopeAt, scopesOf } from './features.js';
import { lang, t } from './i18n.js';
import { copyText } from './clipboard.js';

const reveal = StateEffect.define();
const revealedLine = StateField.define({
  create: () => null,
  update(position, tr) {
    for (const effect of tr.effects) if (effect.is(reveal)) return effect.value;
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
        else if (part === 'value') text = line.text.slice(entry.valueFrom);
        copyText(text, 'env');
      }));
    }
    return group;
  }
}

const keyMark = Decoration.mark({ class: 'cm-env-key' });
const envLine = Decoration.line({ class: 'cm-env-line' });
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

export const environmentEditor = [revealedLine, cursorMask, ViewPlugin.fromClass(class {
  constructor(view) {
    this.language = lang();
    this.decorations = decorate(view);
    this.hide = () => hideEnvironmentValue(view);
    window.addEventListener('blur', this.hide);
  }
  update(update) {
    if (update.docChanged || this.language !== lang() || update.startState.field(revealedLine) !== update.state.field(revealedLine)) {
      this.language = lang();
      this.decorations = decorate(update.view);
    }
  }
  destroy() {
    window.removeEventListener('blur', this.hide);
  }
}, { decorations: plugin => plugin.decorations })];
