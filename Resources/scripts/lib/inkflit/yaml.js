const yaml = require('@boop/js-yaml');
const json = require('@boop/inkflit/json');

// Keep dates and leading-zero identifiers as strings. In particular, avoid
// YAML 1.1 sexagesimal and octal coercions. Never resolve JavaScript tags.
const schema = new yaml.Schema({
  include: [yaml.FAILSAFE_SCHEMA],
  implicit: [
    ...yaml.JSON_SCHEMA.compiledImplicit.filter(type => /:(bool|null)$/.test(type.tag)),
    new yaml.Type('tag:yaml.org,2002:int', {
      kind: 'scalar', resolve: value => /^[-+]?(?:0|[1-9]\d*)$/.test(value),
      construct: json.number,
    }),
    new yaml.Type('tag:yaml.org,2002:float', {
      kind: 'scalar',
      resolve: value => /^[-+]?(?:(?:0|[1-9]\d*)(?:\.\d*)?|\.\d+)(?:e[-+]?\d+)?$|^[-+]?\.(?:inf|nan)$/i.test(value),
      construct: json.number,
    }),
  ],
});

function load(text) {
  if (text.split(/\r\n?|\n/).every(line => !line.trim() || line.trimStart().startsWith('#'))) throw Error();
  let depth = 0;
  const value = yaml.safeLoad(text, {
    schema, stringKeysOnly: true,
    listener(event, state) {
      if (event === 'open') {
        if (++depth > 128) throw Error();
      } else {
        depth--;
        if (state.anchor !== null) throw Error();
      }
    },
  });
  if (value === undefined) throw Error();
  return value;
}

function toJSON(text) {
  try {
    return JSON.stringify(load(text), null, 2);
  } catch {
    throw Error('Expected one YAML document with unique string keys, safe numbers and no anchors or custom tags.');
  }
}

function fromJSON(text) {
  const value = json.parse(text);
  try {
    const result = yaml.safeDump(value, { lineWidth: -1, noRefs: true });
    if (JSON.stringify(load(result)) !== JSON.stringify(value)) throw Error();
    return result;
  } catch {
    throw Error('Cannot convert this JSON to YAML without losing data.');
  }
}

module.exports = { toJSON, fromJSON };
