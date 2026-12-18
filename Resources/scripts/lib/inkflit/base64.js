const base64 = require('@boop/base64');

// The upstream decoder skips malformed bytes. Round-trip both the alphabet
// and the UTF-8 data, rejecting overlong encodings and isolated surrogates.
function decode(input, url = false) {
  const text = url ? input : input.replace(/[ \t\r\n]/g, '');
  if (url ? !/^[\w-]*$/.test(text) : !/^[A-Za-z0-9+/]*={0,2}$/.test(text)) throw Error();
  const value = base64.decode(text);
  const canonical = base64.encode(value, url);
  if (/[\uD800-\uDFFF]/u.test(value) ||
      (text !== canonical && text !== canonical.replace(/=+$/, ''))) throw Error();
  return value;
}

module.exports = { decode };
