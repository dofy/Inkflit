/**
{
  "api": 1,
  "name": "Title Case",
  "description": "Capitalize only the first letter of each word, preserving punctuation and spacing",
  "author": "Inkflit",
  "icon": "type",
  "tags": "start case capitalize naming"
}
**/
function main(state) {
  // Keep combining marks and internal apostrophes with their word.
  state.text = state.text.replace(/(\p{L})([\p{L}\p{M}\p{N}'’]*)/gu,
    (_, first, rest) => first.toUpperCase() + rest);
}
