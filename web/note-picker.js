import { $, app } from './app.js';
import { lang, t } from './i18n.js';
import { moveCurrentNote, moveNoteTo } from './notes.js';
import { noteRows } from './note-search.js';
import { paletteIcon } from './palette-icons.js';
import { commandShortcutLabel } from './commands.js';

let formats, locale;
function modified(value) {
  const date = new Date(value);
  if (isNaN(date)) return '';
  if (locale !== lang()) {
    locale = lang();
    formats = {
      today: new Intl.DateTimeFormat(locale, { hour:'2-digit', minute:'2-digit', hourCycle:'h23' }),
      recent: new Intl.DateTimeFormat(locale, { month:'short', day:'numeric' }),
      older: new Intl.DateTimeFormat(locale, { dateStyle:'short' }),
      full: new Intl.DateTimeFormat(locale, { dateStyle:'medium', timeStyle:'short' })
    };
  }
  const now = new Date();
  if (date.toDateString() === now.toDateString()) return formats.today.format(date);
  return (date.getFullYear() === now.getFullYear() ? formats.recent : formats.older).format(date);
}

function label(className, text, needle = '') {
  const span = document.createElement('span');
  span.className = className;
  const index = needle ? text.toLowerCase().indexOf(needle.toLowerCase()) : -1;
  if (index < 0) span.textContent = text;
  else {
    const mark = document.createElement('mark');
    mark.textContent = text.slice(index, index + needle.length);
    // Keep the match visible even in a narrow window or on a very long line.
    const prefix = Array.from(text.slice(Math.max(0, index - 16), index)).slice(-6).join('');
    span.append((index > prefix.length ? '…' : '') + prefix, mark, text.slice(index+needle.length));
  }
  return span;
}

export function renderNoteRow(row, item) {
  row.classList.add('search-result');
  row.dataset.id = item.id;
  const current = item.id === app.state.selected;
  if (current) row.setAttribute('aria-current','true');
  const copy = label('note-copy','');
  copy.append(label('palette-row-title', item.title, item.needle));
  if (item.preview) copy.append(label('note-preview', item.preview, item.needle));
  const time = modified(item.updated);
  const meta = label('note-meta', current ? '' : time);
  if (current) meta.append(label('note-current-badge', t('nav.current')));
  if (item.type === 'locked') {
    row.classList.add('is-locked');
    meta.append(paletteIcon('lock', 'note-lock-icon'));
  }
  else if (item.file) meta.append(label('attachment-icon ' + (item.file.image ? 'attachment-image' : 'attachment-file'),''));
  else if (item.type) meta.append(label('note-kind', item.type));
  row.title = [item.title, item.preview, time && formats.full.format(new Date(item.updated))].filter(Boolean).join('\n');
  row.append(label('palette-row-index', String(item.index)), copy, meta);
}

// Cache only while the picker is open. Closing it releases source text and
// masked summaries, including when the user proceeds to protect a note.
let summaries = new WeakMap();
export function clearPickerCache() { summaries = new WeakMap(); }

export function pickerRows(query) {
  const { notes, selected } = app.state;
  const results = noteRows(notes, selected, query, summaries);
  const filtered = !!query.trim();
  $('search-panel').classList.toggle('browsing',!filtered);
  $('reorder').hidden = filtered || notes.length < 2;
  $('search-hint').textContent = filtered ? t('nav.matches').replace('%d', results.length) : t('nav.currentPage').replace('%d', notes.findIndex(n => n.id === selected) + 1);
  for (const id of ['earlier','later']) {
    const earlier = id === 'earlier';
    const button = $(id);
    button.disabled = notes[earlier ? 0 : notes.length-1].id === selected;
    button.textContent = (earlier ? '↑ ' : '↓ ') + t(earlier ? 'nav.earlier' : 'nav.later');
    button.title = t(earlier ? 'note.moveEarlier' : 'note.moveLater') + ' ' + commandShortcutLabel('move-note-' + id);
  }
  return results;
}

// Pointer capture keeps reorder internal. No note text or IDs go onto the
// macOS drag pasteboard. Resolve both IDs at drop time in case the list changed.
export function installPicker(palette) {
  const list = $('search-results'), input = $('search-input');
  const move = direction => {
    moveCurrentNote(direction);
    palette.render({reset:true});
    input.focus();
  };
  $('earlier').onclick = () => move(-1);
  $('later').onclick = () => move(1);
  $('reorder').onmousedown = event => event.preventDefault();
  input.addEventListener('keydown', event => {
    if (event.isComposing || input.value.trim() || !event.metaKey || !event.altKey || event.shiftKey || event.ctrlKey) return;
    if (!['BracketLeft','BracketRight'].includes(event.code)) return;
    event.preventDefault();
    move(event.code === 'BracketLeft' ? -1 : 1);
  });
  let drag, frame, suppressClick = false;
  const clear = () => {
    if (!drag) return;
    cancelAnimationFrame(frame);
    drag.row.classList.remove('moving');
    drag.target?.removeAttribute('data-drop');
    drag = null;
  };
  const locate = () => {
    if (!drag || !palette.open) { clear(); return; }
    const bounds = list.getBoundingClientRect();
    const {x, y, row} = drag;
    drag.target?.removeAttribute('data-drop');
    drag.target = null;
    if (x < bounds.left || x > bounds.right || y < bounds.top || y > bounds.bottom) return;
    const target = document.elementFromPoint(x,y)?.closest('.search-result');
    if (target && target.dataset.id !== row.dataset.id && list.contains(target)) {
      target.dataset.drop = drag.yOrigin < target.offsetTop ? 'after' : 'before';
      drag.target = target;
    }
    const dy = y < bounds.top + 24 ? -8 : y > bounds.bottom - 24 ? 8 : 0;
    if (dy) {
      list.scrollTop += dy;
      frame = requestAnimationFrame(locate);
    }
  };
  list.addEventListener('pointerdown', event => {
    clear();
    suppressClick = false;
    const row = event.target.closest('.search-result');
    if (!row || event.button !== 0 || input.value.trim()) return;
    drag = {row, id:event.pointerId, x:event.clientX, y:event.clientY, yOrigin:row.offsetTop};
    row.setPointerCapture(event.pointerId);
  });
  list.addEventListener('pointermove', event => {
    if (drag?.id !== event.pointerId) return;
    if (!drag.moving && Math.abs(event.clientY-drag.y) < 5) return;
    // A long drag scrolls the source row out of the rendered window.
    if (!drag.moving) list.setPointerCapture(event.pointerId);
    drag.moving = true;
    drag.row.classList.add('moving');
    drag.x = event.clientX; drag.y = event.clientY;
    cancelAnimationFrame(frame);
    locate();
  });
  list.addEventListener('pointerup', event => {
    if (drag?.id !== event.pointerId) return;
    const {row, target, moving} = drag;
    clear();
    if (!moving) return;
    suppressClick = true;
    if (!target || input.value.trim() || !palette.open) return;
    const destination = app.state.notes.findIndex(note => note.id === target.dataset.id);
    moveNoteTo(row.dataset.id, destination);
    palette.render({selectedId:row.dataset.id});
    input.focus();
  });
  list.addEventListener('click', event => {
    if (suppressClick && event.detail) event.stopPropagation();
    suppressClick = false;
  }, true);
  list.addEventListener('lostpointercapture', event => {
    if (event.target === list || !drag?.moving) clear();
  });
  window.addEventListener('blur',clear);
  return clear;
}
