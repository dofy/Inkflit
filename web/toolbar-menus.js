import { $, focusNoteInput, nativeCommand } from './app.js';
import { t } from './i18n.js';
import { commandShortcutLabel, runCommand } from './commands.js';
import { canChooseAttachments } from './attachments.js';
import { activePalette } from './palettes.js';
import { closeBlockMenu } from './block-menu.js';
import { closeLanguageMenu } from './language-menu.js';

const labels = {
  'open-command-palette':'palette.commandPalette', 'new-note-first':'note.newAtStart',
  'add-attachments':'attachment.choose', help:'settings.openHelp',
  'delete-note':'note.delete', 'edit-settings':'nav.editSettings'
};

export function installToolbarMenus() {
  let popup, anchor;
  function close(restore = false) {
    if (!popup) return;
    anchor.setAttribute('aria-expanded','false');
    popup.hidden = true;
    popup = null;
    if (restore) focusNoteInput();
  }
  function toggle(button) {
    if (popup && anchor === button) { close(true); return; }
    close();
    activePalette()?.close();
    closeBlockMenu();
    closeLanguageMenu();
    anchor = button;
    popup = $(anchor.getAttribute('aria-controls'));
    anchor.setAttribute('aria-expanded','true');
    $('mode-help').textContent = t('nav.modeHint');
    for (const item of popup.querySelectorAll('button')) {
      const id = item.dataset.command;
      item.hidden = id === 'add-attachments' && (!canChooseAttachments() || !$('note-password-form').hidden);
      item.textContent = t(labels[id]);
      const shortcut = id === 'edit-settings' ? '' : commandShortcutLabel(id);
      if (shortcut) {
        const key = document.createElement('kbd');
        key.textContent = shortcut;
        item.append(key);
      }
    }
    popup.hidden = false;
    popup.querySelector('button:not([hidden])').focus({preventScroll:true});
  }
  for (const id of ['mode','more']) $(id).onclick = () => toggle($(id));
  for (const item of document.querySelectorAll('.toolbar-popover button')) {
    item.onclick = () => {
      const id = item.dataset.command;
      close(true);
      if (id === 'edit-settings') nativeCommand(id);
      else runCommand(id);
    };
  }
  document.addEventListener('pointerdown', event => {
    if (popup && !popup.contains(event.target) && !anchor.contains(event.target)) close();
  }, true);
  document.addEventListener('focusin', event => {
    if (popup && !popup.contains(event.target) && event.target !== anchor) close();
  });
  window.addEventListener('blur', () => close());
  window.addEventListener('keydown', event => {
    if (!popup || event.isComposing) return;
    if (event.metaKey || event.ctrlKey) { close(true); return; }
    const items = [...popup.querySelectorAll('button:not([hidden])')];
    if (event.key === 'Escape') close(true);
    else if (['Tab','ArrowUp','ArrowDown'].includes(event.key)) {
      const step = event.shiftKey || event.key === 'ArrowUp' ? -1 : 1;
      items[(items.indexOf(document.activeElement)+step+items.length)%items.length].focus();
    } else return;
    event.preventDefault();
    event.stopPropagation();
  }, true);
}
