import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const rgb = hex => hex.slice(1).match(/../g).map(byte => parseInt(byte, 16));
function luminance(channels) {
  const [red, green, blue] = channels.map(channel => {
    const value = channel / 255;
    return value <= 0.04045 ? value / 12.92 : ((value + 0.055) / 1.055) ** 2.4;
  });
  return 0.2126 * red + 0.7152 * green + 0.0722 * blue;
}
function contrast(first, second) {
  const amounts = [luminance(first), luminance(second)];
  return (Math.max(...amounts) + 0.05) / (Math.min(...amounts) + 0.05);
}

test('all VS Code themes keep text legible over editor, code and selection surfaces', () => {
  const themes = JSON.parse(readFileSync(new URL('../Resources/EditorThemes.json',import.meta.url),'utf8'));
  assert.equal(themes.length, 12);
  assert.equal(new Set(themes.map(theme => theme.id)).size, themes.length);
  assert.equal(themes.filter(theme => theme.appearance === 'light').length, 5);
  assert.equal(themes.filter(theme => theme.appearance === 'dark').length, 7);
  for (const {id,ui,syntax} of themes) {
    for (const key of ['ink','muted','accent','button','cursor','error']) {
      assert.ok(contrast(rgb(ui[key]),rgb(ui.paper)) >= 4.5, id+' '+key);
    }
    for (const key of ['foreground','property','string','keyword','constant','number','comment','function','variable','operator','punctuation']) {
      for (const background of [ui['code-paper'],ui.selection]) {
        assert.ok(contrast(rgb(syntax[key]),rgb(background)) >= 4.5,id+' '+key+' on '+background);
      }
    }
  }
});

test('toolbar and Vim colors stay legible on every theme surface', () => {
  const themes = JSON.parse(readFileSync(new URL('../Resources/EditorThemes.json', import.meta.url), 'utf8'));
  for (const { id, ui } of themes) {
    const paper = rgb(ui.paper), accent = rgb(ui.accent);
    // Match the toolbar tokens' sRGB mixes over the note background.
    const mix = (color, weight) => rgb(color).map((v, i) => Math.round(v * weight + paper[i] * (1 - weight)));
    const pill = mix(ui.bar, .72), thumb = mix(ui.accent, .8);
    const check = (label, fg, bg, min) => {
      const ratio = contrast(fg, bg);
      assert.ok(ratio >= min, `${id} ${label}: ${ratio} < ${min}`);
    };
    check('page number', rgb(ui.muted), pill, 4.5);
    check('hovered count', accent, mix(ui.hover, .4), 4.5);
    check('Vim mode', accent, mix(ui.accent, .08), 4.5);
    check('expanded controls', accent, rgb(ui.active), 4.5);
    check('navigation icons', accent, pill, 3);
    check('hovered icons', accent, rgb(ui.hover), 3);
    check('page thumb on paper', thumb, paper, 3);
    check('page thumb on track', thumb, mix(ui.border, .35), 3);
  }
});
