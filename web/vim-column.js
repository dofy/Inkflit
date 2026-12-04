import { EditorView } from '@codemirror/view';
import { getCM, Vim } from '@replit/codemirror-vim';
import { nearestEditablePosition } from './block-protection.js';

const columns = new WeakMap();
let logicalLineMotion;

function moveByVisualColumn(cm, head, args, vim, input) {
  logicalLineMotion = this.moveByLines;
  const previous = vim.lastMotion;
  const next = logicalLineMotion.call(this, cm, head, args, vim);
  // Linewise operators and block selections use Vim's own range geometry.
  if (input.operator || vim.visualBlock || vim.visualLine || vim.lastHPos === Infinity) {
    columns.delete(vim);
    return next;
  }
  const view = cm.cm6;
  const from = cm.indexFromPos(head);
  const left = view.contentDOM.getBoundingClientRect().left;
  const start = view.coordsAtPos(from, 1);
  const x = (previous === logicalLineMotion ? columns.get(vim) : undefined) ??
    (start ? start.left - left : undefined);
  if (x === undefined) return next;
  columns.set(vim, x);
  vim.lastHSPos = x;
  if (next.line === head.line) return next;

  const doc = view.state.doc;
  const target = doc.line(Math.max(1, Math.min(doc.lines, next.line + 1)));
  const editable = nearestEditablePosition(doc, target.from, from);
  const line = doc.lineAt(editable);
  const row = view.coordsAtPos(line.from, 1);
  if (!row) return next;
  const position = view.posAtCoords({ x: left + x, y: (row.top + row.bottom) / 2 });
  return position === null ? next : cm.posFromIndex(Math.max(line.from, Math.min(line.to, position)));
}

Vim.defineMotion('moveByVisualColumn', moveByVisualColumn);
Vim.mapCommand('j', 'motion', 'moveByVisualColumn', { forward: true, linewise: true });
Vim.mapCommand('k', 'motion', 'moveByVisualColumn', { forward: false, linewise: true });

export function finishVimColumnMotion(cm) {
  const vim = cm.state.vim;
  // Preserve the motion identity used by Vim's display-line and scroll commands.
  if (vim?.lastMotion === moveByVisualColumn) vim.lastMotion = logicalLineMotion;
}

export const vimColumnSelection = EditorView.updateListener.of(update => {
  const cm = getCM(update.view);
  if (update.docChanged || (update.selectionSet && !cm?.curOp?.isVimOp)) columns.delete(cm?.state.vim);
});
