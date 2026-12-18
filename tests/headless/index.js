import { visited } from './checks.js';
import { typography, comments, cursor, checklist } from './editor.js';
import { environment } from './environment.js';
import { chrome, themes } from './chrome.js';
import { reading } from './reading.js';

const scenes = { typography, comments, cursor, checklist, environment, chrome, themes, reading };
window.runChecks = async (name) => {
  window.setLanguage('en');
  window.setEditorTheme('github-light');
  window.setVimEnabled(true);
  await document.fonts.ready;
  await scenes[name]();
  return [...visited];
};
