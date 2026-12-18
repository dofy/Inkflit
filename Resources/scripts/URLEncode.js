/**
{
  "api": 1,
  "name": "URL Encode",
  "description": "Percent-encode a URL component",
  "author": "Inkflit",
  "icon": "link",
  "tags": "uri percent escape"
}
**/
function main(state) {
  state.text = encodeURIComponent(state.text);
}
