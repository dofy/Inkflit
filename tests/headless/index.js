import { visited } from './checks.js';
import { typography, comments, cursor, checklist } from './editor.js';
import { environment } from './environment.js';
import { chrome, themes } from './chrome.js';
import { reading } from './reading.js';
import { panels } from './panels.js';
import { measurePanel } from './panel-contrast.js';
import { largeNote } from './large-note.js';
import { attachmentEditing, inlineStyles } from './inline.js';

const scenes = { typography, comments, cursor, checklist, environment, chrome, themes, reading, largeNote };
window.runChecks = async (name, theme) => {
  window.setLanguage('en');
  window.setEditorTheme('github-light');
  window.setVimEnabled(true);
  await document.fonts.ready;
  const result = await scenes[name]();
  if (name === 'typography') attachmentEditing();
  if (name === 'chrome') {
    window.setEditorTheme(theme);
    inlineStyles();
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
