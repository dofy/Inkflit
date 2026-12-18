import { t, lang } from './i18n.js';
import { app, $, nativeHandler } from './app.js';

// Tell the native side where the toolbar buttons are, so the rest of the
// toolbar can drag the window.
function reportToolbarRegions() {
  const handler = nativeHandler();
  if (!handler) return;
  const rects = Array.from(document.querySelectorAll('header button:not([hidden])'), button => {
    const r = button.getBoundingClientRect();
    return { x: r.x, y: r.y, width: r.width, height: r.height };
  });
  handler.postMessage({ type: 'toolbarRegions', width: document.documentElement.clientWidth, rects });
}
export function watchToolbarRegions() {
  const observer = new ResizeObserver(reportToolbarRegions);
  for (const element of document.querySelectorAll('header, .nav, .actions, header button, #position')) observer.observe(element);
  window.addEventListener('resize', reportToolbarRegions);
  window.addEventListener('blur', stopWritingFocus);
  document.addEventListener('pointermove', event => {
    if (focusTimer && (event.clientY < 64 || event.clientY > window.innerHeight - 64)) stopWritingFocus();
  });
  document.addEventListener('pointerdown', stopWritingFocus, true);
  document.addEventListener('focusin', event => {
    if (!event.target.closest('#editor')) stopWritingFocus();
  });
  reportToolbarRegions();
}

let createdFormatter = null, createdFormatterLang = '';
// Local time in the app language; rebuilt only when the language changes.
function createdFormat() {
  if (createdFormatterLang !== lang()) { createdFormatterLang = lang(); createdFormatter = new Intl.DateTimeFormat(createdFormatterLang, { year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', hour12: false }); }
  return createdFormatter;
}

// Page counter, navigation buttons and the creation date in the footer.
export function refreshNav() {
  const { notes, selected } = app.state;
  const index = notes.findIndex(note => note.id === selected);
  $('position').textContent = `${index + 1} / ${notes.length}`;
  $('position').setAttribute('aria-label', t('nav.browse') + ' ' + $('position').textContent);
  $('position').title = $('position').getAttribute('aria-label');
  const progress = $('page-progress');
  progress.hidden = notes.length <= 1 || index < 0;
  if (!progress.hidden) {
    progress.style.setProperty('--page-count', notes.length);
    progress.style.setProperty('--page-fraction', index / (notes.length - 1));
  }
  const created = new Date(notes[index]?.created ?? NaN);
  $('created').hidden = isNaN(created);
  $('created').textContent = isNaN(created) ? '' : createdFormat().format(created);
  $('previous').disabled = index === 0;
  $('next').disabled = index === notes.length - 1;
}

export function applyToolbarLanguage(attachmentShortcut) {
  for (const [id, key, shortcut] of [['previous', 'note.previous', '⌘['], ['next', 'note.next', '⌘]'], ['new', 'note.new', '⌘N'], ['search', 'palette.searchNotes', '⌘⇧F']]) {
    $(id).setAttribute('aria-label', t(key)); $(id).title = t(key) + ' ' + shortcut;
  }
  for (const [id,key] of [['more','nav.more'], ['mode','nav.modeHelp']]) {
    $(id).title = t(key);
    if (id === 'more') $(id).setAttribute('aria-label', t(key));
  }
  if (app.state) refreshNav();
  const count = $('attachment-count').textContent;
  $('attachments').setAttribute('aria-label', t('attachment.list') + (count ? ' (' + count + ')' : ''));
  $('attachments').title = t('attachment.list') + ' ' + attachmentShortcut;
  updateWindowPinButton();
}

export function updateWindowPinButton() {
  const pin = $('pin-window'), mode = app.windowPinMode;
  const label = t(`windowPin.${mode}`);
  pin.dataset.mode = mode;
  pin.setAttribute('aria-pressed', String(mode !== 'off'));
  pin.setAttribute('aria-label', label);
  pin.title = label + ' ⌘⇧T';
}

export function refreshEmptyHint(mode = $('mode').textContent.toLowerCase()) {
  const hint = $('empty-hint');
  hint.hidden = !app.editor || !!app.editor.state.doc.length || (app.vimEnabled && !['normal','insert'].includes(mode));
  if (!hint.hidden) hint.textContent = t(app.vimEnabled && mode === 'normal' ? 'editor.startTyping' : 'editor.insertHint');
}

let focusTimer;
export function stopWritingFocus() {
  if (!focusTimer) return;
  clearTimeout(focusTimer);
  focusTimer = null;
  document.documentElement.classList.remove('writing');
}
export function startWritingFocus() {
  if (document.documentElement.dataset.focusWriting !== 'true' || !app.editor?.hasFocus) return;
  document.documentElement.classList.add('writing');
  clearTimeout(focusTimer);
  focusTimer = setTimeout(stopWritingFocus, 1600);
}
