/**
{
  "api": 1,
  "name": "Sort JSON",
  "description": "Sort object keys recursively and keep array order",
  "author": "Inkflit",
  "icon": "arrow-down-a-z",
  "tags": "keys alphabetical"
}
**/
const json = require('@boop/inkflit/json');

function main(state) {
  state.text = json.sorted(state.text);
}
