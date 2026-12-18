const Papa = require('@boop/papaparse.js');
const json = require('@boop/inkflit/json');

// Papa's fast path tolerates stray quotes, and newline guessing can use
// embedded newlines. Validate field boundaries before parsing as arrays.
function newline(text) {
  let ending;
  const field = /(?:"(?:[^"]|"")*"|[^",\r\n]*)(,|\r\n?|\n|$)/y;
  while (field.lastIndex < text.length) {
    const match = field.exec(text);
    if (!match) throw Error();
    const separator = match[1];
    if (separator && separator !== ',') {
      if (ending && separator !== ending) throw Error();
      ending = separator;
    }
  }
  return ending || '\n';
}

function toJSON(input) {
  try {
    const text = input.replace(/^\uFEFF/, '');
    const eol = newline(text);
    const { data, errors } = Papa.parse(text, { delimiter: ',', newline: eol });
    if (errors.length) throw Error();
    if (text.endsWith(eol)) data.pop();
    const [headers, ...rows] = data;
    if (!rows.length || headers.some(key => !key.trim()) || new Set(headers).size !== headers.length) throw Error();
    return JSON.stringify(rows.map(row => {
      if (row.length !== headers.length) throw Error();
      return Object.fromEntries(headers.map((key, i) => [key, row[i]]));
    }), null, 2);
  } catch {
    throw Error('Expected comma-separated CSV with unique nonempty headers, quoted escapes and equal-width data rows.');
  }
}

function fromJSON(text) {
  const rows = json.parse(text);
  try {
    if (!Array.isArray(rows) || !rows.length) throw Error();
    const fields = Object.keys(rows[0]);
    if (!fields.length || fields.some(key => !key.trim() || /^[\uFEFF]/.test(key))) throw Error();
    const data = rows.map(row => {
      if (!row || Array.isArray(row) || typeof row !== 'object' || Object.keys(row).length !== fields.length) throw Error();
      return fields.map(key => {
        if (!Object.hasOwn(row, key) || !['string', 'boolean', 'number'].includes(typeof row[key])) throw Error();
        return String(row[key]);
      });
    });
    const result = Papa.unparse([fields, ...data], { newline: '\n', quotes: fields.length === 1 });
    if (/[\uD800-\uDFFF]/u.test(result)) throw Error();
    return result;
  } catch {
    throw Error('Expected a nonempty JSON array of flat objects with matching keys. Use empty strings instead of null for CSV.');
  }
}

module.exports = { toJSON, fromJSON };
