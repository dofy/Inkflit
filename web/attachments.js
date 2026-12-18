import { EditorSelection, EditorState, Prec, StateEffect, StateField } from '@codemirror/state';
import { isolateHistory } from '@codemirror/commands';
import { Decoration, EditorView, RectangleMarker, ViewPlugin, WidgetType, layer } from '@codemirror/view';
import { CodeMirror, getCM } from '@replit/codemirror-vim';
import { app, current, updateCachedEditor } from './app.js';
import { nearestEditablePosition } from './block-protection.js';
import { taskContentPosition } from './tasks.js';
import { persist } from './persistence.js';
import { scopeAt } from './features.js';
import { t } from './i18n.js';
import { reference, attachmentName } from './attachment-reference.js';
import { showToast } from './toast.js';

const handler = () => globalThis.window?.webkit?.messageHandlers?.inkflitAttachment;
const maxImageBytes = 25 * 1024 * 1024;
const fileExtension = /\.([a-z0-9]+)$/i;
const fileIconTypes = new Map(Object.entries({
  image: 'apng avif bmp gif heic heif ico jpeg jpg png svg tiff tif webp',
  pdf: 'pdf',
  document: 'doc docx log md markdown odt pages rtf text txt',
  spreadsheet: 'csv numbers ods tsv xls xlsm xlsx',
  presentation: 'key odp ppt pptx',
  archive: '7z bz2 gz rar tar tgz xz zip',
  audio: 'aac aiff alac flac m4a mp3 ogg opus wav',
  video: 'avi m4v mkv mov mp4 mpeg mpg webm',
  code: 'c cpp css go h html java js json jsx php py rb rs sh sql swift toml ts tsx xml yaml yml'
}).flatMap(([type, extensions]) => extensions.split(' ').map(extension => [extension, type])));

function referenceText({ path, name, image }) {
  const label = name.replace(/[\u0000-\u001f\u007f]/g, ' ').trim().replace(/[\\[\]]/g, '\\$&');
  return (image ? '!' : '') + '[' + (label || path.split('/').at(-1)) + '](../attachments/' + path + ')';
}

function attachmentIconClass(path, name, image) {
  if (image) return 'attachment-image';
  const extension = (fileExtension.exec(path) ?? fileExtension.exec(name))?.[1].toLowerCase();
  return 'attachment-' + (fileIconTypes.get(extension) ?? 'file');
}

export function attachmentIcon({ iconClass }) {
  const icon = document.createElement('span');
  icon.className = 'attachment-icon ' + iconClass;
  icon.setAttribute('aria-hidden', 'true');
  return icon;
}

export function openAttachment({ path, name, image }) {
  handler()?.postMessage({ action: 'open', path, name, image })
    .catch(() => showToast('attachment.openFailed'));
}

const attachmentHover = ViewPlugin.fromClass(class {
  constructor() { window.addEventListener('blur', this.dismiss); }

  start(button, path) {
    this.dismiss();
    const bridge = handler();
    if (!bridge) return;
    const pending = this.pending = { button };
    this.timer = setTimeout(async () => {
      const thumbnail = document.createElement('img');
      thumbnail.className = 'attachment-hover-preview';
      thumbnail.alt = '';
      try {
        const encoded = await bridge.postMessage({ action: 'thumbnail', path });
        if (this.pending !== pending) return;
        thumbnail.src = 'data:image/png;base64,' + encoded;
        await thumbnail.decode();
      } catch { return; }
      if (this.pending !== pending || !button.isConnected) return;
      document.body.append(thumbnail);
      this.thumbnail = thumbnail;
      const icon = button.getBoundingClientRect(), size = thumbnail.getBoundingClientRect();
      const { clientWidth, clientHeight } = document.documentElement;
      const gap = 6;
      const left = Math.max(gap, Math.min(icon.left, clientWidth - size.width - gap));
      const top = icon.bottom + size.height + 2 * gap <= clientHeight
        ? icon.bottom + gap : Math.max(gap, icon.top - size.height - gap);
      thumbnail.style.left = left + 'px';
      thumbnail.style.top = top + 'px';
    }, 300);
  }

  dismiss = () => {
    clearTimeout(this.timer);
    this.pending = null;
    this.thumbnail?.remove();
    this.thumbnail = null;
  };

  leave(button) {
    if (this.pending?.button === button) this.dismiss();
  }

  update(update) {
    if (update.docChanged || update.selectionSet || update.viewportChanged || update.geometryChanged) this.dismiss();
  }

  destroy() {
    window.removeEventListener('blur', this.dismiss);
    this.dismiss();
  }
}, {
  eventObservers: { scroll() { this.dismiss(); }, blur() { this.dismiss(); } }
});

class AttachmentLink extends WidgetType {
  constructor(path, name, image) {
    super();
    this.path = path;
    this.name = name;
    this.image = image;
    this.iconClass = attachmentIconClass(path, name, image);
  }
  eq(other) {
    return this.path === other.path && this.name === other.name && this.image === other.image;
  }
  toDOM(view) {
    const button = document.createElement('button');
    button.type = 'button';
    button.className = 'cm-attachment-link';
    button.dataset.filename = this.name;
    if (!this.image) button.title = this.name;
    button.setAttribute('aria-label', this.name);
    button.tabIndex = -1;
    button.append('\u00A0', attachmentIcon(this));
    if (this.image) {
      button.addEventListener('pointerenter', event => {
        if (event.pointerType === 'mouse' && !event.buttons) view.plugin(attachmentHover)?.start(button, this.path);
      });
      button.addEventListener('pointerleave', () => view.plugin(attachmentHover)?.leave(button));
      button.addEventListener('pointerdown', () => view.plugin(attachmentHover)?.leave(button));
    }
    button.addEventListener('click', event => {
      if (event.detail && (event.shiftKey || view.state.selection.ranges.length > 1 || !view.state.selection.main.empty)) return;
      view.plugin(attachmentHover)?.leave(button);
      openAttachment(this);
    });
    return button;
  }
  coordsAt(button, pos) {
    // Measure the character cell itself so a wrapped icon gets the same caret as text.
    const range = button.ownerDocument.createRange();
    range.selectNodeContents(button.firstChild);
    const { top, height } = range.getBoundingClientRect();
    const { left, right } = button.getBoundingClientRect();
    return new DOMRect(pos ? right : left, top, 0, height);
  }
  ignoreEvent(event) { return !event.type.startsWith('drag') && event.type !== 'drop' && event.type !== 'mousedown'; }
}

function linkDecorations(doc) {
  const decorations = [];
  for (const match of doc.toString().matchAll(reference)) {
    const [text, image, label, path] = match, from = match.index;
    if (scopeAt(doc, doc.lineAt(from).number)?.mode === 'env') continue;
    decorations.push(Decoration.replace({
      widget: new AttachmentLink(path, attachmentName(label), image === '!')
    }).range(from, from + text.length));
  }
  return Decoration.set(decorations);
}

// Include both edges so CodeMirror's zero-width cursor buffers wrap with
// the button. Keep the mark out of the atomic ranges used for editing.
const attachmentUnit = Decoration.mark({ class: 'cm-attachment-unit', inclusive: true });

const links = StateField.define({
  create: state => linkDecorations(state.doc),
  update: (ranges, tr) => tr.docChanged ? linkDecorations(tr.newDoc) : ranges,
  provide: field => [
    EditorView.decorations.from(field),
    EditorView.outerDecorations.from(field, ranges => {
      const units = [];
      for (const link = ranges.iter(); link.value; link.next()) {
        units.push(attachmentUnit.range(link.from, link.to));
      }
      return Decoration.set(units);
    }),
    EditorView.atomicRanges.of(view => view.state.field(field))
  ]
});

export function hasAttachments(state) { return !!state.field(links, false)?.size; }

export function noteAttachments(state) {
  const items = new Map();
  state.field(links, false)?.between(0, state.doc.length, (_from, _to, { widget }) => {
    if (!items.has(widget.path)) items.set(widget.path, widget);
  });
  return [...items.values()];
}

export function attachmentAt(state, position) {
  let match;
  state.field(links, false)?.between(position, position, (from, to, { widget }) => {
    if (from <= position && position < to) match = { from, to, widget };
  });
  return match;
}

export function attachmentUnderCursor(state) {
  if (state.selection.ranges.length > 1) return null;
  const { anchor, head } = state.selection.main;
  const position = anchor < head && state.sliceDoc(head, head + 1) !== '\n' ? head - 1 : head;
  return attachmentAt(state, position);
}

// Give each attachment one word-motion character that won't join the preceding word.
// Padding preserves the offsets of the Markdown document.
export function attachmentMotionLine(state, lineNumber, text) {
  if (!text) return text;
  const line = state.doc.line(lineNumber + 1);
  let result = '', start = 0;
  state.field(links, false)?.between(line.from, line.to, (from, to) => {
    const prefix = text.slice(start, from - line.from), previous = prefix.at(-1);
    const marker = previous && !/\s/.test(previous) && !CodeMirror.isWordChar(previous) ? 'a' : '\uFFFC';
    result += prefix + marker + ' '.repeat(to - from - 1);
    start = to - line.from;
  });
  return result + text.slice(start);
}

// Vim counts source offsets for h/l and their operators, including x.
export function attachmentCharMotion(cm, head, { forward, repeat }) {
  const state = cm.cm6.state;
  if (head.line < 0 || head.line >= state.doc.lines) {
    return { line: head.line, ch: head.ch + (forward ? repeat : -repeat) };
  }
  const line = state.doc.line(head.line + 1);
  const ranges = [];
  state.field(links, false)?.between(line.from, line.to, (from, to) => { ranges.push({ from, to }); });
  if (!forward) ranges.reverse();
  let position = line.from + head.ch, steps = repeat;
  for (const { from, to } of ranges) {
    if (forward ? position >= to : position <= from) continue;
    const gap = Math.max(0, forward ? from - position : position - to);
    if (steps <= gap) break;
    steps -= gap + 1;
    position = forward ? to : from;
  }
  return { line: head.line, ch: position - line.from + (forward ? steps : -steps) };
}

const protectLinks = EditorState.changeFilter.of(tr => {
  if (!tr.docChanged || tr.isUserEvent('undo') || tr.isUserEvent('redo')) return true;
  let splitsLink = false;
  tr.changes.iterChangedRanges((from, to) => {
    if (attachmentAt(tr.startState, from)?.from < from || attachmentAt(tr.startState, to)?.from < to) splitsLink = true;
  });
  return !splitsLink;
});

export function expandAttachmentSelection(state, range) {
  if (range.empty) return range;
  const first = attachmentAt(state, range.from), last = attachmentAt(state, range.to);
  const from = first?.from ?? range.from;
  const to = last && range.to > last.from ? last.to : range.to;
  return from === range.from && to === range.to ? range :
    range.anchor < range.head ? EditorSelection.range(from, to) : EditorSelection.range(to, from);
}

const linkSelections = Prec.high(EditorState.transactionFilter.of(tr => {
  if (!tr.selection && !tr.docChanged) return tr;
  const selection = tr.newSelection;
  const ranges = selection.ranges.map((range, i) => {
    const previous = tr.startState.selection.ranges[i]?.head ?? range.head;
    if (!range.empty) return expandAttachmentSelection(tr.state, range);
    const link = attachmentAt(tr.state, range.head);
    if (!link || link.from === range.head) return range;
    const vim = app.editor?.state === tr.startState ? getCM(app.editor)?.state.vim : null;
    const atLineEnd = link.to === tr.newDoc.lineAt(range.head).to;
    const after = (previous < range.head && (vim?.insertMode || previous >= link.from)) ||
      (atLineEnd && previous === link.to);
    return EditorSelection.cursor(after ? link.to : link.from, after ? -1 : 1);
  });
  return ranges.every((range, i) => range === selection.ranges[i]) ? tr :
    [tr, { selection: EditorSelection.create(ranges, selection.mainIndex), sequential: true }];
}));

const attachmentCursor = EditorView.editorAttributes.of(view => {
  const link = attachmentUnderCursor(view.state);
  // The Vim block cursor draws the source character by default.
  return link ? { class: 'cm-attachment-cursor ' + link.widget.iconClass } : {};
});

// Keep the original target across edits and note navigation while files load.
const begin = StateEffect.define();
const end = StateEffect.define();
const bookmarks = StateField.define({
  create: () => new Map(),
  update(ranges, transaction) {
    const effects = transaction.effects.filter(effect => effect.is(begin) || effect.is(end));
    if (!effects.length && (!transaction.docChanged || !ranges.size)) return ranges;
    const next = new Map();
    for (const [id, range] of ranges) next.set(id, range.map(transaction.changes, 1));
    for (const effect of effects) {
      if (effect.is(begin)) next.set(effect.value.id, effect.value.range);
      else next.delete(effect.value);
    }
    return next;
  }
});

async function insertAttachments(view, range, load, replaceTrigger = false) {
  if (view.state.selection.ranges.length > 1) return;
  const snapshot = app.state;
  const note = current();
  const isCurrent = () => app.state === snapshot && snapshot.notes.includes(note);
  const id = Symbol();
  const trigger = replaceTrigger ? view.state.sliceDoc(range.from, range.to) : null;
  view.dispatch({ effects: begin.of({ id, range }) });
  let items, failed;
  try { ({ items, failed } = await load(note.id, isCurrent)); }
  catch { items = []; failed = true; }
  if (!isCurrent()) return;
  const visible = snapshot.selected === note.id ? app.editor : null;
  const cached = visible ? null : app.editorCache.get(note.id);
  const state = visible?.state ?? cached?.state;
  const target = state?.field(bookmarks).get(id);
  if (!target) return;
  const spec = { effects: end.of(id) };
  if (items.length && (trigger === null || state.sliceDoc(target.from, target.to) === trigger)) {
    const insert = items.map(referenceText).join(' ');
    const main = state.selection.main;
    const follow = state.selection.ranges.length === 1 &&
      (main.eq(target) || (trigger !== null && main.empty && main.head === target.to));
    Object.assign(spec, {
      changes: { from: target.from, to: target.to, insert },
      userEvent: 'input.attachment',
      annotations: isolateHistory.of('full'),
      ...(follow && { selection: { anchor: target.from + insert.length }, scrollIntoView: true })
    });
  }
  if (visible) visible.dispatch(spec);
  else {
    updateCachedEditor(cached, spec);
    if (spec.changes) {
      note.content = cached.state.doc.toString();
      note.updated = new Date().toISOString();
      persist();
    }
  }
  if (failed) showToast('attachment.importFailed');
}

export function canChooseAttachments(editor = app.editor) {
  return !!handler() && (!editor || editor.state.selection.ranges.length === 1);
}
const loadSelectedFiles = noteID => handler().postMessage({ action: 'choose', noteID });
export function chooseAttachments(view) {
  insertAttachments(view, view.state.selection.main, loadSelectedFiles);
}

export function attachmentOption(query) {
  if (!canChooseAttachments() || !'attach'.startsWith(query)) return null;
  return {
    label: '@attach',
    detail: t('attachment.choose'),
    apply(view, _completion, from, to) {
      insertAttachments(view, EditorSelection.range(from, to), loadSelectedFiles, true);
    }
  };
}

function readImage(file) {
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () => resolve(reader.result.slice(reader.result.indexOf(',') + 1));
    reader.onerror = reader.onabort = reject;
    reader.readAsDataURL(file);
  });
}

async function importImages(files, noteID, isCurrent) {
  const items = [];
  let failed = !files.length;
  for (const file of files) {
    if (!file.size || file.size > maxImageBytes) { failed = true; continue; }
    try {
      const data = await readImage(file);
      if (!isCurrent()) break;
      items.push(await handler().postMessage({ action: 'import-image', noteID, data, name: file.name }));
    } catch { failed = true; }
  }
  return { items, failed };
}

const setDropPosition = StateEffect.define();
const dropPosition = StateField.define({
  create: () => null,
  update(position, transaction) {
    for (const effect of transaction.effects) if (effect.is(setDropPosition)) return effect.value;
    return position === null ? null : transaction.changes.mapPos(position);
  }
});
const dropMarker = layer({
  above: true,
  update: update => update.startState.field(dropPosition) !== update.state.field(dropPosition),
  markers(view) {
    const pos = view.state.field(dropPosition);
    return pos === null ? [] : RectangleMarker.forRange(view, 'cm-attachment-drop', EditorSelection.cursor(pos));
  }
});

function moveDropMarker(view, pos) {
  if (view.state.field(dropPosition) !== pos) view.dispatch({ effects: setDropPosition.of(pos) });
}

const hasFiles = event => event.dataTransfer?.types.includes('Files');
const supportedImageName = /\.(?:apng|avif|bmp|gif|heic|heif|ico|jpe?g|png|tiff?|webp)$/i;
const canBeImage = file => file.type.startsWith('image/') || supportedImageName.test(file.name);
function positionAt(view, event) {
  const pos = view.posAtCoords({ x: event.clientX, y: event.clientY }, false);
  return taskContentPosition(view.state, nearestEditablePosition(view.state.doc, pos, pos, true));
}

const input = Prec.highest(EditorView.domEventHandlers({
  paste(event, view) {
    const files = Array.from(event.clipboardData?.files ?? []).filter(canBeImage);
    if (!handler() || !app.state || !files.length) return false;
    insertAttachments(view, view.state.selection.main, (noteID, isCurrent) => importImages(files, noteID, isCurrent));
    return true;
  },
  dragover(event, view) {
    if (!handler() || !app.state || !hasFiles(event)) return false;
    // File data is protected until drop. Some sources expose no MIME type here.
    const items = Array.from(event.dataTransfer.items).filter(item => item.kind === 'file');
    const canDrop = !items.length || items.some(item => !item.type || item.type === 'application/octet-stream' || item.type.startsWith('image/'));
    moveDropMarker(view, canDrop ? positionAt(view, event) : null);
    if (canDrop) event.dataTransfer.dropEffect = 'copy';
    return canDrop;
  },
  dragleave(event, view) {
    if (!(event.relatedTarget instanceof Node) || !view.contentDOM.contains(event.relatedTarget)) moveDropMarker(view, null);
    return false;
  },
  dragend(_event, view) { moveDropMarker(view, null); return false; },
  drop(event, view) {
    if (!handler() || !app.state || !hasFiles(event)) return false;
    const files = Array.from(event.dataTransfer.files).filter(canBeImage);
    moveDropMarker(view, null);
    if (!files.length) return false;
    const pos = positionAt(view, event);
    view.focus();
    view.dispatch({ selection: { anchor: pos } });
    insertAttachments(view, EditorSelection.cursor(pos), (noteID, isCurrent) => importImages(files, noteID, isCurrent));
    return true;
  }
}));

export const attachments = [bookmarks, links, protectLinks, linkSelections, attachmentCursor, attachmentHover, dropPosition, dropMarker, input];
