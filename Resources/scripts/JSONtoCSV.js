/**
{
  "api": 1,
  "name": "JSON to CSV",
  "description": "Convert flat objects with matching keys to CSV",
  "author": "Inkflit",
  "icon": "table-2",
  "tags": "comma table convert"
}
**/
const csv = require('@boop/inkflit/csv');

function main(state) {
  state.text = csv.fromJSON(state.text);
}
