/**
{
  "api": 1,
  "name": "Camel Case",
  "description": "Join words in camelCase",
  "author": "Inkflit",
  "icon": "case-sensitive",
  "tags": "camelCase naming"
}
**/
const words = require('@boop/lodash.boop');

function main(state) {
  state.text = words.words(state.text.normalize('NFC'))
    .map((word, index) => index ? words.capitalize(word) : word.toLowerCase()).join('');
}
