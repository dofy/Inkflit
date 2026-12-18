import { load, ok, view } from './checks.js';

function sample(i) {
  return [
    '# Day ' + i, 'On the way to Kyoto', '## Itinerary',
    '[Train ticket.pdf](../attachments/trip/11111111-2222-3333-4444-555555555555.pdf)',
    ':::inkflit list', '- [x] Reserve seats', '- [ ] Check in', ':::end',
    ':::inkflit code js', 'function cost(tickets) {', '  return tickets * 1800;', '}', ':::end',
    ':::inkflit math', 'bus = 700 * 2', 'books = 3600', 'bus + books', ':::end',
    ':::inkflit env', 'CITY=Kyoto', ':::end',
    '### Notes', 'Remember to collect the receipt.', '',
  ].join('\n');
}

// Force a viewport measurement at each stop. Check that the target is
// materialized, the DOM stays bounded and the underlying note is unchanged.
// Wall-clock values are for paired comparisons on the same machine only.
export function largeNote() {
  window.setEditorTypography('', 14, { attachmentNames: true });
  const doc = Array.from({ length: 160 }, (_, i) => sample(i)).join('\n');
  load({ trip: doc });
  const editor = view(), scroller = editor.scrollDOM;
  editor.coordsAtPos(0);
  const stops = [];
  for (let i = 1; i <= 16; i++) stops.push(i / 16);
  for (let i = 15; i >= 0; i--) stops.push(i / 16);
  const times = [];
  let peak = 0;
  for (const fraction of stops) {
    const before = editor.viewport.from;
    const start = performance.now();
    scroller.scrollTop = fraction * (scroller.scrollHeight - scroller.clientHeight);
    editor.requestMeasure();
    editor.coordsAtPos(before);
    const bounds = scroller.getBoundingClientRect();
    const y = bounds.top + bounds.height / 2;
    const pos = editor.posAtCoords({ x: bounds.left + bounds.width / 2, y });
    times.push(performance.now() - start);
    ok(editor.viewport.from !== before && pos != null && pos >= editor.viewport.from &&
      pos <= editor.viewport.to, 'unrendered viewport at ' + fraction);
    peak = Math.max(peak, editor.contentDOM.querySelectorAll('.cm-line').length);
  }
  ok(peak < 200 && editor.viewport.from === 0 && editor.state.doc.toString() === doc, 'large note round trip');
  return { lines: editor.state.doc.lines, peak, times };
}
