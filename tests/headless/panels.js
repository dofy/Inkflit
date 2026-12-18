import { el, filter, load, ok, press, view, waitFor } from './checks.js';

const one = selector => document.querySelector(selector);
const selected = '[aria-selected=true]';
const fits = node => node.scrollWidth <= node.clientWidth + 1;

function opened(id) {
  const panel = id === 'block' ? el('block-menu') : one('#' + id + '-panel .palette-card');
  const style = getComputedStyle(panel);
  const reduced = matchMedia('(prefers-reduced-motion: reduce)').matches;
  ok(style.animationName === (reduced ? 'none' : 'inkflit-panel-in'), id + ' motion');
  for (const animation of panel.getAnimations()) {
    if (animation.animationName === 'inkflit-panel-in') animation.finish();
  }
  const r = panel.getBoundingClientRect();
  ok(r.width > 0 && r.height > 0 && r.left >= 0 && r.top >= 0 &&
    r.right <= innerWidth && r.bottom <= innerHeight && fits(panel), id + ' bounds');
  for (const row of panel.querySelectorAll('.palette-row,.palette-results,.palette-footer,.block-menu-item')) {
    ok(fits(row), id + ' row overflow: ' + row.textContent);
  }
  for (const badge of panel.querySelectorAll('.note-kind,.note-current-badge')) {
    const meta = badge.parentElement.getBoundingClientRect(), r = badge.getBoundingClientRect();
    ok(r.left >= meta.left - 0.5 && r.right <= meta.right + 0.5, 'note badge overlaps text');
  }
  for (const icon of panel.querySelectorAll('svg[data-icon]')) {
    const box = icon.getBoundingClientRect();
    ok(box.width === 14 && box.height === 14 && icon.ariaHidden === 'true' &&
      icon.getAttribute('stroke') === 'currentColor', id + ' decorative icon');
  }
}

function virtual(id, height) {
  const input = el(id + '-input');
  press(input, 'ArrowUp');
  const row = el(input.getAttribute('aria-activedescendant'));
  const list = el(id + '-results');
  ok(row && row.ariaPosInSet === '96' && row.ariaSetSize === '96' &&
    row.getBoundingClientRect().height === height && list.querySelectorAll('[role=option]').length <= 33 &&
    row.getBoundingClientRect().bottom <= list.getBoundingClientRect().bottom + 1, id + ' virtual list');
  press(input, id === 'search' ? 'Enter' : 'Escape');
}

const notes = {
  first: '- [ ] Trip planning\nReserve the morning train',
  second: 'Trip notes\nRoute and packing list',
  vault: '\u001eInkflit encrypted note v1\nhidden-content',
  fourth: ':::inkflit code js\nconst total = 12\n:::end',
};

export async function panels(inspect = () => {}) {
  window.setVimEnabled(false);
  window.setWindowPinMode('off');
  load(notes);
  window.focusEditor();
  window.openNoteSearch();
  opened('search');
  const search = el('search-input');
  const locked = one('.search-result.is-locked');
  ok(locked?.querySelector('.note-lock-icon[data-icon=lock]') && !locked.querySelector('.note-preview') &&
    !el('search-results').innerHTML.includes('hidden-content'), 'encrypted content in picker');
  ok(one('.search-result[aria-current=true] .note-current-badge') && one('.note-kind'), 'note badges');
  await inspect('search');
  press(search, 'ArrowDown');
  press(search, 'ArrowDown');
  ok(locked.ariaSelected === 'true', 'locked note keyboard selection');
  await inspect('locked');
  filter(search, 'Trip');
  ok(one('.search-result' + selected + ' mark') && one('.search-result[aria-selected=false] mark'), 'match states');
  await inspect('matches');
  filter(search, 'hidden-content');
  ok(!one('.search-result'), 'encrypted content searchable');
  press(search, 'Escape');

  load(Object.fromEntries(Array.from({ length: 96 }, (_, i) => ['id' + i, 'Page ' + i])));
  window.openNoteSearch();
  opened('search');
  virtual('search', 52);
  ok(el('search-panel').hidden && el('position').textContent === '96 / 96', 'select last note');

  load({ first: '[Report.pdf](../attachments/first/11111111-2222-3333-4444-555555555555.pdf)' });
  el('attachments').click();
  opened('attachment');
  ok(el('attachment-results').textContent.includes('Report.pdf'), 'attachment label');
  await inspect('attachments');
  press(el('attachment-input'), 'Escape');

  const commands = el('command-input');
  window.setCommandHistory(['script.mine', 'new-note', 'editor-theme', 'text-scripts', 'find-note']);
  window.openCommands();
  opened('command');
  ok(one('.command-row' + selected + ' kbd') && one('.command-row .palette-row-icon'), 'command history');
  await inspect('commands');
  press(commands, 'ArrowDown');
  ok(one('.command-row' + selected + ' [data-icon=palette]'), 'theme command');
  press(commands, 'Enter');
  ok(one('#command-panel .palette-crumb:not([hidden])') && one('.palette-row-check'), 'theme breadcrumb');
  await inspect('submenu');
  press(commands, 'Escape');
  press(commands, 'Escape');
  ok(el('command-panel').hidden, 'command escape');

  const rows = [
    { id: 'script.format', label: 'Format JSON', icon: 'braces', source: 'bundled' },
    { id: 'script.mine', label: 'Escape HTML', icon: 'HTML', source: 'user' },
    { id: 'script.sf', label: 'Legacy script', icon: 'doc.text', source: 'user' },
    { id: 'script.custom', label: 'Custom ' + '名'.repeat(60), icon: '<img src=x>', source: 'user' },
  ];
  window.webkit = { messageHandlers: { inkflitTextScripts: {
    postMessage: async ({ action }) => action === 'list' ? rows : undefined,
  } } };
  window.focusEditor();
  press(view().contentDOM, 'B', { code: 'KeyB', metaKey: true, shiftKey: true });
  await waitFor(() => one('#script-results kbd'), 'script list');
  opened('script');
  const scripts = el('script-input');
  ok(one('#script-results ' + selected + ' [data-icon=code-xml]') &&
    one('#script-results ' + selected + ' [data-source=user]') && one('#script-results [data-source=bundled]') &&
    el('script-results').querySelectorAll('[data-icon=terminal]').length === 2 &&
    !one('#script-results img'), 'script sources and fallback');
  await inspect('scripts');
  press(scripts, 'ArrowDown');
  const choice = el(scripts.getAttribute('aria-activedescendant')).textContent;
  window.syncScriptCatalog([...rows].reverse());
  ok(el(scripts.getAttribute('aria-activedescendant')).textContent === choice, 'catalog selection');
  press(scripts, 'Escape');
  rows.push(...Array.from({ length: 92 }, (_, i) => ({ id: 'script.' + i, label: 'Test ' + i, source: 'user' })));
  press(view().contentDOM, 'B', { code: 'KeyB', metaKey: true, shiftKey: true });
  await waitFor(() => one('#script-results [aria-setsize]'), 'large catalog');
  opened('script');
  virtual('script', 36);
  delete window.webkit;

  load({ first: notes.fourth });
  window.focusEditor();
  one('.block-type').click();
  await Promise.resolve();
  opened('block');
  const menu = el('block-menu');
  const names = [...menu.querySelectorAll('.block-menu-icon')].map(svg => svg.dataset.icon);
  ok(names.join(' ') === 'list-checks calculator sigma percent hash code-xml key-round pilcrow trash', 'block icons');
  await inspect('blocks');
  press(view().contentDOM, 'ArrowUp');
  await Promise.resolve();
  const danger = menu.querySelector('.danger' + selected);
  ok(danger && danger.querySelector('kbd').textContent === '⌘⇧D' &&
    danger.getBoundingClientRect().bottom <= menu.getBoundingClientRect().bottom + 1, 'delete selection');
  await inspect('delete');
  press(view().contentDOM, 'Escape');
  ok(menu.hidden, 'block menu escape');

  // Leave two adjacent results ready for a pointer drag in the headless page.
  load(notes);
  window.openNoteSearch();
  opened('search');
}
