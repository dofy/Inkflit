/**
{
  "api": 1,
  "name": "JWT Decode (Unverified)",
  "description": "Show header and payload without verifying the signature",
  "author": "Inkflit",
  "icon": "key-round",
  "tags": "token base64url claims jwt decode"
}
**/
const { decode } = require('@boop/inkflit/base64');
const base64 = require('@boop/base64');
const json = require('@boop/inkflit/json');

function main(state) {
  try {
    const parts = state.text.trim().split('.');
    if (parts.length !== 3) throw Error();
    const header = json.parse(decode(parts[0], true));
    const payload = json.parse(decode(parts[1], true));
    if (![header, payload].every(value => value && typeof value === 'object' && !Array.isArray(value)) ||
        typeof header.alg !== 'string' || !header.alg.trim() || header.b64 === false) throw Error();
    const signature = parts[2];
    const bytes = base64.atob(signature.replace(/-/g, '+').replace(/_/g, '/'));
    const canonical = base64.btoa(bytes).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
    if (signature !== canonical || (header.alg === 'none') !== !signature) throw Error();
    state.text = JSON.stringify({ verification: 'Signature not verified', header, payload }, null, 2);
    state.postInfo('JWT decoded only. Signature not verified.');
  } catch {
    throw Error('Expected a three-part JWT with Base64url data and JSON objects. Signature not verified.');
  }
}
