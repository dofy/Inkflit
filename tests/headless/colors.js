import { ok } from './checks.js';

// Sample the resolved color-mix values in an 8-bit sRGB canvas.
const context = document.createElement('canvas').getContext('2d', { willReadFrequently: true });
const luminances = new Map();
function luminance(color) {
  if (!luminances.has(color)) {
    context.clearRect(0, 0, 1, 1);
    context.fillStyle = color;
    context.fillRect(0, 0, 1, 1);
    const rgba = context.getImageData(0, 0, 1, 1).data;
    ok(rgba[3] === 255, 'expected an opaque color: ' + color);
    const [r, g, b] = Array.from(rgba, byte => {
      const c = byte / 255;
      return c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4;
    });
    luminances.set(color, 0.2126 * r + 0.7152 * g + 0.0722 * b);
  }
  return luminances.get(color);
}

export function contrast(foreground, background, paper) {
  if (paper) {
    context.fillStyle = paper;
    context.fillRect(0, 0, 1, 1);
    context.fillStyle = background;
    context.fillRect(0, 0, 1, 1);
    const [r, g, b] = context.getImageData(0, 0, 1, 1).data;
    background = 'rgb(' + [r, g, b].join(',') + ')';
  }
  const fg = luminance(foreground), bg = luminance(background);
  return (Math.max(fg, bg) + 0.05) / (Math.min(fg, bg) + 0.05);
}
