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

const read = path => readFileSync(new URL('../' + path, import.meta.url), 'utf8');
const grid = read('Sources/ThemeSwatchGrid.swift');
const settings = read('Sources/Settings.swift');
const themes = JSON.parse(read('Resources/EditorThemes.json'));

// AppKit isn't executed in this suite. Check the source bindings and model
// the grid at the two specified content widths, including both short rows.
test('appearance swatches use the whole catalog, grouped in stable equal columns', () => {
  assert.doesNotMatch(settings, /themePicker/);
  assert.match(settings, /L\("settings\.editorThemeDetail"\), below: themeGrid/);
  assert.match(grid, /"light", L\("settings\.lightThemes"\)[\s\S]*"dark", L\("settings\.darkThemes"\)/);
  assert.match(grid, /EditorColorTheme\.all\.filter \{ \$0\.appearance == mode \}/);
  assert.match(grid, /stride\(from: 0, to: themes\.count, by: Self\.columns\)/);
  assert.match(grid, /cards\.count\.\.<Self\.columns[\s\S]*row\.addArrangedSubview\(spacer\)/);
  assert.match(grid, /row\.distribution = \.fillEqually/);
  assert.match(grid, /row\.widthAnchor\.constraint\(equalTo: widthAnchor\)/);
  const columns = Number(grid.match(/let columns = (\d+)/)[1]);
  const gap = Number(grid.match(/row\.spacing = (\d+)/)[1]);
  const height = Number(grid.split('final class ThemeSwatch: NSButton')[1].match(/heightAnchor\.constraint\(equalToConstant: (\d+)/)[1]);
  assert.deepEqual([columns, gap, height], [3, 10, 64]);
  const rows = [];
  for (const mode of ['light', 'dark']) {
    const group = themes.filter(t => t.appearance === mode);
    for (let i = 0; i < group.length; i += columns) rows.push(group.slice(i, i + columns));
  }
  assert.deepEqual(rows.map(row => row.length), [3, 2, 3, 3, 1]);
  assert.deepEqual(rows.flat(), themes);
  assert.match(grid, /floor\(\(bounds.width - Self.nameWidth\) \/ 2\)/);
  for (const width of [412, 460]) {
    const card = (width - (columns - 1) * gap) / columns;
    // Reserve 117pt for the widest semibold name in the layout model.
    const margin = Math.min(10, Math.max(6, Math.floor((card - 117) / 2)));
    assert.ok(card - 2 * margin >= 117);
    for (const row of rows) {
      assert.ok((card + gap) * row.length - gap <= width + 0.01);
      const badgeLeft = card - 23;
      assert.ok(33 + 44 < badgeLeft && 10 + (card - 20) * 0.78 < badgeLeft);
      assert.ok(19 + 12 < height - 7 - 16);
    }
  }
  assert.match(settings, /return fits\(appearance \+ cards, on: \.appearance\)/);
  assert.match(settings, /!\$0\.bounds\.isEmpty && themeGrid\.bounds\.contains/);
});

test('the grid and existing reading controls share the scrollable appearance document', () => {
  assert.match(settings, /page\(\[group\(nil, \[themeSection, typographySection\] \+ readingOptions \+ \[sizeSection\]\)\]\)/);
  assert.match(settings, /scroll\.hasVerticalScroller = true/);
  assert.match(settings, /page\.widthAnchor\.constraint\(equalTo: scroll\.contentView\.widthAnchor\)/);
  assert.match(settings, /stack\.bottomAnchor\.constraint\(equalTo: page\.bottomAnchor, constant: -24\)/);
  assert.match(settings, /below\.bottomAnchor\.constraint\(equalTo: container\.bottomAnchor, constant: -12\)/);
  const measure = expression => Number(settings.match(expression)[1]);
  const sidebar = measure(/sidebar\.widthAnchor\.constraint\(equalToConstant: (\d+)/);
  const font = measure(/editorFontPicker\.widthAnchor\.constraint\(equalToConstant: (\d+)/);
  const size = measure(/editorSizePicker\.widthAnchor\.constraint\(equalToConstant: (\d+)/);
  for (const [width, height] of [[736, 464], [784, 576]]) {
    // Sidebar divider, page margins, section insets and a legacy scrollbar.
    const inner = width - sidebar - 1 - 48 - 32 - 15;
    assert.ok(inner >= 412);
    assert.ok(inner - (font + 8 + size) - 12 - (24 + 12) >= 120, 'typography label fits');
    // The grid alone nearly fills a compact viewport. The entire group
    // must scroll, with each individual row small enough to reveal.
    const viewport = height - 12 - 36 - 8 - 1;
    const gridHeight = 5 * 64 + 2 * 14 + 5 * 8 + 12;
    assert.ok(64 < viewport && gridHeight + 5 * 48 > viewport);
  }
});

test('theme swatches draw from their own palettes with legible labels and checks', () => {
  for (const key of ['ink', 'muted', 'bar', 'border']) assert.ok(grid.includes('theme.color("' + key + '"'));
  assert.match(grid, /paper = theme\.paper, accent = theme\.accent/);
  assert.match(grid, /fill\(badge, radius: 8, color: accent\)[\s\S]*paper\.setStroke\(\)\s*mark\.stroke\(\)/);
  for (const { id, ui } of themes) {
    for (const key of ['paper', 'ink', 'accent', 'bar', 'muted', 'border']) {
      assert.match(ui[key], /^#[0-9a-f]{6}$/i, id + ' ' + key);
    }
    // The design lists current minima to two decimals. Also enforce the
    // unrounded AA threshold independently.
    for (const [key, minimum] of [['ink', 6.10], ['accent', 5.14], ['muted', 5.06]]) {
      const ratio = contrast(rgb(ui[key]), rgb(ui.paper));
      assert.ok(ratio >= 4.5 && Number(ratio.toFixed(2)) >= minimum, id + ' ' + key + ' ' + ratio);
    }
    assert.ok(contrast(rgb(ui.muted), rgb(ui.bar)) >= 4.5, id + ' preview');
  }
});

test('the radio group binds keyboard, press and external selection to one theme action', () => {
  assert.match(grid, /setAccessibilityRole\(\.radioGroup\)[\s\S]*setAccessibilityLabel\(L\("settings\.editorTheme"\)\)/);
  assert.match(grid, /setAccessibilityChildren\(swatches\)/);
  assert.match(grid, /setAccessibilityRole\(\.radioButton\)[\s\S]*setAccessibilityLabel\(theme\.name\)/);
  assert.match(grid, /accessibilityValue\(\).*isSelected \? 1 : 0/);
  assert.match(grid, /accessibilityPerformPress\(\).*sendAction\(action, to: target\)/);
  assert.match(grid, /card\.action = #selector\(choose\(_:\)\)/);
  assert.match(grid, /select\(sender\.theme\.id\)/);
  assert.match(settings, /ThemeSwatchGrid\(select: setColorTheme\)/);
  assert.match(settings, /func refreshTheme\(\)[\s\S]*themeGrid\.selectedThemeID = theme\.id/);
  assert.match(grid, /swatch\.isSelected = swatch\.theme\.id == selectedThemeID/);
  assert.match(grid, /acceptsFirstResponder: Bool \{ true \}/);
  assert.match(settings, /tab == \.appearance \{ window\?\.recalculateKeyViewLoop\(\)/);
  assert.match(grid, /scrollToVisible\(bounds\.insetBy/);
  assert.match(grid, /kVK_Space, kVK_Return, kVK_ANSI_KeypadEnter: performClick\(nil\)/);
  for (const [key, dx, dy] of [['Left', -1, 0], ['Right', 1, 0], ['Up', 0, -1], ['Down', 0, 1]]) {
    assert.ok(grid.includes('kVK_' + key + 'Arrow: grid?.move(from: self, dx: ' + dx + ', dy: ' + dy + ')'));
  }
  assert.match(grid, /guard rows\.indices\.contains\(r\)/);
  assert.match(grid, /makeFirstResponder\(rows\[r\]\[min\(c, rows\[r\]\.count - 1\)\]\)/);
});

test('Settings accent text, badges and row indicators meet contrast in both appearances', t => {
  // Match SettingsAccent.swift. Window/row values model AppKit backgrounds,
  // including opposite-polarity themes. They are not sampled window pixels.
  const mix = (fg, bg, opacity) => fg.map((c, i) => c * opacity + bg[i] * (1 - opacity));
  const ratio = (a, b) => contrast(a.map(Math.round), b.map(Math.round));
  const readable = (original, surface, minimum, tint) => {
    const towards = luminance(surface.map(Math.round)) > Math.sqrt(.05 * 1.05) - .05 ? 0 : 255;
    for (let step = 0; step <= 32; step++) {
      const candidate = mix([towards, towards, towards], original, step / 32);
      if (ratio(candidate, mix(candidate, surface, tint)) >= minimum) return candidate;
    }
    return [towards, towards, towards];
  };
  const minima = {};
  for (const {id, ui} of themes) {
    const accent = rgb(ui.accent);
    function check(name, foreground, surface, minimum = 4.5, tint = 0, adapt = true) {
      const color = adapt ? readable(foreground, surface, minimum, tint) : foreground;
      const value = ratio(color, mix(color, surface, tint));
      assert.ok(value >= minimum, [id, name, surface, value].join(' '));
      if (ratio(foreground, mix(foreground, surface, tint)) >= minimum) {
        assert.deepEqual(color, foreground, id + ' altered an already readable color');
      }
      minima[name] = Math.min(minima[name] ?? Infinity, value);
    }
    check('solid', rgb(ui.paper), accent, 4.5, 0, false);
    for (const dark of [false, true]) {
      const red = rgb(dark ? '#ff453a' : '#ff3b30');
      const label = rgb(dark ? '#ffffff' : '#000000');
      check('failed filter', red, rgb('#ffffff'));
      for (const gray of dark ? [30, 36, 48] : [236, 245, 255]) {
        const base = [gray, gray, gray];
        check('link', accent, base);
        check('failed filter off', red, mix(red, base, .06));
        for (const [tint, alpha] of [[accent, 0], [accent, .08], [accent, .14], [red, .06], [red, .15]]) {
          const row = mix(tint, base, alpha);
          if (alpha) check('stripe', tint, row, 3);
          check('primary text', label, row, 4.5, 0, false);
          const secondary = mix(label, row, .55);
          check('secondary text', secondary, row);
          check('user badge', accent, row, 4.5, dark ? .14 : .10);
          check('built-in badge', secondary, row, 4.5, .10);
          if (tint === red) check('error', red, row);
        }
      }
    }
  }
  t.diagnostic(JSON.stringify(minima));
});
