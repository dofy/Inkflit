/**
{
  "api": 1,
  "name": "Reverse Lines",
  "description": "Reverse the order of lines",
  "author": "Inkflit",
  "icon": "arrow-up-down",
  "tags": "invert order"
}
**/
const lines = require('@boop/inkflit/lines');

function main(state) {
  state.text = lines.transform(state.text, rows => rows.reverse());
}
