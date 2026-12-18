/**
{
  "api": 1,
  "name": "Base64 Decode",
  "description": "Decode Base64 to UTF-8 text",
  "author": "Inkflit",
  "icon": "binary",
  "tags": "b64 utf8"
}
**/
const codec = require('@boop/inkflit/base64');

function main(state) {
  try {
    state.text = codec.decode(state.text);
  } catch {
    throw Error('Expected Base64 containing valid UTF-8 text.');
  }
}
