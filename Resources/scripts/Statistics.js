/**
{
  "api": 1,
  "name": "Text Statistics",
  "description": "Show line, whitespace-delimited word and Unicode code point counts without editing",
  "author": "Inkflit",
  "icon": "chart-no-axes-column",
  "tags": "count lines words characters stats"
}
**/
const lines = require('@boop/inkflit/lines');

function main(state) {
  const text = state.text;
  let points = 0;
  for (const character of text) points++;
  const words = (text.match(/\S+/gu) || []).length;
  state.postInfo('Lines ' + lines.lines(text).rows.length + ' · Words (split on whitespace) ' + words + ' · Code points ' + points);
}
