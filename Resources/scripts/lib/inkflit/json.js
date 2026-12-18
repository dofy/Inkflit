// Reject fields that JSON.parse / stringify would silently drop or round.
// Compare decimal significands and exponents, allowing 1.00 and 1e0.
function decimal(source) {
  const [mantissa, exponent = '0'] = source.toLowerCase().split('e');
  const [whole, fraction = ''] = mantissa.replace(/^[-+]/, '').split('.');
  const digits = (whole + fraction).replace(/^0+/, '');
  let end = digits.length;
  while (end && digits[end - 1] === '0') end--;
  return end ? digits.slice(0, end) + 'e' + (Number(exponent) - fraction.length + digits.length - end) : '0';
}

function number(source) {
  const value = Number(source);
  if (!Number.isFinite(value) || Object.is(value, -0) ||
      (Number.isInteger(value) && !Number.isSafeInteger(value)) ||
      decimal(source) !== decimal(String(value))) throw Error('Unsafe number');
  return value;
}

function parse(text) {
  try {
    const value = JSON.parse(text);
    // Grammar was checked above. Inspect the original tokens before using
    // the parsed object, even on JS engines without reviver source context.
    const stack = [];
    const tokens = /"(?:[^"\\]|\\.)*"(?:\s*:)?|[-\d][\d.eE+-]*|[{}\[\]]/g;
    for (const [token] of text.matchAll(tokens)) {
      if (token === '{' || token === '[') {
        if (stack.length >= 128) throw Error();
        stack.push(token === '{' ? new Set() : null);
      } else if (token === '}' || token === ']') {
        stack.pop();
      } else if (token.endsWith(':')) {
        const key = JSON.parse(token.slice(0, -1));
        const keys = stack[stack.length - 1];
        if (keys.has(key)) throw Error();
        keys.add(key);
      } else if (token[0] !== '"') {
        number(token);
      }
    }
    return value;
  } catch {
    throw Error('Expected valid JSON with unique keys, safe numbers and at most 128 levels.');
  }
}

function sorted(text) {
  // ownKeys preserves lexical order even for integer-like keys ("10", "2").
  return JSON.stringify(parse(text), (_, value) =>
    value && typeof value === 'object' && !Array.isArray(value)
      ? new Proxy(value, { ownKeys: object => Object.keys(object).sort() })
      : value, 2);
}

module.exports = { parse, number, sorted };
