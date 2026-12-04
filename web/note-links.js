import { Prec } from '@codemirror/state';
import { Decoration, EditorView, ViewPlugin } from '@codemirror/view';
import { nativeCommand, nativeHandler } from './app.js';
import { scopeAt } from './features.js';

const candidates = /\b(?:[a-z][a-z0-9+.-]*:\/\/|(?:mailto|tel|sms|facetime|facetime-audio|x-apple\.systempreferences):)[^\s<>"'`，。！？；：、（）【】「」『』“”‘’]*/giu;
const blockedSchemes = new Set(['about:', 'blob:', 'data:', 'file:', 'javascript:', 'vbscript:', 'webkit:']);
const closing = { ')': '(', ']': '[', '}': '{' };
const punctuation = /[.,!?;:]/;

function trimUrl(text) {
  const balance = { '(': 0, '[': 0, '{': 0 };
  for (const char of text.matchAll(/[()[\]{}]/g)) {
    const bracket = char[0], opening = closing[bracket];
    if (opening) balance[opening]--;
    else balance[bracket]++;
  }
  let end = text.length;
  while (end > 0) {
    const char = text[end - 1], opening = closing[char];
    if (opening && balance[opening] < 0) balance[opening]++;
    else if (!punctuation.test(char)) break;
    end--;
  }
  return text.slice(0, end);
}

export function linksInLine(text) {
  const links = [];
  for (const match of text.matchAll(candidates)) {
    const label = trimUrl(match[0]);
    try {
      const url = new URL(label);
      if (!blockedSchemes.has(url.protocol)) links.push({ from: match.index, to: match.index + label.length, url: url.href });
    } catch { /* Leave invalid addresses as ordinary text. */ }
  }
  return links;
}

function decorate(view) {
  const doc = view.state.doc, marks = [];
  let lastLine = 0;
  for (const { from, to } of view.visibleRanges) {
    for (let pos = from; pos <= to;) {
      const line = doc.lineAt(pos);
      pos = line.to + 1;
      if (line.number <= lastLine) continue;
      lastLine = line.number;
      if (scopeAt(doc, line.number)?.mode === 'env') continue;
      for (const link of linksInLine(line.text)) {
        marks.push(Decoration.mark({ class: 'cm-note-url', attributes: { 'data-note-url': link.url, title: link.url } })
          .range(line.from + link.from, line.from + link.to));
      }
    }
  }
  return Decoration.set(marks);
}

const commandOnly = event => event.metaKey && !event.shiftKey && !event.altKey && !event.ctrlKey;

export function installNoteLinkCursor() {
  const root = document.documentElement;
  const sync = event => root.classList.toggle('note-link-command-held', commandOnly(event));
  window.addEventListener('keydown', sync, true);
  window.addEventListener('keyup', sync, true);
  window.addEventListener('pointermove', sync, { capture: true, passive: true });
  window.addEventListener('blur', () => root.classList.remove('note-link-command-held'));
}

const target = event => event.button === 0 && commandOnly(event)
  ? event.target.closest?.('.cm-note-url')?.dataset.noteUrl : null;

export const noteLinks = [
  ViewPlugin.fromClass(class {
    constructor(view) { this.decorations = decorate(view); }
    update(update) {
      if (update.docChanged || update.viewportChanged) this.decorations = decorate(update.view);
    }
  }, { decorations: plugin => plugin.decorations }),
  Prec.highest(EditorView.domEventHandlers({
    mousedown(event) { return !!target(event); },
    click(event) {
      const url = target(event);
      if (!url) return false;
      if (nativeHandler()) nativeCommand('open-note-url', url);
      else window.open(url, '_blank', 'noopener');
      return true;
    }
  }))
];
