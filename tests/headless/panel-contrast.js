import { ok } from './checks.js';
import { contrast } from './colors.js';

function background(node) {
  const value = getComputedStyle(node).backgroundColor;
  return value === 'rgba(0, 0, 0, 0)' ? background(node.parentElement) : value;
}

export function measurePanel() {
  const root = document.querySelector('.palette:not([hidden]) .palette-card, #block-menu:not([hidden])');
  const minima = {};
  function sample(node, kind, color = getComputedStyle(node).color) {
    const ratio = contrast(color, background(node));
    minima[kind] = Math.min(minima[kind] ?? Infinity, ratio);
    ok(ratio >= (kind === 'icon' || kind === 'bar' ? 3 : 4.5),
      [document.documentElement.dataset.editorTheme, node.tagName, node.className, kind, ratio].join(' '));
  }
  for (const node of root.querySelectorAll('input, span, bdi, kbd, small, mark, button:enabled, svg[data-icon]')) {
    if (!node.getClientRects().length) continue;
    if (node.matches('input:placeholder-shown')) {
      const placeholder = getComputedStyle(node, '::placeholder');
      ok(placeholder.opacity === '1', 'dimmed placeholder');
      sample(node, 'text', placeholder.color);
    }
    if (node.matches('svg, .palette-row-more, .palette-row-check')) sample(node, 'icon');
    else if (node.matches('mark')) sample(node, node.closest('[aria-selected=true]') ? 'activeMark' : 'mark');
    else if (node.matches('input') || [...node.childNodes].some(c => c.nodeType === 3 && c.data.trim())) {
      sample(node, 'text');
    }
  }
  const selected = root.querySelector('[role=option][aria-selected=true]');
  if (selected) {
    const shadow = getComputedStyle(selected).boxShadow;
    ok(shadow.includes('2.5px'), 'missing selection bar');
    sample(selected, 'bar', shadow.match(/rgb\([^)]+\)/)[0]);
  }
  return minima;
}
