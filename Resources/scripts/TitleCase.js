/**
{
  "api": 1,
  "name": "Title Case",
  "description": "Capitalize each word and join with spaces",
  "author": "Inkflit",
  "tags": "start case capitalize naming"
}
**/
const words = require('@boop/lodash.boop');

function main(state) {
  state.text = words.words(state.text.normalize('NFC')).map(words.capitalize).join(' ');
}
