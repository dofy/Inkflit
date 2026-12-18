/**
{
  "api": 1,
  "name": "Kebab Case",
  "description": "Join lowercase words with hyphens",
  "author": "Inkflit",
  "icon": "case-sensitive",
  "tags": "kebab-case naming"
}
**/
const words = require('@boop/lodash.boop');

function main(state) {
  state.text = words.words(state.text.normalize('NFC')).join('-').toLowerCase();
}
