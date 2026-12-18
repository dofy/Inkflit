/**
{
  "api": 1,
  "name": "HTML Encode",
  "description": "Escape HTML symbols and non-ASCII text",
  "author": "Inkflit",
  "icon": "code-xml",
  "tags": "entities escape"
}
**/
const he = require('@boop/he');

function main(state) {
  try {
    state.text = he.encode(state.text, { useNamedReferences: true, strict: true });
  } catch {
    throw Error('Text contains characters that HTML cannot represent.');
  }
}
