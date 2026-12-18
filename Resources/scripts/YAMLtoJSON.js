/**
{
  "api": 1,
  "name": "YAML to JSON",
  "description": "Convert one YAML document with string keys",
  "author": "Inkflit",
  "icon": "arrow-left-right",
  "tags": "yml convert"
}
**/
const yaml = require('@boop/inkflit/yaml');

function main(state) {
  state.text = yaml.toJSON(state.text);
}
