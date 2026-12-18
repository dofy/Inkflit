import { nativeHandler } from './app.js';
import { showToast } from './toast.js';

export function copyBlockBody(doc, scope) {
  if (scope?.mode !== 'code' && scope?.mode !== 'env') return false;
  const from = scope.start < doc.lines ? doc.line(scope.start + 1).from : doc.length;
  return copyText(doc.sliceString(from, doc.line(scope.last).to), scope.mode);
}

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
