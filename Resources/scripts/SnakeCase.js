/**
{
  "api": 1,
  "name": "Snake Case",
  "description": "Join lowercase words with underscores",
  "author": "Inkflit",
  "icon": "case-sensitive",
  "tags": "snake_case naming"
}
**/
const words = require('@boop/lodash.boop');

function main(state) {
  state.text = words.words(state.text.normalize('NFC')).join('_').toLowerCase();
}
