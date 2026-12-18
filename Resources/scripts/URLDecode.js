/**
{
  "api": 1,
  "name": "URL Decode",
  "description": "Decode percent escapes and keep plus signs",
  "author": "Inkflit",
  "icon": "link",
  "tags": "uri percent unescape"
}
**/
function main(state) {
  try {
    state.text = decodeURIComponent(state.text);
  } catch {
    throw Error('Invalid percent escape or UTF-8 sequence in URL component.');
  }
}
