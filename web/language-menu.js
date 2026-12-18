import { markerPrefix, scopesOf } from './features.js';
import { t } from './i18n.js';
import { currentBlockScope, closeBlockMenu } from './block-menu.js';
import { codeLanguage } from './code-languages.js';
import { closeCompletion } from '@codemirror/autocomplete';

const languages = [['','editor.plainText'],['javascript','JavaScript'],['typescript','TypeScript'],['python','Python'],['swift','Swift'],['json','JSON'],['html','HTML'],['css','CSS'],['sql','SQL'],['shell','Shell'],['markdown','Markdown']];
const names = new Map(languages);
let menu, input, results, getView, active = null;

export function languageLabel(language = '') { return t(names.get(language) ?? language); }

export function initLanguageMenu(element, view) {
  menu=element; input=element.querySelector('input'); results=element.querySelector('[role="listbox"]'); getView=view;
  input.addEventListener('input', () => {
    if (!active) return;
    filterChoices();
    position(getView(), active.scope, active.button);
  });
  document.addEventListener('mousedown', event => {
    if(active && !menu.contains(event.target) && !event.target.closest?.('.block-language')) closeLanguageMenu();
  });
  window.addEventListener('blur', () => closeLanguageMenu());
  window.addEventListener('resize', () => { if (active) position(getView(), active.scope, active.button); });
}
export function languageMenuOpen() { return !!active; }
export function closeLanguageMenu(refocus = false) {
  if(active?.button) active.button.setAttribute('aria-expanded','false');
  active=null; if(menu) menu.hidden=true;
  if (refocus) getView()?.focus();
}
function filterChoices() {
  const query = input.value.trim().toLocaleLowerCase();
  active.choices = active.languages.filter(([value, label]) => {
    if (!query) return true;
    const description = codeLanguage(value);
    const terms = [value, t(label), ...(description?.alias ?? []), ...(description?.extensions ?? [])];
    return terms.some(term => term.toLocaleLowerCase().includes(query));
  });
  active.index = query ? 0 : Math.max(0, active.choices.findIndex(([value]) => value === (active.scope.language || '')));
  results.scrollTop = 0;
  render();
}
function render() {
  const scrollTop = results.scrollTop;
  results.replaceChildren();
  if (!active.choices.length) {
    const empty = document.createElement('div');
    empty.className = 'language-menu-empty';
    empty.setAttribute('role', 'status');
    empty.textContent = t('editor.noMatchingLanguages');
    results.append(empty);
    input.removeAttribute('aria-activedescendant');
    return;
  }
  active.choices.forEach(([value,label], index) => {
    const item=document.createElement('button'); item.type='button'; item.className='language-menu-item';
    item.tabIndex=-1; item.id='language-option-'+index;
    item.setAttribute('role','option'); item.setAttribute('aria-selected',String(index===active.index));
    const name=document.createElement('span'); name.textContent=t(label);
    const mark=document.createElement('span'); mark.className='language-menu-check'; mark.textContent=value===(active.scope.language||'')?'✓':'';
    mark.setAttribute('aria-hidden','true');
    item.append(name,mark); item.addEventListener('mousedown',event=>event.preventDefault()); item.addEventListener('click',()=>choose(value)); results.append(item);
  });
  results.scrollTop = scrollTop;
  const selected = results.querySelector('[aria-selected="true"]');
  input.setAttribute('aria-activedescendant', selected.id);
  revealSelection(selected);
}
function revealSelection(selected = results.querySelector('[aria-selected="true"]')) {
  if (!selected) return;
  const viewport = results.getBoundingClientRect(), row = selected.getBoundingClientRect();
  if (row.top < viewport.top) results.scrollTop -= viewport.top - row.top;
  else if (row.bottom > viewport.bottom) results.scrollTop += row.bottom - viewport.bottom;
}
function position(editor, scope, button) {
  const parent=menu.offsetParent.getBoundingClientRect();
  const coords=button?.getBoundingClientRect() || editor.coordsAtPos(editor.state.doc.line(scope.start).from) || editor.coordsAtPos(editor.state.selection.main.head);
  if(!coords)return;
  const below=Math.max(0,parent.bottom-coords.bottom-12), above=Math.max(0,coords.top-parent.top-12);
  menu.style.maxHeight='';
  const height=menu.offsetHeight;
  const placeBelow=height<=below || (height>above && below>=above);
  const available=placeBelow ? below : above;
  if(height>available) menu.style.maxHeight=available+'px';
  const left=Math.max(8,Math.min(coords.left-parent.left,parent.width-menu.offsetWidth-8));
  const top=placeBelow ? coords.bottom-parent.top+4 : coords.top-parent.top-menu.offsetHeight-4;
  menu.style.left=left+'px'; menu.style.top=top+'px';
  revealSelection();
}
export function openLanguageMenu(editor, scope, button=null) {
  if(!editor || scope?.mode!=='code' || !(scope.global || (scope.kind==='block' && scope.closed)))return false;
  closeBlockMenu(); closeLanguageMenu(); closeCompletion(editor);
  const choices=[...languages];
  if(scope.language && !choices.some(([value])=>value===scope.language))choices.push([scope.language,scope.language]);
  active={scope,button,languages:choices,choices:[],index:0};
  if(button)button.setAttribute('aria-expanded','true');
  input.value='';
  input.placeholder=t('editor.searchCodeLanguage');
  input.setAttribute('aria-label', input.placeholder);
  results.setAttribute('aria-label', t('editor.codeLanguage'));
  menu.hidden=false; filterChoices(); position(editor,scope,button);
  input.focus({preventScroll:true});
  return true;
}
export function currentLanguageScope(state) {
  if (state.selection.ranges.length > 1) return null;
  const global=scopesOf(state.doc).find(item=>item.global);
  // In a whole-note code mode the first line names the language.
  const scope=global?.mode==='code' ? global : currentBlockScope(state);
  return scope?.mode==='code' ? scope : null;
}
export function openCurrentLanguageMenu(editor) {
  const scope=currentLanguageScope(editor.state);
  if(!scope)return false;
  const line=editor.state.doc.line(scope.start);
  const button=[...editor.dom.querySelectorAll('.block-language')].find(el=>editor.state.doc.lineAt(editor.posAtDOM(el)).number===line.number);
  return openLanguageMenu(editor,scope,button);
}
function choose(language) {
  const editor=getView(), current=active;
  if(!editor || !current)return;
  // The selection may be in another block when opened with the mouse.
  const line=editor.state.doc.line(current.scope.start), header=/^(\s*code)(?:\s+[\w+.-]+)?(\s*:.*)?$/i.exec(line.text);
  let insert;
  if(current.scope.global && header) insert=header[1]+(language?' '+language:'')+(header[2]||'');
  else if(!current.scope.global && /^:::inkflit code(?:\s|$)/.test(line.text)) insert=`${markerPrefix} code`+(language?' '+language:'');
  else { closeLanguageMenu(); return; }
  const changes=editor.state.changes({from:line.from,to:line.to,insert});
  closeLanguageMenu();
  editor.dispatch({changes,selection:editor.state.selection.map(changes),userEvent:'input.block.language'}); editor.focus();
}
export function handleLanguageMenuKey(event) {
  if(!active || event.metaKey || event.altKey || event.ctrlKey)return false;
  if(event.key==='Escape'||event.key==='Tab') {closeLanguageMenu(true);return true;}
  if(event.key==='ArrowDown'||event.key==='ArrowUp') {
    if(active.choices.length) {active.index=(active.index+(event.key==='ArrowDown'?1:-1)+active.choices.length)%active.choices.length;render();}
    return true;
  }
  if((event.key==='Home'||event.key==='End')&&!input.value&&active.choices.length) {active.index=event.key==='Home'?0:active.choices.length-1;render();return true;}
  if(event.key==='Enter') { const choice=active.choices[active.index]; if(choice) choose(choice[0]); return true;}
  return false;
}
