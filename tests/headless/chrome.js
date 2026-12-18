import { check, el, filter, load, ok, press, step } from './checks.js';
import catalog from '../../Resources/EditorThemes.json' with { type: 'json' };

export function themes() {
  load({ first: 'sample' });
  const saved = catalog.at(-1).id;
  window.setEditorTheme(saved);
  const input = el('command-input');
  const root = document.documentElement;
  const selected = () => document.querySelector('.command-row[aria-selected=true]');
  function verify(site, preview) {
    const paper = getComputedStyle(root).getPropertyValue('--ui-paper').trim();
    check(
      817,
      root.dataset.editorTheme === saved &&
        root.dataset.previewTheme === preview &&
        paper === catalog.find((t) => t.id === (preview ?? saved)).ui.paper,
      'theme preview at ' + site,
    );
    check(site, !!preview === !!root.dataset.previewTheme, 'preview state');
  }
  window.openCommands();
  filter(input, 'color theme');
  press(input, 'Enter');
  verify(820, saved);
  const current = selected();
  check(822, current.matches('[aria-current=true]'), 'saved theme');
  press(input, 'ArrowDown');
  verify(823, 'github-light');
  check(824, current.matches('[aria-current=true]'), 'preview moved checkmark');
  const target = [...document.querySelectorAll('.command-row')].find((row) => row.textContent.includes('Dracula'));
  target.dispatchEvent(new PointerEvent('pointermove', { bubbles: true }));
  verify(827, 'dracula');
  check(828, selected() === target, 'pointer selection');
  filter(input, 'no-such-theme');
  verify(829, undefined);
  filter(input, 'Dracula');
  verify(830, 'dracula');
  press(input, 'Escape');
  verify(831, undefined);
  filter(input, 'Dracula');
  verify(832, 'dracula');
  window.openNoteSearch();
  verify(833, undefined);
  window.openCommands();
  filter(input, 'Dracula');
  verify(834, 'dracula');
  selected().click();
  check(842, el('command-panel').hidden && !root.dataset.previewTheme, 'preview still open');
  window.openCommands();
  check(846, el('command-panel').getClientRects().length, 'palette did not reopen');
}

function picker() {
  const selected = () => el('search-results').querySelector('[aria-selected=true]')?.dataset.id;
  const id = JSON.parse(window.exportNotesJSON()).selected;
  ok(!el('mode').hidden, 'Vim disabled');
  el('mode').click();
  check(1154, !el('mode-panel').hidden && el('mode-help').textContent.includes('Esc'), 'Vim hints');
  el('mode').click();
  const centers = ['previous', 'position', 'next'].map((name) => {
    const rect = el(name).getBoundingClientRect();
    return rect.y + rect.height / 2;
  });
  check(1161, Math.max(...centers) - Math.min(...centers) <= 0.5, 'page controls misaligned');
  el('position').click();
  check(1163, selected() === id && el('earlier').disabled && !el('later').disabled, 'opening page');
  el('later').click();
  check(1165, el('position').textContent === '2 / 2' && selected() === id && el('later').disabled, 'move down');
  const input = el('search-input');
  input.value = 'init';
  input.dispatchEvent(new Event('input'));
  check(
    1168,
    el('reorder').hidden && el('search-results').querySelector('mark')?.textContent === 'init',
    'filter',
  );
  input.value = '';
  input.dispatchEvent(new Event('input'));
  check(1170, selected() === id && !el('reorder').hidden, 'clear filter');
  el('earlier').click();
  el('position').click();
  check(1173, el('search-panel').hidden && el('position').textContent === '1 / 2', 'move up');
  // Short and long lists share an anchor and input, but their heights can differ.
  const geometry = (name) => {
    const panel = el(name + '-panel');
    const card = panel.querySelector('.palette-card').getBoundingClientRect();
    const input = el(name + '-input').getBoundingClientRect();
    return [
      card.x,
      card.y,
      card.width,
      input.x,
      input.y,
      input.height,
      panel.querySelector('.palette-footer').offsetHeight,
    ].join(',');
  };
  window.openNoteSearch();
  check(1183, !!el('search-panel').querySelector('.palette-prompt svg'), 'search icon');
  const searchGeometry = geometry('search');
  window.openCommands();

  check(
    1187,
    el('search-panel').hidden && !el('command-panel').hidden && geometry('command') === searchGeometry,
    'palette alignment',
  );
  check(1188, el('command-panel').querySelector('.palette-prompt').textContent === '›', 'command icon');
  el('command-input').dispatchEvent(
    new KeyboardEvent('keydown', { key: 'Escape', bubbles: true, cancelable: true }),
  );
  check(1190, !!el('command-panel').hidden, 'close commands');
  window.saveResult(false, 'test save failure');
  el('save').click();
  check(1193, !el('save-detail').hidden && el('save-detail').textContent === 'test save failure', 'save error');
  window.saveResult(true);
  check(1195, el('save-detail').hidden && !el('save').textContent, 'clear error');
}

export async function chrome() {
  load({ first: '', second: 'initial' });
  await step(1199, 'note picker', picker);
  load({ first: 'only' });
  const track = el('page-progress');
  ok(track.hidden, 'single page marker');
  const pages = Object.fromEntries(Array.from({ length: 51 }, (_, i) => ['id' + i, 'page ' + i]));
  for (const i of [0, 25, 50]) {
    load(pages, 'id' + i);
    const bar = track.getBoundingClientRect(),
      thumb = track.firstElementChild.getBoundingClientRect();
    ok(
      !track.hidden &&
        thumb.width >= 12 &&
        Math.abs(thumb.left - bar.left - (i / 50) * (bar.width - thumb.width)) <= 0.5,
      'progress marker',
    );
  }
  ok(getComputedStyle(track).pointerEvents === 'none', 'progress intercepts clicks');
  ok(document.querySelector('header').getBoundingClientRect().bottom === 46, 'native drag inset');
  ok(!!document.querySelector('.toolbar-sep').offsetWidth === innerWidth > 340, 'toolbar breakpoint');
  el('position').textContent = '100000 / 100000';
  el('note-lock').hidden = el('attachments').hidden = false;
  el('attachment-count').textContent = '123';
  const pin = el('pin-window');
  for (const mode of ['off', 'keepOpen', 'alwaysOnTop']) {
    window.setWindowPinMode(mode);
    ok(pin.dataset.mode === mode && pin.ariaPressed === String(mode !== 'off'), 'pin ' + mode);
    let edge = 0;
    for (const button of document.querySelectorAll('header button')) {
      const r = button.getBoundingClientRect();
      ok(
        r.width > 0 && r.left >= edge && r.right <= innerWidth && r.top >= 10 && r.bottom <= 46,
        'toolbar collision: ' + button.id,
      );
      edge = r.right;
    }
  }
}
