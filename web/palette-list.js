// Small lists keep their natural row heights. For large note libraries reserve
// space above and below a fixed-height window. Keep the selected option mounted
// even when scrolled away so aria-activedescendant always points at a real row.
export function paletteList(list, rowHeight, makeRow) {
  const batch = 32;
  let count = 0, active = 0, start = 0, end = 0;
  const virtual = () => rowHeight && count > 2 * batch;

  function draw(first) {
    const fragment = document.createDocumentFragment();
    const gap = rows => {
      if (rows <= 0) return;
      const spacer = document.createElement('div');
      spacer.setAttribute('aria-hidden', 'true');
      spacer.style.height = rows * rowHeight + 'px';
      fragment.append(spacer);
    };
    const append = position => {
      const row = makeRow(position);
      if (virtual()) {
        row.style.height = rowHeight + 'px';
        row.setAttribute('aria-setsize', count);
        row.setAttribute('aria-posinset', position + 1);
      }
      fragment.append(row);
    };
    start = virtual() ? Math.max(0, Math.min(first, count - batch)) : 0;
    end = virtual() ? start + batch : count;
    if (active < start) {
      gap(active);
      append(active);
      gap(start - active - 1);
    } else gap(start);
    for (let i = start; i < end; i++) append(i);
    if (active >= end && active < count) {
      gap(active - end);
      append(active);
      gap(count - active - 1);
    } else gap(count - end);
    list.replaceChildren(fragment);
  }

  list.addEventListener('scroll', () => {
    if (!virtual()) return;
    const top = Math.floor(list.scrollTop / rowHeight);
    const bottom = Math.ceil((list.scrollTop + list.clientHeight) / rowHeight);
    if ((start && top < start + 4) || (end < count && bottom > end - 4)) draw(top - 8);
  });

  return {
    reset(length, index) {
      count = length;
      active = index;
      draw(index - batch / 2);
    },
    select(index) {
      active = index;
      if (virtual() && (index < start || index >= end)) draw(index - batch / 2);
    }
  };
}
