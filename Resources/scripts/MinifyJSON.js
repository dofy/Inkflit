/**
{
  "api": 1,
  "name": "Minify JSON",
  "description": "Remove whitespace outside JSON strings",
  "author": "Inkflit",
  "tags": "compact compress"
}
**/
const json = require('@boop/inkflit/json');

function main(state) {
  state.text = JSON.stringify(json.parse(state.text));
}
