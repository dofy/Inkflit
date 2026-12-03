import { nativeHandler } from './app.js';
import { showToast } from './toast.js';

export function copyText(content, kind) {
  const handler = nativeHandler();
  if (handler) handler.postMessage({ type: 'copyText', content, kind });
  else if (navigator.clipboard?.writeText) navigator.clipboard.writeText(content).then(
    () => showToast(kind === 'code' ? 'toast.codeCopied' : 'toast.copied'),
    () => showToast(kind === 'code' ? 'toast.codeCopyFailed' : 'toast.copyFailed')
  );
  else {
    showToast(kind === 'code' ? 'toast.codeCopyFailed' : 'toast.copyFailed');
    return false;
  }
  return true;
}
