import { visited } from './checks.js';
import { typography, comments, cursor, checklist } from './editor.js';
import { environment } from './environment.js';
import { chrome, themes } from './chrome.js';
import { reading } from './reading.js';
import { panels } from './panels.js';
import { measurePanel } from './panel-contrast.js';
import { largeNote } from './large-note.js';
import { attachmentEditing, inlineStyles } from './inline.js';
import { cards, cardStyles } from './cards.js';
import { calculations, calculationStyles } from './calculations.js';
import { writingAndLock, focusStyles } from './focus.js';
import { activeLines } from './active-lines.js';

const scenes = { typography, comments, cursor, checklist, environment, chrome, themes, reading, largeNote, cards, calculations, writingAndLock };
window.runChecks = async (name, theme) => {
  window.setLanguage('en');
  window.setEditorTheme('github-light');
  window.setVimEnabled(true);
  await document.fonts.ready;
  const result = await scenes[name]();
  if (name === 'typography') attachmentEditing();
  if (name === 'chrome') {
    window.setEditorTheme(theme);
    focusStyles();
    await calculationStyles();
    cardStyles();
    inlineStyles();
    await activeLines();
    if (innerWidth <= 340 && matchMedia('(prefers-reduced-motion: reduce)').matches) window.setLanguage('ja');
    await panels(async stage => {
      measurePanel();
      if (stage === 'scripts') {
        await window.hoverScript(true);
        measurePanel();
        await window.hoverScript(false);
      }
    });
  }
  return { sites: [...visited], scroll: name === 'largeNote' ? result : null };
};
