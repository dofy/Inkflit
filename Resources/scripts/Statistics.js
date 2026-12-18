/**
{
  "api": 1,
  "name": "Text Statistics",
  "description": "Show line, word and Unicode code point counts without editing",
  "author": "Inkflit",
  "tags": "count lines words characters stats"
}
**/
const lines = require('@boop/inkflit/lines');

function main(state) {
  const text = state.text;
  let points = 0;
  for (const character of text) points++;
  const words = (text.match(/\S+/gu) || []).length;
  state.postInfo('Lines ' + lines.lines(text).rows.length + ' · Words ' + words + ' · Code points ' + points);
}
