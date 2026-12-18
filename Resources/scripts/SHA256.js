/**
{
  "api": 1,
  "name": "SHA-256 Checksum",
  "description": "Compute the SHA-256 digest of UTF-8 text",
  "author": "Inkflit",
  "icon": "fingerprint-pattern",
  "tags": "SHA256 hash digest hex"
}
**/
const Hashes = require('@boop/hashes');

function main(state) {
  state.text = new Hashes.SHA256().hex(state.text);
}
