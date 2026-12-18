import { isolateHistory } from '@codemirror/commands';
import { EditorSelection } from '@codemirror/state';
import { syntaxTree } from '@codemirror/language';
import { isCodeAt, selectedLines } from './comments.js';
import { scopesOf } from './features.js';

const inlineFormats = {
  bold: { node: 'StrongEmphasis', marker: '**' },
  italic: { node: 'Emphasis', marker: '*' },
  strike: { node: 'Strikethrough', marker: '~~' }
};
const quotePrefix = /^(?:[ \t]*>[ \t]?)+/;
const linePrefix = /^([ \t]*)(?:(>|(?:#{1,6}|[-+*]|\d{1,9}[.)])(?=[ \t]|$))[ \t]*)?/;
const taskPrefix = /^\[[ xX]\](?:\s|$)/;

export function canFormatMarkdown(state) {
  const scopes = scopesOf(state.doc);
  return selectedLines(state).every(line =>
    !scopes.some(scope => scope.start <= line.number && line.number <= scope.end) && !isCodeAt(state, line.from));
}

function inlineMarks(state, from, to, type) {
  for (let node = syntaxTree(state).resolveInner(from, 1); node; node = node.parent) {
    if (node.name !== type) continue;
    const opening = node.firstChild, closing = node.lastChild;
    const cursorInside = from === to && opening.to <= from && from <= closing.from;
    const contentSelected = from < to && node.from <= from && to <= node.to
      && from < closing.from && opening.to < to;
    if (cursorInside || contentSelected) {
      return [{ from: opening.from, to: opening.to }, { from: closing.from, to: closing.to }];
    }
  }
  return null;
}

function insideMarkdownLiteral(state, position) {
  const tree = syntaxTree(state);
  if (tree.resolveInner(position, -1).name === 'URL') return true;
  for (let node = tree.resolveInner(position, 1); node; node = node.parent) {
    if (node.name === 'URL') return true;
    if (node.name === 'InlineCode') return node.from < position && position < node.to;
  }
  return false;
}

function inlineContentStart(line) {
  const quote = quotePrefix.exec(line.text)?.[0].length ?? 0;
  const rest = line.text.slice(quote);
  const prefix = linePrefix.exec(rest)[0];
  const task = /^\[[ xX]\][ \t]+/.exec(rest.slice(prefix.length))?.[0].length ?? 0;
  return line.from + quote + prefix.length + task;
}

function formatTransaction(state, edits, cursors = new Map()) {
  if (!edits.length) return null;
  const changes = state.changes(edits);
  return {
    changes, selection: EditorSelection.create(state.selection.ranges.map(range =>
      cursors.has(range) ? EditorSelection.cursor(changes.mapPos(range.from, -1) + cursors.get(range)) : range.map(changes)
    ), state.selection.mainIndex),
    userEvent: 'input.markdown', annotations: isolateHistory.of('full'), scrollIntoView: true
  };
}

export function planMarkdownInline(state, name) {
  const format = inlineFormats[name];
  if (!format || !canFormatMarkdown(state)) return null;
  const edits = [], cursors = new Map(), removed = new Set();
  for (const range of state.selection.ranges) {
    const parts = inlineEdits(state, range, format);
    if (!parts?.length) return null;
    for (const edit of parts) {
      // Two cursors may remove the same pair of delimiters.
      if (edit.to !== undefined) {
        if (removed.has(edit.from)) continue;
        removed.add(edit.from);
      } else if (range.empty) cursors.set(range, format.marker.length);
      edits.push(edit);
    }
  }
  return formatTransaction(state, edits, cursors);
}

function inlineEdits(state, range, format) {
  const { from, to, empty } = range;
  const { node, marker } = format;
  if (empty) {
    if (from < inlineContentStart(state.doc.lineAt(from)) || insideMarkdownLiteral(state, from)) return null;
    const marks = inlineMarks(state, from, to, node);
    return marks ?? [{ from, insert: marker + marker }];
  }
  const parts = selectedLines(state, [range]).flatMap(line => {
    const start = Math.max(from, inlineContentStart(line));
    const end = Math.min(to, line.to);
    if (start >= end) return [];
    const text = state.sliceDoc(start, end);
    const left = start + text.length - text.trimStart().length;
    const right = start + text.trimEnd().length;
    if (left >= right || insideMarkdownLiteral(state, left) || insideMarkdownLiteral(state, right)) return [];
    return [{ left, right, marks: inlineMarks(state, left, right, node) }];
  });
  return parts.every(part => part.marks)
    ? parts.flatMap(part => part.marks)
    : parts.filter(part => !part.marks).flatMap(({ left, right }) => [{ from: left, insert: marker }, { from: right, insert: marker }]);
}

export function planMarkdownLines(state, style) {
  if (!canFormatMarkdown(state)) return null;
  const lines = selectedLines(state);
  const formats = lines.flatMap(line => {
    if (lines.length > 1 && !line.text.trim()) return [];
    const [prefix, indent, marker = ''] = linePrefix.exec(line.text);
    const content = line.text.slice(prefix.length);
    if (taskPrefix.test(content)) return [];
    // A Setext heading spans two lines. Keep both lines together when it is selected.
    for (let node = syntaxTree(state).resolveInner(line.from, 1); node; node = node.parent) {
      if (node.name.startsWith('SetextHeading')) return [];
    }
    const current = marker.startsWith('#') ? marker : marker === '>' ? 'quote'
      : /^\d/.test(marker) ? 'ordered' : marker ? 'bullet' : '';
    return [{ from: line.from + indent.length, to: line.from + prefix.length, current }];
  });
  if (state.selection.ranges.length > 1 && formats.length !== lines.length) return null;
  const remove = formats.every(line => line.current === style);
  const changes = formats.map(({ from, to }, index) => ({
    from, to, insert: remove ? '' : style === 'ordered' ? `${index + 1}. `
      : style === 'bullet' ? '- ' : style === 'quote' ? '> ' : `${style} `
  }));
  const prefixes = new Map(changes.map(edit => [state.doc.lineAt(edit.from).number, edit]));
  const cursors = new Map();
  for (const range of state.selection.ranges) {
    const edit = prefixes.get(state.doc.lineAt(range.head).number);
    if (range.empty && edit && range.head <= edit.to) cursors.set(range, Math.max(0, edit.from - range.head) + edit.insert.length);
  }
  return formatTransaction(state, changes, cursors);
}
