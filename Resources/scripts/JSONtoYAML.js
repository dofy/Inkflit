/**
{
  "api": 1,
  "name": "JSON to YAML",
  "description": "Convert JSON to YAML and check the round trip",
  "author": "Inkflit",
  "icon": "arrow-left-right",
  "tags": "yml convert"
}
**/
const yaml = require('@boop/inkflit/yaml');

function main(state) {
  state.text = yaml.fromJSON(state.text);
}
