/**
{
  "api": 1,
  "name": "Sort Lines",
  "description": "Sort lines in ascending UTF-16 order",
  "author": "Inkflit",
  "icon": "arrow-down-a-z",
  "tags": "ascending alphabetical"
}
**/
const lines = require('@boop/inkflit/lines');

function main(state) {
  state.text = lines.transform(state.text, rows => rows.sort());
}
