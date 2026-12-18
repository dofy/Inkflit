import { Decoration, WidgetType } from '@codemirror/view';
import { copyBlockBody } from './clipboard.js';
import { environmentEntry } from './environment.js';
import { calculationModes, enclosingBlock, scopeAt } from './features.js';
import { t } from './i18n.js';
import { paletteIcon } from './palette-icons.js';
import { isChecklistItem, taskMarker } from './tasks.js';

const icons = {
  list: 'list-checks', code: 'code-xml', env: 'key-round',
  math: 'calculator', sum: 'sigma', avg: 'percent', count: 'hash',
};
const lines = new Map();

function line(classes, at) {
  if (!lines.has(classes)) lines.set(classes, Decoration.line({ class: classes }));
  return lines.get(classes).range(at);
}

function summaryNode({ mode, text, complete }, global = false) {
  const node = document.createElement('span');
  node.className = (global ? 'cm-global-summary' : 'block-summary') + (complete ? ' is-complete' : '');
  if (mode === 'env') node.append(paletteIcon('lock', 'block-lock'));
  node.append(text);
  return node;
}

class GlobalSummary extends WidgetType {
  constructor(summary) { super(); this.summary = summary; }
  eq(other) { return this.summary.mode === other.summary.mode && this.summary.text === other.summary.text; }
  toDOM() { return summaryNode(this.summary, true); }
}

// Count with the same predicates as the task widgets and value masks.
// Never put environment keys, values or their lengths into the header.
export function decorateCard(doc, scope, decorations) {
  const { mode, start, last, global, closed } = scope;
  if (!Object.hasOwn(icons, mode) || (!global && scope.kind !== 'block')) return null;
  const calc = calculationModes.has(mode);
  const body = 'cm-card-line cm-card-' + mode + (calc ? ' cm-calc-line' : '') +
    (mode === 'code' || mode === 'math' ? ' cm-code-line' : '');
  let total = 0, done = 0, hasCode = false;
  // Calculation totals come from the existing analysis. Global calculation
  // lines get their syntax classes in feature-view and need no second pass.
  const end = global && calc ? start : last;
  for (let n = start + 1; n <= end; n++) {
    // analyzeScopes returns enriched copies, so check the global flag, not identity.
    if (global && !scopeAt(doc, n)?.global) continue;
    const row = doc.line(n);
    if (!global) decorations.push(line(body + (!closed && n === last ? ' cm-card-unclosed' : ''), row.from));
    if (mode === 'list' && isChecklistItem(row)) {
      total++;
      if (taskMarker(row)?.checked) done++;
    } else if (mode === 'env' && environmentEntry(row.text)) {
      total++;
    } else if (mode === 'code') {
      total++;
      hasCode ||= /\S/.test(row.text);
    }
  }
  const summary = calc ? {
    mode, text: mode === 'math' ? '= ' + scope.results.length : String(scope.stats?.count ?? scope.stats?.items ?? 0),
  } : {
    mode, complete: mode === 'list' && total > 0 && done === total, empty: mode === 'code' && !hasCode,
    text: mode === 'list' ? done + ' / ' + total : mode === 'code' ? (hasCode ? total : 0) + ' L' : String(total),
  };
  if (global) {
    decorations.push(line('cm-global-header-line', 0));
    decorations.push(Decoration.widget({ widget: new GlobalSummary(summary), side: 1 }).range(doc.line(1).to));
    return null;
  }
  return summary;
}

export function markCardEdges(doc, scope, card, decorations) {
  const mode = card ? ' cm-card-' + scope.mode : '';
  let header = card ? ' cm-card-header' + mode : '';
  if (card && scope.last === scope.start) header += ' cm-card-empty' + (scope.closed ? '' : ' cm-card-unclosed');
  decorations.push(line('cm-block-header-line' + header, doc.line(scope.start).from));
  if (scope.closed) {
    const footer = card && scope.summary ? ' cm-card-summary' : '';
    decorations.push(line('cm-block-end-line' + (card ? ' cm-card-end' + mode : '') + footer, doc.line(scope.end).from));
  }
}

function copyButton(view, start, empty) {
  const button = document.createElement('button');
  button.type = 'button';
  button.className = 'block-copy';
  button.disabled = empty;
  button.tabIndex = -1;
  button.title = t('palette.copyCodeBlock');
  button.setAttribute('aria-label', button.title);
  button.append(paletteIcon('copy', 'block-icon'));
  button.addEventListener('mousedown', event => event.preventDefault());
  button.addEventListener('click', event => {
    event.preventDefault();
    // A same-size edit can reuse the header. Read the clicked block from the
    // current document, without moving the user's selection into it.
    if (button.disabled || !view.contentDOM.contains(button)) return;
    const { doc } = view.state, current = enclosingBlock(doc, start);
    if (current?.kind === 'block' && current.start === start && current.mode === 'code') copyBlockBody(doc, current);
  });
  return button;
}

export function finishCardHeader(view, wrap, button, scope, summary) {
  button.prepend(paletteIcon(icons[scope.mode], 'block-icon'));
  if (calculationModes.has(scope.mode)) {
    // Calculation cards have no secondary actions or language selector.
    wrap.append(summaryNode(summary));
    return;
  }
  const main = document.createElement('span'), meta = document.createElement('span');
  main.className = 'block-header-main';
  meta.className = 'block-header-meta';
  main.append(...wrap.childNodes);
  meta.append(summaryNode(summary));
  if (scope.mode === 'code') meta.append(copyButton(view, scope.start, summary.empty));
  wrap.append(main, meta);
}
