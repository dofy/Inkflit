// Exercise the checked-in scripts (or the output of npm run build) with the
// actual JS state factory and CommonJS wrapper from the Swift runner. Only for
// trusted repository fixtures. Node's vm is not a production security boundary.
import { readFileSync, readdirSync } from 'node:fs';
import vm from 'node:vm';
import assert from 'node:assert/strict';

const read = path => readFileSync(new URL('../' + path, import.meta.url), 'utf8');
const runner = read('Sources/ScriptRunner.swift');
const factory = runner.split('private static let stateFactory = """')[1].split('"""')[0];
const wrapper = runner.split('let wrapper = self.context.evaluateScript("""')[1].split('"""')[0];
assert.ok(wrapper.includes('\\(module.code)'));

export const resources = process.argv.includes('--bundle') ? 'build/Inkflit.app/Contents/Resources' : 'Resources';
const root = resources + '/scripts/';
const modules = [];
export const entries = new Map();
function discover(dir) {
  for (const file of readdirSync(new URL('../' + root + dir, import.meta.url), { withFileTypes: true })) {
    const path = dir + file.name;
    if (file.isDirectory() && (dir || path === 'lib')) {
      discover(path + '/');
      continue;
    }
    if (!file.name.endsWith('.js') || file.name.startsWith('.')) continue;
    assert.ok(file.isFile());
    const code = read(root + path);
    const bytes = Buffer.byteLength(code);
    assert.ok(bytes <= 5 * 1024 * 1024);
    if (dir) {
      const key = '@boop/' + path.slice(4);
      const wrapped = wrapper.replace('\\(module.code)', () => code);
      modules.push(`[${JSON.stringify(key)}, [${bytes}, ${wrapped}]]`);
    } else {
      const metadata = JSON.parse(code.split('/**')[1].split('**/')[0]);
      entries.set(file.name.slice(0, -3), { code, metadata });
    }
  }
}
discover('');

// No host function or object enters the context. Build the fixed set of
// module factories inside it, with neither a filesystem nor Node's loader.
const bootstrap = new vm.Script(`
  delete globalThis.console;
  const checkModules = (() => {
    const files = new Map([${modules.join(',\n')}]);
    let bytes = 0, depth = 0, count = 0, failure;
    globalThis.require = function load(name) {
      const file = files.get(name.endsWith('.js') ? name : name + '.js');
      if (!file || !name.startsWith('@boop/')) failure = Error('Unknown module');
      if (failure) throw failure;
      if (++depth > 32 || ++count > 256 || (bytes += file[0]) > 5242880) {
        failure = Error('Module limit');
        throw failure;
      }
      try { return file[1](load); } finally { depth--; }
    };
    // A caught, failed import also poisons the Swift request.
    return entryBytes => {
      if (failure) throw failure;
      if (entryBytes + bytes > 5242880) throw Error('Source limit');
    };
  })();
`);

export function execute(code, text = '', ranges = []) {
  const sandbox = vm.createContext(Object.create(null), { codeGeneration: { strings: false, wasm: false } });
  const options = { timeout: 3000 };
  bootstrap.runInContext(sandbox, options);
  vm.runInContext(code, sandbox, options);
  const request = JSON.stringify({ text, ranges });
  const response = vm.runInContext(`(() => {
    const { text, ranges } = ${request};
    const infos = [], errors = [];
    const invoke = (${factory})((error, message) => {
      (error ? errors : infos).push(message);
      return true;
    }, 5242880);
    const selected = ranges.some(r => r.from !== r.to);
    const results = (selected ? ranges : [null]).map(range => {
      const selection = selected ? text.slice(range.from, range.to) : null;
      const result = invoke(main, text, selection, ranges[0]?.from ?? -1);
      if (typeof result !== 'string') throw Error('Invalid script result');
      return result;
    });
    checkModules(${Buffer.byteLength(code)});
    return JSON.stringify({ results, infos, errors });
  })()`, sandbox, options);
  return JSON.parse(response);
}

export function run(file, text, ranges) {
  return execute(entries.get(file).code, text, ranges);
}
