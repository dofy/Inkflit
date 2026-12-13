import { app, $, focusNoteInput } from './app.js';
import { attachmentIcon, noteAttachments, openAttachment } from './attachments.js';
import { t } from './i18n.js';
import { createPalette } from './palette.js';

export let attachmentPalette;

export function initAttachmentPalette() {
  attachmentPalette = createPalette({
    id: 'attachment',
    rows: query => {
      if (!app.editor) return [];
      const search = query.trim().toLocaleLowerCase();
      return noteAttachments(app.editor.state).filter(item => item.name.toLocaleLowerCase().includes(search));
    },
    renderRow: (row, item) => {
      row.classList.add('attachment-row');
      row.title = item.name;
      const title = document.createElement('span');
      title.className = 'palette-row-title';
      title.textContent = item.name;
      row.append(attachmentIcon(item), title);
    },
    empty: () => t('attachment.noMatch'),
    choose: openAttachment,
    closed: focusNoteInput
  });
}

export function refreshAttachments(state) {
  const count = state ? noteAttachments(state).length : 0;
  $('attachment-count').textContent = count ? String(count) : '';
  $('attachments').hidden = !count;
  $('attachments').setAttribute('aria-label', t('attachment.list') + ' (' + count + ')');
  if (!count) attachmentPalette.close();
  else if (attachmentPalette.open) attachmentPalette.render();
}
