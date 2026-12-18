import { paletteList } from './palette-list.js';

// Search, commands and attachments share one shell. Each instance keeps
// its own input, results and accessible IDs, with optional footer actions.
function mountPalette({ id, prompt, actions }) {
  const template = document.getElementById('palette-template');
  const panel = template.content.firstElementChild.cloneNode(true);
  const input = panel.querySelector('input');
  const list = panel.querySelector('.palette-results');
  const crumb = panel.querySelector('.palette-crumb');
  panel.id = id + '-panel';
  input.id = id + '-input';
  list.id = id + '-results';
  crumb.id = id + '-crumb';
  panel.querySelector('.palette-hint').id = id + '-hint';
  input.setAttribute('aria-controls', list.id);
  if (prompt) panel.querySelector('.palette-prompt').textContent = prompt;
  if (actions) panel.querySelector('.palette-keys').before(actions);
  template.before(panel);
  const triggers = document.querySelectorAll('header button[aria-controls="' + panel.id + '"]');
  function setOpen(open) {
    panel.hidden = !open;
    for (const trigger of triggers) trigger.setAttribute('aria-expanded', String(open));
  }
  return { panel, input, list, crumb, setOpen };
}

// An item with `children` opens a second level instead of being chosen;
// `rows(query, parent)` receives that item while the level is open. Escape,
// or Backspace in an empty field, returns to the first level with the same
// query and row still selected. A level opens on its row marked `current`.
export function createPalette(options) {
  const { id, rows, renderRow, empty, choose, closed, selectionChanged, selectOnHover } = options;
  const { panel, input, list, crumb, setOpen } = mountPalette(options);
  let items=[], index=0, parent=null, saved=null;
  const setParent=(item, query='', position=null)=>{
    parent=item;input.value=query;
    crumb.hidden=!parent;crumb.textContent=parent?.label ?? '';
    items=rows(query,parent);
    index=position ?? Math.max(0,items.findIndex(row=>row.current));
    draw(id === 'search' && !query.trim() ? 'center' : 'nearest');input.focus();
  };
  const enter=item=>{ saved={query:input.value,index};setParent(item); };
  const back=()=>{ const previous=saved;saved=null;setParent(null,previous?.query ?? '',previous?.index ?? 0); };
  const results = paletteList(list, options.rowHeight, position => {
    const item = items[position];
    const row=document.createElement('button');
    row.type='button';row.tabIndex=-1;row.id=`${id}-option-${position}`;row.className='palette-row';
    row.setAttribute('role','option');row.setAttribute('aria-selected',String(position===index));
    renderRow(row,item);
    row.addEventListener('mousedown',event=>event.preventDefault());
    // Only real pointer motion should take over from the keyboard. Scrolling
    // a selected row under a stationary pointer must not select another row.
    if (selectOnHover) row.addEventListener('pointermove', () => {
      if (position !== index && selectOnHover(item, items[index])) select(position, null);
    });
    row.addEventListener('click',()=>palette.choose(position));
    return row;
  });
  // Draw the current rows; rows are only computed again when the query or the data changes.
  const draw=(block='nearest')=>{
    index=Math.min(index,Math.max(0,items.length-1));
    results.reset(items.length, index);
    if(!items.length) {
      const message=document.createElement('div');message.className='palette-empty';message.textContent=empty(input.value,parent);
      list.append(message);input.removeAttribute('aria-activedescendant');
      selectionChanged?.(undefined, parent);
      return;
    }
    select(index, block);
  };
  // Move the selection without rebuilding the list (arrow keys).
  const select=(position, block='nearest')=>{
    list.querySelector('[aria-selected="true"]')?.setAttribute('aria-selected','false');
    index=position;
    results.select(index);
    const row=document.getElementById(`${id}-option-${index}`);
    row?.setAttribute('aria-selected','true');
    input.setAttribute('aria-activedescendant',`${id}-option-${index}`);
    if (block) row?.scrollIntoView({block});
    selectionChanged?.(items[index], parent);
  };
  const palette={
    get open() { return !panel.hidden; },
    get selectedId() { return items[index]?.id; },
    // Compute the rows again and draw them, after the query or the data changed.
    render({ reset = false, selectedId, preserve = true } = {}) {
      // The note can move during a background insertion. Numeric indexes are
      // meaningful only within a single result set.
      if (id === 'search' && preserve && !reset) selectedId ??= items[index]?.id;
      items=rows(input.value,parent);
      if (selectedId !== undefined) {
        const next = items.findIndex(row=>row.id === selectedId);
        if (next >= 0) index = next;
      }
      else if (reset) index=Math.max(0,items.findIndex(row=>row.current));
      draw();
    },
    show(query='') { setOpen(true);saved=null;setParent(null,query); },
    close() {
      if(panel.hidden)return;
      setOpen(false);
      if(id === 'search' || id === 'attachment' || id === 'script') {
        items=[];results.reset(0, 0);input.value='';
      }
      closed?.();
    },
    choose(position=index) {
      const item=items[position];if(!item)return;
      if(item.children) { enter(item);return; }
      palette.close();choose(item);
    },
    // Handles the palette's own keys; returns true when the key was used.
    handleKey(event) {
      if(event.metaKey || event.ctrlKey || event.altKey)return false;
      if(event.key==='Tab') {
        const stops = [input, ...panel.querySelectorAll('.palette-footer button:enabled')].filter(el=>!el.closest('[hidden]'));
        const current = stops.indexOf(document.activeElement);
        stops[(current + (event.shiftKey ? -1 : 1) + stops.length) % stops.length].focus();
        return true;
      }
      if(event.key==='Escape') { if(parent)back();else palette.close();return true; }
      if(event.key==='Backspace' && parent && !input.value) { back();return true; }
      if(event.key==='ArrowDown' || event.key==='ArrowUp') {
        if(items.length) select((index+(event.key==='ArrowDown'?1:-1)+items.length)%items.length);
        return true;
      }
      if(event.key==='Enter') {
        if (event.target !== input && event.target?.matches?.('button')) return false;
        if(!event.repeat)palette.choose();
        return true;
      }
      return false;
    }
  };
  input.addEventListener('input', () => {
    index = 0;
    palette.render({ preserve:false, reset: (id === 'search' || parent) && !input.value.trim() });
  });
  // A remounted editor or a password field can take focus programmatically.
  // Keep toolbar switches usable while the dialog owns keyboard input.
  document.addEventListener('focusin', event => {
    if (!panel.hidden && !panel.contains(event.target) && !event.target.closest('header')) input.focus();
  });
  panel.addEventListener('mousedown',event=>{if(event.target===panel)palette.close();});
  return palette;
}
