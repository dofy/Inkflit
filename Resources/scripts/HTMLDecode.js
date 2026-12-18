/**
{
  "api": 1,
  "name": "HTML Decode",
  "description": "Decode named and numeric HTML entities",
  "author": "Inkflit",
  "icon": "code-xml",
  "tags": "entities unescape"
}
**/
const he = require('@boop/he');

function main(state) {
  try {
    state.text = he.decode(state.text, { strict: true });
  } catch {
    throw Error('Invalid HTML entity. Check the name, number and semicolon.');
  }
}
