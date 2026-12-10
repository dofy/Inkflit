import { parser as jsonParser } from '@lezer/json';
import { highlightTree, tagHighlighter, tags } from '@lezer/highlight';
import { environmentValueForCopy } from './environment.js';

const jsonColors = tagHighlighter([
  { tag: tags.propertyName, class: 'property' }, { tag: tags.string, class: 'string' },
  { tag: tags.number, class: 'number' }, { tag: [tags.bool, tags.null], class: 'literal' },
  { tag: tags.punctuation, class: 'punctuation' }
]);

function jsonValue(value, emit) {
  let end = 0;
  highlightTree(jsonParser.parse(value), jsonColors, (from, to, kind) => {
    emit(null, value.slice(end, from));
    emit(kind, value.slice(from, to));
    end = to;
  });
  emit(null, value.slice(end));
}

// All splitters capture their delimiter so original spelling and offsets survive.
function separated(value, delimiter, item, emit) {
  value.split(delimiter).forEach((part, index) => {
    if (index % 2) emit('punctuation', part);
    else if (part) item(part);
  });
}

function pair(value, delimiter, left, right, emit) {
  const index = value.indexOf(delimiter);
  if (index < 0) { emit(left, value); return; }
  emit(left, value.slice(0, index));
  emit('punctuation', delimiter);
  emit(right, value.slice(index + 1));
}

function hostPort(value, emit) {
  // A bracketed IPv6 address can only have a port after its closing bracket.
  const port = /:(\d*)$/.exec(value);
  if (port) {
    emit('host', value.slice(0, port.index));
    emit('punctuation', ':');
    emit('port', port[1]);
  } else emit('host', value);
}

const reference = /\\[\s\S]|\$(?:[A-Za-z_]\w*|\{[A-Za-z_]\w*(?::?[-+?=][^{}]*)?\})/g;
const hierarchicalURL = /^((?:jdbc:)?[a-z][a-z\d+.\-]*)(:\/\/)([^/?#\s]*)(\/[^?#\s]*)?(?:\?([^#\s]*))?(?:#(\S*))?$/i;

// References can contain separators in their defaults. Find boundaries in a
// same-width placeholder and emit the corresponding slices of the original.
function maskReferences(value) {
  return value.replace(reference, part => part[0] === '$' ? '0'.repeat(part.length) : part);
}
function sourceEmitter(value, write) {
  let offset = 0;
  return (kind, part) => {
    write(kind, value.slice(offset, offset + part.length));
    offset += part.length;
  };
}

function urlValue(value, write) {
  const match = hierarchicalURL.exec(maskReferences(value));
  if (!match) return false;
  const emit = sourceEmitter(value, write);
  const [, scheme, separator, authority, path, query, fragment] = match;
  emit('scheme', scheme);
  emit('punctuation', separator);
  const at = authority.lastIndexOf('@');
  if (at >= 0) {
    pair(authority.slice(0, at), ':', 'username', 'password', emit);
    emit('punctuation', '@');
  }
  separated(authority.slice(at + 1), /(,)/, host => hostPort(host, emit), emit);
  if (path) separated(path, /(\/)/, part => emit('path', part), emit);
  if (query !== undefined) {
    emit('punctuation', '?');
    separated(query, /(&)/, param => pair(param, '=', 'property', 'string', emit), emit);
  }
  if (fragment !== undefined) {
    emit('punctuation', '#');
    emit('fragment', fragment);
  }
  return true;
}

// Preserve combining marks and joined emoji when inspecting opaque credentials.
const credentialRuns = /([\p{Lu}\p{Lt}][\p{Lu}\p{Lt}\p{M}]*)|(\p{Ll}[\p{Ll}\p{M}]*)|(\p{Nd}[\p{Nd}\p{M}]*)|([\p{P}\p{S}][\p{P}\p{S}\p{M}\u200d]*)|[\s\S]/gu;
function credential(value, emit) {
  for (const [part, upper, lower, digit, symbol] of value.matchAll(credentialRuns)) {
    emit(upper ? 'upper' : lower ? 'lower' : digit ? 'digit' : symbol ? 'symbol' : null, part);
  }
}

const ipv4 = /^(?:\d{1,3}\.){3}\d{1,3}$/;
function ipVersion(host) {
  if (ipv4.test(host) && host.split('.').every(octet => Number(octet) <= 255)) return 4;
  if (host.includes(':') && /^[a-f\d:.]+$/i.test(host)) {
    try { new URL('http://[' + host + ']'); return 6; } catch { /* Not an IPv6 literal. */ }
  }
  return 0;
}

const hostName = /^(?:\*?\.)?(?:[\w-]+\.)+[a-z][\w-]*\.?$/i;
const credentialKey = /(?:^|[_.-])(?:key|apikey|token|secret|password|passwd|pwd|credential|credentials)(?:$|[_.-])/i;
const jsonStart = /^[\[{]/;
const pathKey = /(?:^|[_.-])(?:path|dir|file|directory|home)$/i;
const listKey = /(?:^|[_.-])(?:list|hosts|origins|urls|servers|brokers|ips|ports|plugins|scopes|features|tags|no_proxy|allowlist)$/i;
const number = /^[+-]?(?:(?:\d+(?:\.\d*)?|\.\d+)(?:e[+-]?\d+)?|0x[a-f\d]+|0o[0-7]+|0b[01]+)$/i;
const quantity = /^([+-]?(?:\d+(?:\.\d+)?|\.\d+))(\s*)(ns|µs|us|ms|s|min|m|h|d|w|[kmgtpe]i?b|b|%)$/i;

function networkValue(value, emit) {
  if (/^(?:\[[a-f\d:.]+\]|[\w.-]+):\d+$/i.test(value)) { hostPort(value, emit); return true; }
  if (value.startsWith('[') && value.endsWith(']') && ipVersion(value.slice(1, -1)) === 6) {
    emit('host', value);
    return true;
  }
  const [ip, prefix] = value.split('/', 2);
  const version = ipVersion(ip);
  if (version && prefix === undefined) { emit('host', ip); return true; }
  if (version && /^\d{1,3}$/.test(prefix) && Number(prefix) <= (version === 4 ? 32 : 128) && value === ip + '/' + prefix) {
    pair(value, '/', 'host', 'number', emit);
    return true;
  }
  return false;
}

function scalar(value, key, emit) {
  if (value.includes('://') && urlValue(value, emit)) return;
  if (networkValue(value, emit)) return;
  if (value.startsWith('$') && value.match(reference)?.[0] === value) return emit('string', value);
  if (jsonStart.test(value)) return jsonValue(value, emit);
  if (/^(?:true|false|yes|no|on|off|null)$/i.test(value)) return emit('literal', value);
  if (number.test(value)) return emit('number', value);
  const measure = quantity.exec(value);
  if (measure) {
    emit('number', measure[1]);
    emit(null, measure[2]);
    return emit('unit', measure[3]);
  }
  if (/^\d{4}-\d{2}-\d{2}(?:[T ]\d{2}:\d{2}(?::\d{2}(?:\.\d+)?)?(?:Z|[+-]\d{2}:?\d{2})?)?$/i.test(value)) return emit('date', value);
  if (/^v?\d+\.\d+\.\d+(?:-[\w.-]+)?(?:\+[\w.-]+)?$/i.test(value)) return emit('version', value);
  if (/^[a-f\d]{8}(?:-[a-f\d]{4}){3}-[a-f\d]{12}$/i.test(value)) return emit('identifier', value);
  if (/^[^\s@]+@[\w-]+(?:\.[\w-]+)+$/.test(value)) return pair(value, '@', 'username', 'host', emit);
  if (/^(?:\.{0,2}\/|~\/|[a-z]:[\\/]|\\\\)/i.test(value) || /^(?:\$\w+|\$\{[^{}]+\})\//.test(value) || pathKey.test(key)) {
    return filePath(value, false, emit);
  }
  if (credentialKey.test(key) || /^(?:eyJ[\w-]+\.eyJ[\w-]+\.[\w-]+|[a-f\d]{32,}|[\w+/]{20,}={1,2})$/i.test(value)) {
    return credential(value, emit);
  }
  if (hostName.test(value) || value === 'localhost' || /(?:^|[_.-])host$/i.test(key) && /^[\w-]+$/.test(value)) return emit('host', value);
  emit('string', value);
}

function filePath(value, searchList, write) {
  const windows = /^(?:[a-z]:[\\/]|\\\\)/i.test(value);
  const delimiter = searchList ? (windows ? /([\\/;])/ : /([/:])/) : /([\\/])/;
  const emit = sourceEmitter(value, write);
  separated(maskReferences(value), delimiter, part => emit('path', part), emit);
}

function valueBody(value, key, emit) {
  if (/^(?:path|classpath|pythonpath|gopath|manpath|node_path|(?:dy)?ld_library_path)$/i.test(key) &&
      !jsonStart.test(value) && !value.includes('://')) return filePath(value, true, emit);
  // An unescaped comma is legal in a URL path, query and a replica-set authority.
  if (listKey.test(key) && value.includes(',') && !jsonStart.test(value)) {
    const delimiter = /^[a-z][\w+.\-]*:\/\//i.test(value) ? /(,\s*)(?=[a-z][\w+.\-]*:\/\/)/i : /(,\s*)/;
    return separated(value, delimiter, item => scalar(item, '', emit), emit);
  }
  scalar(value, key, emit);
}

const interpolated = new Set(['string', 'host', 'port', 'username', 'password', 'path', 'property', 'fragment']);

// Produce UTF-16 document offsets without decoding, normalizing or expanding the value.
export function environmentValueTokens(key, value) {
  const tokens = [];
  let offset = 0;
  function mark(kind, text) {
    if (kind && text.length) tokens.push({ from: offset, to: offset + text.length, kind });
    offset += text.length;
  }

  const trimmed = value.trim();
  if (!trimmed) return tokens;
  offset = value.length - value.trimStart().length;
  const body = environmentValueForCopy(trimmed);
  const quote = body === trimmed ? '' : trimmed[0];
  if (quote) mark('punctuation', quote);
  const expand = quote !== "'" && !jsonStart.test(body);
  valueBody(body, key, (kind, text) => {
    if (!expand || !interpolated.has(kind) || !text.includes('$')) return mark(kind, text);
    let end = 0;
    for (const match of text.matchAll(reference)) {
      if (match[0][0] !== '$') continue;
      mark(kind, text.slice(end, match.index));
      mark('reference', match[0]);
      end = match.index + match[0].length;
    }
    mark(kind, text.slice(end));
  });
  if (quote) mark('punctuation', quote);
  return tokens;
}
