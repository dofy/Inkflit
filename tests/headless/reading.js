import { check, el, load, ok, press, snapshot, step, view, waitFor } from './checks.js';
import { finishProtectionTurn } from '../native-protection.js';

const page = el('note-page');
const reduced = matchMedia('(prefers-reduced-motion: reduce)').matches;
const outgoing = () => document.querySelector('.note-page-outgoing');
function finishTurn() {
  const old = outgoing();
  if (old) finishProtectionTurn(page, old, page.getAnimations()[0], old.getAnimations()[0]);
}
function slides() {
  function turn(button, direction, selected) {
    const previousContent = page.querySelector('.cm-content').textContent;
    document.getElementById(button).click();
    check(2871, snapshot().selected === selected, 'editor did not switch immediately');
    const departing = outgoing();
    if (reduced) {
      check(2874, !departing && !page.getAnimations().length, 'animation played with reduced motion');
      return;
    }
    const [enter] = page.getAnimations();
    const [exit] = departing?.getAnimations() ?? [];
    check(2879, enter && exit, button + ' did not animate both pages');
    check(
      2880,
      departing.inert && departing.getAttribute('aria-hidden') === 'true',
      'departing page is interactive',
    );
    check(
      2881,
      departing.querySelector('.cm-content')?.textContent === previousContent,
      'departing content changed',
    );
    const duration = enter.effect.getTiming().duration;
    enter.pause();
    exit.pause();
    enter.currentTime = exit.currentTime = duration * 0.4;
    const left = page.parentElement.getBoundingClientRect().left;
    const offset = (element) => direction * (element.getBoundingClientRect().left - left);
    check(2887, offset(page) >= 5 && offset(departing) <= -5, button + ' slides in the wrong direction');
    enter.currentTime = duration * 0.72;
    check(2889, offset(page) <= -4, button + ' did not rebound');
  }
  turn('next', 1, 'second');
  const firstDeparture = outgoing();
  turn('previous', -1, 'first');
  check(
    2895,
    !firstDeparture?.isConnected && document.querySelectorAll('.note-page-outgoing').length <= 1,
    'stale outgoing page',
  );
  finishTurn();
}

function shortcut(key) {
  const code = { '[': 'BracketLeft', '{': 'BracketLeft', ']': 'BracketRight', '}': 'BracketRight', 1: 'Digit1' }[
    key
  ];
  press(view().contentDOM, key, { code, metaKey: true, shiftKey: '{}'.includes(key) });
}

function nudge(site, note, sign) {
  check(2950, snapshot().selected === note && !outgoing(), 'blocked turn changed page');
  const [move, extra] = page.getAnimations();
  if (!reduced) {
    check(2954, move && !extra, 'expected one nudge');
    move.pause();
    move.currentTime = move.effect.getTiming().duration * 0.32;
  }
  const delta = page.getBoundingClientRect().left - page.parentElement.getBoundingClientRect().left;
  check(2948, reduced ? !move : delta * sign > 5, 'edge feedback');
  check(site, reduced ? !delta : Math.sign(delta) === sign, 'nudge direction for ' + note);
  move?.finish();
}

async function edges() {
  shortcut('[');
  nudge(2913, 'first', 1);
  shortcut('}');
  const [slide] = page.getAnimations();
  await step(2915, 'jump to last page', () => {
    check(2917, snapshot().selected === 'third', 'last page');
    if (!reduced) {
      check(2920, slide && outgoing(), 'missing slide');
      slide.pause();
    }
  });
  shortcut(']');
  await step(2935, 'boundary shortcut interrupted the slide', () => {
    if (!reduced) {
      check(
        2930,
        page.getAnimations().length === 1 && page.getAnimations()[0] === slide && outgoing(),
        'slide interrupted',
      );
      finishTurn();
    }
  });
  nudge(2936, 'third', -1);
  check(2938, window.inkflitSelectNote('first'), 'restore initial page');
  finishTurn();
}

function markdown() {
  const root = document.documentElement,
    lines = [...document.querySelectorAll('.cm-content .cm-line')];
  const shortcut = lines.find((line) => line.textContent.includes('⌘[ / ⌘]'));
  const formatting = lines.find((line) => line.textContent.includes('**粗體**'));
  const markers = [
    ...(shortcut?.querySelectorAll('.tok-meta') || []),
    ...(formatting?.querySelectorAll('.tok-meta') || []),
  ];
  const url = formatting?.querySelector('.tok-url');
  ok(markers.length >= 4 && url, 'Markdown markers or link missing');
  const color = (value) => {
    const p = document.createElement('span');
    p.style.color = value;
    document.body.append(p);
    const c = getComputedStyle(p).color;
    p.remove();
    return c;
  };
  const luminance = (value) => {
    const v = value
      .match(/\d+(?:\.\d+)?/g)
      .slice(0, 3)
      .map((x) => Number(x) / 255)
      .map((x) => (x <= 0.04045 ? x / 12.92 : ((x + 0.055) / 1.055) ** 2.4));
    return v[0] * 0.2126 + v[1] * 0.7152 + v[2] * 0.0722;
  };
  const style = getComputedStyle(root),
    fg = color(style.getPropertyValue('--ui-button')),
    bg = color(style.getPropertyValue('--ui-paper'));
  const a = luminance(fg),
    b = luminance(bg);
  check(2814, (Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05) >= 4.5, 'insufficient contrast');
  const muted = color(style.getPropertyValue('--ui-muted'));
  for (const marker of markers) {
    const expected = marker.closest('.cm-focused .cm-activeLine') ? fg : muted;
    check(2818, getComputedStyle(marker).color === expected, 'Markdown marker chrome ' + marker.textContent);
    const m = luminance(getComputedStyle(marker).color);
    check(
      2820,
      (Math.max(m, b) + 0.05) / (Math.min(m, b) + 0.05) >= 4.5,
      'unreadable Markdown marker ' + marker.textContent,
    );
  }
  check(2822, getComputedStyle(url).color === fg, 'unreadable link');
  const token = lines.find((line) => line.textContent.includes('"value"'))?.querySelector('.tok-string');
  check(
    2824,
    token && getComputedStyle(token).color === color(style.getPropertyValue('--syntax-string')),
    'code string color changed',
  );
  const p = document.getElementById('previous'),
    n = document.getElementById('next');
  check(
    2826,
    p.disabled && !n.disabled && document.getElementById('position').textContent === '1 / 3',
    'initial navigation',
  );
  check(2827, p.title.includes('⌘[') && n.title.includes('⌘]'), 'navigation shortcuts');
}
function nav(site, selected, position) {
  finishTurn();
  check(
    3083,
    el('position').textContent === position &&
      el('previous').disabled === (selected === 'first') &&
      el('next').disabled === (selected === 'third'),
    'navigation state at ' + site,
  );
  check(site, snapshot().selected === selected, 'expected ' + selected);
}
async function navigation() {
  shortcut(']');
  nav(2834, 'second', '2 / 3');
  shortcut(']');
  nav(2835, 'third', '3 / 3');
  shortcut('[');
  nav(2836, 'second', '2 / 3');
  await step(2838, 'click previous', () => el('previous').click());
  nav(2839, 'first', '1 / 3');
  await step(2841, 'click next', () => el('next').click());
  nav(2842, 'second', '2 / 3');
  shortcut('1');
  nav(2843, 'first', '1 / 3');
  shortcut('}');
  nav(2844, 'third', '3 / 3');
  shortcut('{');
  nav(2845, 'first', '1 / 3');
}

async function cues(site, above, below, label) {
  const matches = (side) => document.querySelector('.note-scroll-' + side)?.hidden;
  await step(site, label, () =>
    step(2975, 'scroll cues', () =>
      waitFor(() => matches('above') === !above && matches('below') === !below, label),
    ),
  );
}
async function scrolling() {
  const scroller = view().scrollDOM;
  await cues(2977, false, false, 'short note');
  const viewport = document.querySelector('main');
  const originalFlex = viewport.style.flex;
  viewport.style.flex = '0 0 80px';
  await cues(2981, false, true, 'after reducing the viewport height');
  viewport.style.flex = originalFlex;
  await cues(2983, false, false, 'after restoring the viewport height');
  const longNote = Array.from({ length: 160 }, (_, index) => 'Note line ' + (index + 1)).join('\n');
  await window.inkflitNotesOperation({ action: 'replace', id: 'first', content: longNote });
  scroller.scrollTop = 0;
  await cues(2987, false, true, 'at the top');
  const { clientWidth, offsetWidth } = scroller;
  check(2989, clientWidth === offsetWidth, 'The note scroller still reserves a scrollbar gutter');
  scroller.scrollTop = scroller.scrollHeight / 2;
  await cues(2991, true, true, 'in the middle');
  scroller.scrollTop = scroller.scrollHeight;
  await cues(2993, true, false, 'at the bottom');
  await window.inkflitNotesOperation({ action: 'replace', id: 'first', content: 'Short note again' });
  await cues(2995, false, false, 'after shortening the note');
  const resizeNote = Array.from({ length: 15 }, (_, index) => 'Note line ' + (index + 1)).join('\n');
  await window.inkflitNotesOperation({ action: 'replace', id: 'first', content: resizeNote });
  await cues(2998, false, false, 'before resizing the window');
}
async function expectScroll(site, position, label) {
  finishTurn();
  await measured();
  await step(site, label, () =>
    step(3045, 'restore scroll', () =>
      waitFor(() => Math.abs(view().scrollDOM.scrollTop - position) < 2, 'expected ' + position),
    ),
  );
}
// Let CodeMirror finish measuring the visible text before sampling or changing scrollTop.
const measured = () =>
  new Promise((resolve) => view().requestMeasure({ read: () => null, write: () => setTimeout(resolve, 0) }));
async function roundTrip() {
  await measured();
  const firstOffset = view().scrollDOM.scrollTop;
  const next = el('next'),
    previous = el('previous');
  next.click();
  finishTurn();
  await waitFor(
    () => view().scrollDOM.scrollHeight > 600 && view().scrollDOM.scrollTop === 0,
    'second page layout',
  );
  await waitFor(() => !document.querySelector('.note-scroll-below').hidden, 'second page not measured');
  await measured();
  view().scrollDOM.scrollTop = Math.floor(view().scrollDOM.scrollHeight / 3);
  await measured();
  const secondOffset = view().scrollDOM.scrollTop;
  check(3056, view().scrollDOM.scrollTop > 100, 'second page did not scroll');
  previous.click();
  await expectScroll(3058, firstOffset, 'last line of first note');
  check(3060, document.querySelector('#editor .cm-activeLine')?.textContent === 'first line 160', 'lost cursor');
  next.click();
  await expectScroll(3063, secondOffset, 'second page');
  previous.click();
  next.click();
  previous.click();
  await expectScroll(3067, firstOffset, 'rapid turns');
  await window.inkflitNotesOperation({ action: 'delete', id: 'first' });
  document.querySelector('.delete-notice.is-next .delete-notice-undo').click();
  await expectScroll(3070, firstOffset, 'undo delete');
}

export async function reading() {
  load({
    first:
      '# Title\nShortcut ⌘[ / ⌘]\n**粗體** and [link](https://example.com)\n:::inkflit code json\n{"name":"value","enabled":true}\n:::end',
    second: 'second',
    third: 'third',
  });
  await step(2903, 'directional slides', slides);
  check(2905, !outgoing() && !page.getAnimations().length, 'slide cleanup');
  await edges();
  await step(2832, 'Markdown appearance', markdown);
  await navigation();
  await step(3002, 'scroll cues', scrolling);
  await step(3027, 'long notes', async () => {
    for (const id of ['first', 'second']) {
      const content = Array.from({ length: 160 }, (_, i) => id + ' line ' + (i + 1)).join('\n');
      await window.inkflitNotesOperation({ action: 'replace', id, content });
    }
  });
  window.focusEditor();
  press(view().contentDOM, 'G', { code: 'KeyG', shiftKey: true });
  await step(3029, 'Vim G', () =>
    waitFor(
      () =>
        document.querySelector('#editor .cm-activeLine')?.textContent === 'first line 160' &&
        view().scrollDOM.scrollTop > 100,
      'last line',
    ),
  );
  await step(3030, 'round trip', () => step(3074, 'page scroll restoration', roundTrip));
}
