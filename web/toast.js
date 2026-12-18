import { $ } from './app.js';
import { t } from './i18n.js';

const info = { tone: 'info', icon: 'info' };
const check = { tone: 'success', icon: 'check' };
const error = { tone: 'error', icon: 'error' };
const scriptInfo = { tone: 'info', icon: 'script' };
const feedback = {
  'toast.copied': check,
  'toast.codeCopied': check,
  'toast.noteFormatted': check,
  'toast.noFormattingChanges': info,
  'toast.copyFailed': error,
  'toast.codeCopyFailed': error,
  'toast.linkOpenFailed': error,
  'attachment.openFailed': error,
  'attachment.importFailed': error,
  'windowPin.off': { tone: 'info', icon: 'pin-off' },
  'windowPin.keepOpen': { tone: 'success', icon: 'pin' },
  'windowPin.alwaysOnTop': { tone: 'success', icon: 'pin-top' },
  'toast.editorFontSize': { tone: 'info', icon: 'type' },
  'toast.globalShortcutRestored': { tone: 'success', icon: 'keyboard' },
  'settings.globalShortcutCleared': { tone: 'info', icon: 'keyboard' },
  'script.done': scriptInfo,
  'script.busy': scriptInfo,
  'script.noRecent': scriptInfo,
  'script.warning': error, // postError
  'script.failed': error,
  'script.conflict': error,
  'script.locked': error,
  'script.missing': error,
  'script.unavailable': error,
  'script.timeout': error,
  'script.limit': error,
  'script.markers': error,
};

let active;

export function renderEscapeHint(hint) {
  const text = t('editor.escapeToHide');
  const index = text.search(/\bEsc\b/);
  if (index < 0) { hint.textContent = text; return; }
  const key = document.createElement('kbd');
  key.textContent = 'Esc';
  hint.replaceChildren(text.slice(0, index), key, text.slice(index + 3));
}

// Reuse the toolbar's pin geometry without altering the live SVG.
function pinMask(filled) {
  const pin = $('pin-window').querySelector('svg').cloneNode(true);
  pin.setAttribute('stroke-width', '2');
  if (filled) pin.querySelector('.pin-head').setAttribute('fill', 'currentColor');
  return `url("data:image/svg+xml,${encodeURIComponent(new XMLSerializer().serializeToString(pin))}")`;
}

function clearToast() {
  if (!active) return;
  const { toast, button, timer, observer } = active;
  active = null;
  clearTimeout(timer);
  observer?.disconnect();
  toast.onmouseenter = toast.onmouseleave = null;
  if (button) button.onclick = null;
  toast.replaceChildren();
  toast.style.removeProperty('--notice-icon');
  toast.classList.remove('is-scrollable');
  toast.classList.remove('is-ready');
  delete toast.dataset.tone;
  delete toast.dataset.icon;
}

export function clearScriptToast() {
  if (active?.script) clearToast();
}

export function showScriptToast(status, message, copy, copyText) {
  renderToast(status, t(status), {}, { message, copy, copyText });
}

export function showToast(key, value = '', options = {}) {
  renderToast(key, t(key).replace(/%[ds]/, () => String(value)), options);
}

// Script results and native status-only notifications share the same live region.
function renderToast(key, text, options, result) {
  clearToast();
  if (!text) return;
  const toast = $('command-toast');
  const script = !!result || key.startsWith('script.');
  const defaults = feedback[key] ?? (script ? scriptInfo : info);
  const { tone = defaults.tone, icon = defaults.icon, duration } = options;
  const entry = active = { toast, script };
  toast.dataset.tone = tone;
  toast.dataset.icon = icon;
  if (['pin', 'pin-off', 'pin-top'].includes(icon)) toast.style.setProperty('--notice-icon', pinMask(icon === 'pin-top'));
  toast.textContent = text;
  if (result?.message) {
    const { message } = result;
    const detail = document.createElement('bdi');
    detail.className = 'script-message';
    detail.textContent = message.length > 180 ? message.slice(0, 179) + '…' : message;
    toast.append(detail);
  }
  if (typeof result?.copy === 'string') {
    const button = entry.button = document.createElement('button');
    button.type = 'button';
    button.className = 'script-copy';
    button.textContent = t('script.copy');
    button.onclick = () => { if (active === entry) result.copyText(result.copy); };
    toast.append(button);
  }
  toast.scrollTop = 0;
  // Measure at the final size before WebKit scales fractional text widths.
  // Only the last replacement in this turn should animate.
  queueMicrotask(() => {
    if (active === entry) toast.classList.add('is-ready');
  });
  if (tone !== 'error' && typeof ResizeObserver !== 'undefined') {
    // Keep short feedback click-through, but allow scrolling after a resize.
    entry.observer = new ResizeObserver(() => {
      if (active === entry) toast.classList.toggle('is-scrollable', toast.scrollHeight > toast.clientHeight);
    });
    entry.observer.observe(toast);
  }

  let remaining = entry.button ? 15000 : duration ?? (tone === 'error' ? 3600 : script ? 2600 : 1800);
  let deadline;
  function resume() {
    if (active !== entry || entry.timer != null) return;
    deadline = performance.now() + remaining;
    entry.timer = setTimeout(() => { if (active === entry) clearToast(); }, remaining);
  }
  if (tone === 'error') {
    toast.onmouseenter = () => {
      if (active !== entry || entry.timer == null) return;
      clearTimeout(entry.timer);
      entry.timer = null;
      remaining = Math.max(1000, deadline - performance.now());
    };
    toast.onmouseleave = resume;
    if (toast.matches(':hover')) return;
  }
  resume();
}
