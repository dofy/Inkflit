/**
{
  "api": 1,
  "name": "SHA-1 Checksum",
  "description": "Compute the SHA-1 digest of UTF-8 text",
  "author": "Inkflit",
  "icon": "fingerprint-pattern",
  "tags": "SHA1 hash digest hex"
}
**/
const Hashes = require('@boop/hashes');

function main(state) {
  state.text = new Hashes.SHA1().hex(state.text);
}
