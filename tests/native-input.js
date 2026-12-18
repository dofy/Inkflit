// Bundled in the background test copy only. Use WebKit's editing command for
// the default action of untrusted events. Never set the expected note state.
import '../web/editor.js';
import { finishProtectionTurn } from './native-protection.js';

window.nativeFinishProtectionTurn = finishProtectionTurn;

const special = new Map([
  [36, ['Enter', 13]], [48, ['Tab', 9]], [49, [' ', 32, 'Space']],
  [51, ['Backspace', 8]], [53, ['Escape', 27]], [125, ['ArrowDown', 40]], [126, ['ArrowUp', 38]],
  [24, [null, 187, 'Equal']], [27, [null, 189, 'Minus']],
  [30, [null, 221, 'BracketRight']], [33, [null, 219, 'BracketLeft']],
  [39, [null, 222, 'Quote']], [41, [null, 186, 'Semicolon']], [43, [null, 188, 'Comma']],
  [44, [null, 191, 'Slash']], [47, [null, 190, 'Period']],
]);

export function keyboardOptions({ scan, text, base, ...mods }) {
  const [name, number, code] = special.get(scan) ?? [];
  const letter = base.toUpperCase();
  return { ...mods, key: name ?? (mods.ctrlKey ? base : text),
    code: code ?? name ?? (/^\d$/.test(base) ? 'Digit' : 'Key') + letter,
    keyCode: number ?? letter.charCodeAt(0), bubbles: true, cancelable: true };
}

window.nativeTestKey = input => {
  const target = document.activeElement;
  if (!target || target === document.body) throw Error('no focused keyboard target');
  const options = keyboardOptions(input);
  const event = type => new KeyboardEvent(type, options);
  const { key, ctrlKey, altKey, metaKey } = options;
  if (target.dispatchEvent(event('keydown')) && !ctrlKey && !altKey && !metaKey) {
    if (key === 'Enter' && target.form) target.form.requestSubmit();
    else if (key.length === 1 || key === 'Backspace' || key === 'Enter') {
      if (document.activeElement !== target) throw Error('focus changed before input');
      const command = key === 'Backspace' ? 'delete' : key === 'Enter' ? 'insertParagraph' : 'insertText';
      if (!document.execCommand(command, false, key.length === 1 ? key : null))
        throw Error('WebKit rejected ' + command);
    }
  }
  target.dispatchEvent(event('keyup'));
  return true;
};
