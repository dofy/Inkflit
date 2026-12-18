/**
{
  "api": 1,
  "name": "Remove Duplicate Lines",
  "description": "Keep the first occurrence of each exact line",
  "author": "Inkflit",
  "icon": "funnel",
  "tags": "unique deduplicate distinct"
}
**/
const lines = require('@boop/inkflit/lines');

function main(state) {
  state.text = lines.transform(state.text, rows => [...new Set(rows)]);
}
