/**
{
  "api": 1,
  "name": "MD5 Checksum",
  "description": "Compute the MD5 digest of UTF-8 text",
  "author": "Inkflit",
  "icon": "fingerprint-pattern",
  "tags": "MD5 hash digest hex"
}
**/
const Hashes = require('@boop/hashes');

function main(state) {
  state.text = new Hashes.MD5().hex(state.text);
}
