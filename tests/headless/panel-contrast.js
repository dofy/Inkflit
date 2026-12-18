import { ok } from './checks.js';

// Sample the resolved color-mix values in an 8-bit sRGB canvas. The panel,
// badges, highlights and active rows all paint opaque backgrounds.
const context = document.createElement('canvas').getContext('2d', { willReadFrequently: true });
const luminances = new Map();
function luminance(color) {
  if (!luminances.has(color)) {
    context.clearRect(0, 0, 1, 1);
    context.fillStyle = color;
    context.fillRect(0, 0, 1, 1);
    const rgba = context.getImageData(0, 0, 1, 1).data;
    ok(rgba[3] === 255, 'expected an opaque panel color: ' + color);
    const [r, g, b] = Array.from(rgba, byte => {
      const c = byte / 255;
      return c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4;
    });
    luminances.set(color, 0.2126 * r + 0.7152 * g + 0.0722 * b);
  }
  return luminances.get(color);
}

function background(node) {
  const value = getComputedStyle(node).backgroundColor;
  return value === 'rgba(0, 0, 0, 0)' ? background(node.parentElement) : value;
}

export function measurePanel() {
  const root = document.querySelector('.palette:not([hidden]) .palette-card, #block-menu:not([hidden])');
  const minima = {};
  function sample(node, kind, color = getComputedStyle(node).color) {
    const fg = luminance(color), bg = luminance(background(node));
    const ratio = (Math.max(fg, bg) + 0.05) / (Math.min(fg, bg) + 0.05);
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
