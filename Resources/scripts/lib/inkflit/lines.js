// A final line ending terminates the last line; it is not another blank row.
function lines(text) {
  if (!text) return { rows: [], endings: [] };
  const rows = text.split(/\r\n?|\n/);
  const endings = text.match(/\r\n?|\n/g) || [];
  if (rows[rows.length - 1] === '') rows.pop();
  return { rows, endings };
}

function transform(text, reorder) {
  const { rows, endings } = lines(text);
  const terminated = rows.length === endings.length;
  const result = reorder(rows);
  return result.map((row, i) => {
    if (i + 1 < result.length) return row + endings[i];
    return terminated ? row + endings[endings.length - 1] : row;
  }).join('');
}

module.exports = { lines, transform };
