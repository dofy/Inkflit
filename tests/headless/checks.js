// Numbers are the one-based NativeCodeEditingTest.swift source lines at
// 0a257089, independent of the current Swift and JS line numbers.
export const visited = new Set();

export function ok(value, message) {
  if (!value) throw new Error(message);
}

export function check(site, value, message) {
  ok(value, 'baseline ' + site + ' — ' + message);
  visited.add(site);
}

export async function step(site, label, body) {
  try {
    await body();
    visited.add(site);
  } catch (error) {
    throw new Error(label + ' (' + site + '): ' + error.message);
  }
}

export async function waitFor(predicate, message) {
  const deadline = performance.now() + 2500;
  while (!predicate()) {
    if (performance.now() >= deadline) throw new Error(message);
    await new Promise((resolve) => setTimeout(resolve, 12));
  }
}

export const el = (id) => document.getElementById(id);
export const snapshot = () => JSON.parse(window.exportNotesJSON());
export function load(bodies, selected = Object.keys(bodies)[0]) {
  const notes = Object.entries(bodies).map(([id, content]) => ({
    id,
    content,
    updated: '2026-01-01',
    created: '2026-01-01',
  }));
  const bytes = new TextEncoder().encode(JSON.stringify({ notes, selected }));
  ok(window.loadNotesBase64(btoa(String.fromCharCode(...bytes))), 'could not load fixture');
}

export function press(target, key, options = {}) {
  const event = { key, bubbles: true, cancelable: true, ...options };
  target.dispatchEvent(new KeyboardEvent('keydown', event));
  target.dispatchEvent(new KeyboardEvent('keyup', event));
}

export function filter(input, query) {
  input.value = query;
  input.dispatchEvent(new Event('input', { bubbles: true }));
}

export const view = () => document.querySelector('#editor .cm-content').cmTile.root.view;
