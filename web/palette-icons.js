// Static subset of lucide-static@1.94.0/icon-nodes.json. See Resources/Lucide-NOTICES.txt.
import nodes from './lucide-icons.json' with { type: 'json' };

// Boop metadata and older Lucide spellings. Exact Lucide names take priority.
const aliases = new Map([
  ['abacus', 'calculator'],
  ['bar-chart-2', 'chart-no-axes-column'],
  ['broom', 'sparkles'],
  ['camel', 'case-sensitive'],
  ['collapse', 'minimize-2'],
  ['color-wheel', 'palette'],
  ['colosseum', 'landmark'],
  ['counter', 'chart-no-axes-column'],
  ['dice', 'dices'],
  ['elephant', 'database'],
  ['filter', 'funnel'],
  ['filtration', 'funnel'],
  ['fingerprint', 'fingerprint-pattern'],
  ['flask', 'flask-conical'],
  ['flip', 'arrow-up-down'],
  ['html', 'code-xml'],
  ['identification', 'key-round'],
  ['kebab', 'case-sensitive'],
  ['link-2', 'link'],
  ['link-horizontal', 'link'],
  ['metamorphose', 'arrow-left-right'],
  ['percentage', 'percent'],
  ['pineapple', 'braces'],
  ['roman', 'hash'],
  ['snake', 'case-sensitive'],
  ['sort-characters', 'arrow-down-a-z'],
  ['sort-numbers', 'arrow-down-0-1'],
  ['table', 'table-2'],
  ['term', 'terminal'],
  ['translation', 'languages'],
  ['trash-2', 'trash'],
  ['unknown', 'terminal'],
  ['watch', 'clock'],
  ['website', 'globe'],
]);

export function iconName(value) {
  const key = typeof value === 'string' ? value.trim().toLowerCase() : '';
  return Object.hasOwn(nodes, key) ? key : aliases.get(key) ?? 'terminal';
}

const commandIcons = {
  'text-scripts': 'terminal', 'manage-scripts': 'terminal', 'repeat-text-script': 'terminal',
  'reload-scripts': 'terminal', 'record-shortcut': 'command',
  'encrypt-note': 'lock', 'lock-note': 'lock', 'decrypt-note': 'key-round', 'unlock-note': 'key-round',
  'move-note-earlier': 'arrow-up-down', 'move-note-later': 'arrow-up-down',
  'previous-note': 'arrow-left-right', 'next-note': 'arrow-left-right',
  'first-note': 'arrow-left-right', 'last-note': 'arrow-left-right',
  'find-note': 'funnel', 'list-attachments': 'link', 'add-attachments': 'link', 'open-attachment': 'link',
  'format-note': 'sparkles', 'delete-note': 'trash', 'restore-trash': 'trash', 'restore-last-note': 'clock',
  'delete-block': 'trash', 'change-block': 'arrow-left-right', 'insert-block': 'braces',
  'code-language': 'code-xml', 'copy-code-block': 'code-xml', 'toggle-task': 'list-checks',
  'toggle-comment': 'quote', 'markdown-heading': 'hash', 'editor-theme': 'palette', language: 'languages',
  'increase-editor-font-size': 'type', 'decrease-editor-font-size': 'type',
  'code-line-numbers': 'hash', 'relative-line-numbers': 'hash', 'rebuild-index': 'database', backup: 'database',
};

export const commandIcon = id => commandIcons[id] ?? 'command';

const cache = new Map();
// Metadata selects a known node list. It never supplies markup, attributes or a URL.
export function paletteIcon(value, className = 'palette-row-icon') {
  const key = iconName(value);
  if (!cache.has(key)) {
    const element = name => document.createElementNS('http://www.w3.org/2000/svg', name);
    const svg = element('svg');
    for (const [attr, val] of Object.entries({
      viewBox: '0 0 24 24', width: 14, height: 14, fill: 'none', stroke: 'currentColor',
      'stroke-width': 2, 'stroke-linecap': 'round', 'stroke-linejoin': 'round',
      'aria-hidden': 'true', focusable: 'false', 'data-icon': key
    })) svg.setAttribute(attr, val);
    for (const [tag, attrs] of nodes[key]) {
      const shape = element(tag);
      for (const [attr, val] of Object.entries(attrs)) shape.setAttribute(attr, val);
      svg.append(shape);
    }
    cache.set(key, svg);
  }
  const icon = cache.get(key).cloneNode(true);
  icon.setAttribute('class', className);
  return icon;
}
