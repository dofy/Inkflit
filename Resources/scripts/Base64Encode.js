/**
{
  "api": 1,
  "name": "Base64 Encode",
  "description": "Encode UTF-8 text as Base64",
  "author": "Inkflit",
  "icon": "binary",
  "tags": "b64 utf8"
}
**/
const codec = require('@boop/base64');

function main(state) {
  state.text = codec.encode(state.text);
}
