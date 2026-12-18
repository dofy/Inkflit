import { $ } from './app.js';
import { t } from './i18n.js';

let toastTimer;
let scriptVisible = false;

export function clearScriptToast() {
  if (!scriptVisible) return;
  clearTimeout(toastTimer);
  $('command-toast').replaceChildren();
  scriptVisible = false;
}

export function showScriptToast(status, message, copy, copyText) {
  const toast = $('command-toast');
  clearTimeout(toastTimer);
  scriptVisible = true;
  toast.textContent = t(status);
  if (message) {
    const detail = document.createElement('bdi');
    detail.className = 'script-message';
    detail.textContent = message.length > 180 ? message.slice(0, 179) + '…' : message;
    toast.append(detail);
  }
  if (typeof copy === 'string') {
    const button = document.createElement('button');
    button.className = 'script-copy';
    button.textContent = t('script.copy');
    button.onclick = () => copyText(copy);
    toast.append(button);
  }
  toastTimer = setTimeout(clearScriptToast, copy == null ? 2200 : 15000);
}

export function showToast(key, value = '') {
  clearScriptToast();
  const toast = $('command-toast');
  clearTimeout(toastTimer);
  toast.textContent = t(key).replace(/%[ds]/, () => String(value));
  toastTimer = setTimeout(() => { toast.textContent = ''; }, 1800);
}
