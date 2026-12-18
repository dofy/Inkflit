/**
{
  "api": 1,
  "name": "CSV to JSON",
  "description": "Use the first row as keys and keep cells as strings",
  "author": "Inkflit",
  "icon": "table-2",
  "tags": "comma table convert"
}
**/
const csv = require('@boop/inkflit/csv');

function main(state) {
  state.text = csv.toJSON(state.text);
}
