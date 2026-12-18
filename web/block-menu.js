import { t } from './i18n.js';
import { paletteIcon } from './palette-icons.js';
import { enclosingBlock, scopeAt, markerPrefix, scopesOf } from './features.js';
import { setCompletionInput } from './app.js';
const items = [
  ['list','block.checklist','block.checklistDetail'],['math','block.math','block.mathDetail'],
  ['sum','block.sum','block.sumDetail'],['avg','block.average','block.averageDetail'],
  ['count','block.count','block.countDetail'],['code','block.code','block.codeDetail'],
  ['env','block.env','block.envDetail'],
  ['text','block.convertToText','block.convertToTextDetail'],['delete','block.delete','block.deleteDetail']
];
const icons = {
  list: 'list-checks', math: 'calculator', sum: 'sigma', avg: 'percent', count: 'hash',
  code: 'code-xml', env: 'key-round', text: 'pilcrow', delete: 'trash',
};
let menu, view, deleteShortcut, active=null;
let positioningScheduled=false;
export function initBlockMenu(element, getView, shortcut) {
  menu=element; view=getView; deleteShortcut=shortcut;
  document.addEventListener('mousedown', event=>{if(active && !menu.contains(event.target) && !event.target.closest?.('.block-type')) closeBlockMenu();});
  document.addEventListener('scroll', event=>{if(active && view()?.dom.contains(event.target)) schedulePosition();}, true);
  window.addEventListener('resize', schedulePosition);
  window.addEventListener('blur', closeBlockMenu);
}
export function blockMenuOpen() { return !!active; }
export function closeBlockMenu() { active=null; if(menu) menu.hidden=true; setCompletionInput('block',false); }
export function blockMenuChoices(scope, query='') {
  return items.map(([id,name,detail])=>[id,t(name),t(detail)]).filter(x=>(!['text','delete'].includes(x[0])||scope) && (x[0].includes(query.toLowerCase())||x[1].toLowerCase().includes(query.toLowerCase())));
}
function render(query='') {
  schedulePosition();
  const previousScrollTop=menu.scrollTop;
  const choices=blockMenuChoices(active.scope,query);
  active.choices=choices; active.index=Math.min(active.index,Math.max(0,choices.length-1));
  menu.replaceChildren();
  if(!choices.length) { const e=document.createElement('div');e.className='block-menu-empty';e.textContent=t('block.noMatches');menu.append(e); return; }
  choices.forEach(([id,name,description],index)=>{
    const b=document.createElement('button'); b.type='button';b.className='block-menu-item'+(id==='delete'?' danger':'');b.setAttribute('role','option');b.setAttribute('aria-selected',String(index===active.index));
    const title=document.createElement('span'); title.textContent=name;
    const detail=document.createElement('small');detail.textContent=description;
    const key=document.createElement('kbd');key.textContent=id==='delete'?deleteShortcut:id;
    b.append(paletteIcon(icons[id], 'block-menu-icon'),title,detail,key);
    b.addEventListener('mousedown',e=>e.preventDefault()); b.addEventListener('click',()=>choose(id)); menu.append(b);
  });
  // Rebuilding the options can reset scrollTop. Keep the menu in place, then
  // scroll only this menu enough to expose the keyboard-selected option.
  menu.scrollTop=previousScrollTop;
}
function revealSelection() {
  const selected=menu.querySelector('[aria-selected="true"]');
  if(selected) {
    const bounds=menu.getBoundingClientRect(), item=selected.getBoundingClientRect();
    const top=bounds.top+menu.clientTop, bottom=top+menu.clientHeight;
    if(item.top<top)menu.scrollTop-=top-item.top;
    else if(item.bottom>bottom)menu.scrollTop+=item.bottom-bottom;
  }
}
function schedulePosition() {
  if(!active || positioningScheduled) return;
  positioningScheduled=true;
  queueMicrotask(()=>{
    positioningScheduled=false;
    if(active) position();
  });
}
function position() {
  const editor=view(), coords=editor.coordsAtPos(active.anchor);
  const parent=menu.offsetParent.getBoundingClientRect();
  if(!coords || coords.bottom<=parent.top || coords.top>=parent.bottom) { closeBlockMenu(); return; }
  const margin=8, gap=4;
  const below=Math.max(0,parent.bottom-margin-coords.bottom-gap);
  const above=Math.max(0,coords.top-gap-parent.top-margin);
  const scrollTop=menu.scrollTop;
  menu.style.maxHeight='';
  const height=menu.offsetHeight;
  const placeBelow=height<=below || (height>above && below>=above);
  const available=placeBelow ? below : above;
  if(height>available) menu.style.maxHeight=`${available}px`;
  const left=Math.max(margin,Math.min(coords.left-parent.left,parent.width-menu.offsetWidth-margin));
  const top=placeBelow ? coords.bottom-parent.top+gap : coords.top-parent.top-gap-menu.offsetHeight;
  menu.style.left=`${left}px`;menu.style.top=`${top}px`;
  menu.style.visibility='';
  menu.scrollTop=scrollTop;
  revealSelection();
}
export function openBlockMenu({from, scope=null, trigger=false, preserveSelection=false, prefix='', anchor=from}) {
  const editor=view(); if(!editor || editor.state.selection.ranges.length>1)return;
  active={from,anchor,scope,trigger,preserveSelection,prefix,index:0,choices:[]};
  menu.style.visibility='hidden'; menu.hidden=false; render();
  setCompletionInput('block',trigger);
}
function blockInsertionPoint(state) {
  if (state.selection.ranges.length > 1) return null;
  const { doc, selection } = state, line = doc.lineAt(selection.main.head);
  const scopes = scopesOf(doc);
  if (scopes.some(scope => scope.global && scope.mode === 'code')) return null;
  // A fence's delimiter lines are outside scopeAt(), but still belong to the
  // block for insertion so its opening line never gains a nested block.
  const scope = enclosingBlock(doc, line.number);
  if (scope && !scope.closed) return null;
  if (!scope && !line.text.trim()) return { from: line.from };
  const end = scope ? doc.line(scope.end) : line;
  return end.to === doc.length ? { from: end.to, prefix: '\n' } : { from: end.to + 1 };
}
export function canInsertBlock(editor) { return !!blockInsertionPoint(editor.state); }
export function openInsertBlockMenu(editor) {
  const insertion = blockInsertionPoint(editor.state);
  if (!insertion) return false;
  openBlockMenu({ ...insertion, anchor: editor.state.selection.main.head });
  return true;
}
export function currentBlockScope(state) {
  if (state.selection.ranges.length > 1) return null;
  const selection=state.selection.main;
  const first=scopeAt(state.doc,state.doc.lineAt(selection.from).number);
  const last=scopeAt(state.doc,state.doc.lineAt(selection.to).number);
  if(!first || first.kind!=='block' || !first.closed || !last || first.start!==last.start || first.end!==last.end)return null;
  return first;
}
// Insert a separate editable line without joining either structural marker to text.
export function planAdjacentBlockLine(state, above) {
  const scope=currentBlockScope(state);
  if(!scope)return null;
  const doc=state.doc;
  if(above) {
    const pos=doc.line(scope.start).from;
    return {changes:{from:pos,insert:'\n'},selection:{anchor:pos},scrollIntoView:true,userEvent:'input.block.open'};
  }
  const end=doc.line(scope.end);
  const pos=end.to===doc.length ? end.to : end.to+1;
  return {changes:{from:pos,insert:'\n'},selection:{anchor:end.to===doc.length ? pos+1 : pos},scrollIntoView:true,userEvent:'input.block.open'};
}
// Open a logical text line without changing or splitting a feature block or Markdown fence.
export function planAdjacentTextLine(state, above) {
  if (state.selection.ranges.length > 1) return null;
  const doc=state.doc, selection=state.selection.main;
  const start=doc.lineAt(selection.from).number, end=doc.lineAt(selection.to).number;
  if(scopesOf(doc).some(scope=>!scope.global && start<=scope.end && end>=scope.start))return null;
  const line=doc.lineAt(selection.head), pos=above ? line.from : line.to;
  return {changes:{from:pos,insert:'\n'},selection:{anchor:above ? pos : pos+1},scrollIntoView:true,userEvent:'input.block.open'};
}
export function openCurrentBlockMenu(editor) {
  const scope=currentBlockScope(editor.state);
  if(!scope)return false;
  openBlockMenu({from:editor.state.selection.main.head,scope,preserveSelection:true});
  return true;
}
export function updateBlockMenu() {
  if(!active?.trigger)return;
  const editor=view(), pos=editor.state.selection.main.head;
  if(pos<active.from+1 || editor.state.doc.lineAt(pos).number!==editor.state.doc.lineAt(active.from).number) return closeBlockMenu();
  const query=editor.state.sliceDoc(active.from,pos);
  // Keep unmatched punctuation in the query. Whitespace and // end it.
  if(!/^\/[^\s/]*$/u.test(query)) return closeBlockMenu();
  render(query.slice(1));
}
function choose(mode) {
  const editor=view(), doc=editor.state.doc, current=active;
  if(!current)return;
  let changes=[], anchor;
  const triggerTo=current.trigger ? editor.state.selection.main.head : current.from;
  if(current.scope) {
    const scope=current.scope, start=doc.line(scope.start), end=scope.end<=doc.lines ? doc.line(scope.end) : null;
    if(scope.kind!=='block' || !end) {closeBlockMenu();return;}
    if(mode==='delete') {
      changes.push({from:start.from,to:end.to<doc.length?end.to+1:end.to});
      anchor=start.from;
    } else if(mode==='text') {
      if (scope.last === scope.start) changes.push({from:start.from,to:end.to});
      else changes.push({from:start.from,to:start.to+1},{from:end.from-1,to:end.to});
      if(current.trigger) changes.push({from:current.from,to:triggerTo});
      anchor=start.from;
    } else {
      changes.push({from:start.from,to:start.to,insert:`${markerPrefix} ${mode}`});
      if(current.trigger) changes.push({from:current.from,to:triggerTo});
      anchor=doc.line(scope.start+1).from;
    }
  } else {
    const header=`${current.prefix}${markerPrefix} ${mode}\n`;
    changes.push({from:current.from,to:triggerTo,insert:`${header}\n:::end\n`});anchor=current.from+header.length;
  }
  closeBlockMenu();
  const changeSet=editor.state.changes(changes);
  // Map the previous position after a conversion; insertions use their explicit new offset.
  const selection=current.preserveSelection ? editor.state.selection.map(changeSet) : current.scope ? changeSet.mapPos(anchor,1) : anchor;
  editor.dispatch({changes:changeSet,selection:current.preserveSelection ? selection : {anchor:selection},userEvent:'input.block'});editor.focus();
}
export function blockDeletion(state, scope) {
  if(!scope || scope.kind!=='block' || !scope.closed)return null;
  const current=scopesOf(state.doc).find(item=>item.kind==='block' && item.start===scope.start && item.end===scope.end && item.closed);
  if(!current)return null;
  const start=state.doc.line(current.start), end=state.doc.line(current.end);
  return {from:start.from,to:end.to<state.doc.length ? end.to+1 : end.to};
}
export function deleteCurrentBlock(editor) {
  if (editor.state.selection.ranges.length > 1) return false;
  const state=editor.state, selection=state.selection.main;
  let scope=active?.scope;
  if(!scope) {
    const first=scopeAt(state.doc,state.doc.lineAt(selection.from).number);
    const last=scopeAt(state.doc,state.doc.lineAt(selection.to).number);
    if(!first || !last || first.start!==last.start || first.end!==last.end)return false;
    scope=first;
  }
  const changes=blockDeletion(state,scope);
  if(!changes)return false;
  closeBlockMenu();
  editor.dispatch({changes,selection:{anchor:changes.from},userEvent:'input.block.delete'});
  editor.focus();
  return true;
}
export function handleBlockMenuKey(event) {
  if(!active)return false;
  if(event.key==='Escape') { closeBlockMenu();return true; }
  if(event.key==='ArrowDown'||event.key==='ArrowUp') { if(active.choices.length) active.index=(active.index+(event.key==='ArrowDown'?1:-1)+active.choices.length)%active.choices.length; render(active.trigger ? view().state.sliceDoc(active.from+1,view().state.selection.main.head) : '');return true; }
  if(event.key==='Enter') {
    if(!active.choices.length) { closeBlockMenu(); return false; }
    choose(active.choices[active.index][0]); return true;
  }
  return false;
}
// Slash converts a feature block or inserts a new one in a mixed note.
function allowsSlashMenu(scope) {
  if (!scope) return true;
  if (scope.global) return scope.mode !== 'code';
  return scope.closed && scope.kind === 'block' && scope.mode !== 'code';
}
export function trySlash(event, editor) {
  if (editor.state.selection.ranges.length > 1) return false;
  if(event.key!=='/' || event.metaKey || event.ctrlKey || event.altKey || event.shiftKey || !editor.state.selection.main.empty)return false;
  const pos=editor.state.selection.main.head,line=editor.state.doc.lineAt(pos),scope=enclosingBlock(editor.state.doc,line.number) ?? scopeAt(editor.state.doc,line.number);
  if(line.text.trim() || !allowsSlashMenu(scope))return false;
  editor.dispatch({changes:{from:pos,insert:'/'},selection:{anchor:pos+1},userEvent:'input.type'});
  openBlockMenu({from:pos,scope:scope?.kind==='block'?scope:null,trigger:true});return true;
}

// IMEs and WebKit may commit a slash as text without a usable keydown event.
export function openMenuAfterInput(update) {
  if (update.startState.selection.ranges.length > 1 || update.state.selection.ranges.length > 1) return;
  if(active || !update.docChanged || !update.transactions.some(t=>t.isUserEvent('input.type'))) return;
  const v=update.view, sel=update.state.selection.main;
  if(!sel.empty || sel.head===0) return;
  const line=update.state.doc.lineAt(sel.head), oldLine=update.startState.doc.lineAt(Math.min(update.startState.selection.main.head,update.startState.doc.length));
  if(line.text.trim() !== '/' || oldLine.text.trim() || update.state.sliceDoc(sel.head-1,sel.head)!=='/')return;
  const scope=enclosingBlock(update.state.doc,line.number) ?? scopeAt(update.state.doc,line.number);
  if(!allowsSlashMenu(scope))return;
  const from=sel.head-1;
  queueMicrotask(()=>{
    if (v.state.selection.ranges.length > 1) return;
    if(active || view()!==v || v.state.doc.lineAt(Math.min(from,v.state.doc.length)).text.trim()!=='/' || v.state.selection.main.head!==from+1)return;
    openBlockMenu({from,scope:scope?.kind==='block'?scope:null,trigger:true});
  });
}
