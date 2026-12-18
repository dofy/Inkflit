/**
{
  "api": 1,
  "name": "Format JSON",
  "description": "Indent JSON with two spaces",
  "author": "Inkflit",
  "icon": "braces",
  "tags": "pretty print beautify"
}
**/
const json = require('@boop/inkflit/json');

function main(state) {
  state.text = JSON.stringify(json.parse(state.text), null, 2);
}
