import { syntaxTree } from '@codemirror/language';
import { Decoration, ViewPlugin } from '@codemirror/view';
import { scopeAt } from './features.js';
import { lineCommentMarker } from './code-languages.js';

export function isCodeAt(state, offset) {
  if (scopeAt(state.doc,state.doc.lineAt(offset).number)?.mode === 'code') return true;
  for (let node = syntaxTree(state).resolve(offset, 1); node; node = node.parent) {
    if (node.name === 'FencedCode' || node.name === 'CodeBlock') return true;
  }
  return false;
}
export function selectedLines(state, ranges = state.selection.ranges) {
  const numbers = new Set();
  for (const range of ranges) {
    const first = state.doc.lineAt(range.from).number;
    const last = state.doc.lineAt(range.to > range.from ? range.to - 1 : range.to).number;
    for (let number = first; number <= last; number++) numbers.add(number);
  }
  return [...numbers].sort((a,b) => a-b).map(number => state.doc.line(number));
}
export function commentChanges(state, {includeCode = false} = {}) {
  const lines = selectedLines(state).filter(line => includeCode
    ? !/^[\t ]*(?:`{3,}|~{3,})/.test(line.text)
    : !isCodeAt(state, line.from));
  if (!lines.length) return [];
  const uncomment = lines.every(line => !line.text.trim() || /^[\t ]*\/\//.test(line.text));
  return lines.filter(line => line.text.trim()).flatMap(line => {
    const prefix = /^[\t ]*/.exec(line.text)[0].length;
    const marker = line.from + prefix;
    if (uncomment) {
      const length = line.text.slice(prefix).startsWith('// ') ? 3 : 2;
      return [{from:marker, to:marker+length, insert:''}];
    }
    return /^[\t ]*\/\//.test(line.text) ? [] : [{from:marker, insert:'// '}];
  });
}
export function blockCodeCommentChanges(state) {
  const lines=selectedLines(state);
  const scopes=lines.map(line=>scopeAt(state.doc,line.number));
  const multi = state.selection.ranges.length > 1;
  if (!scopes.length || !scopes.every(scope => scope?.mode === 'code' &&
      (multi || ((scope.kind === 'block' || scope.global) && scope.start === scopes[0].start)))) return null;
  const nonempty = lines.flatMap((line, i) => line.text.trim() ? [{line, marker:lineCommentMarker(scopes[i].language)}] : []);
  const uncomment = nonempty.every(({line, marker}) => line.text.trimStart().startsWith(marker));
  return nonempty.map(({line, marker})=>{
    const indent=/^[\t ]*/.exec(line.text)[0].length, from=line.from+indent;
    if(!uncomment)return {from,insert:marker+' '};
    const after=line.text.slice(indent+marker.length);
    return {from,to:from+marker.length+(after.startsWith(' ')?1:0)};
  });
}
const commentLine = Decoration.line({class:'cm-note-comment'});
const noteCommentLine = Decoration.line({class:'cm-note-comment cm-note-comment-body'});
const noteCommentMarker = Decoration.mark({class:'cm-note-comment-marker'});
function decorations(view) {
  const result = [], doc = view.state.doc;
  for (const range of view.visibleRanges) {
    let line = doc.lineAt(range.from);
    while (line.from <= range.to) {
      const match=/^[\t ]*\/\//.exec(line.text);
      if (match && !isCodeAt(view.state, line.from)) {
        const inFeature=!!scopeAt(doc,line.number);
        result.push((inFeature ? commentLine : noteCommentLine).range(line.from));
        if(!inFeature) result.push(noteCommentMarker.range(line.from+match[0].length-2,line.from+match[0].length));
      }
      if (line.to >= doc.length) break;
      line = doc.lineAt(line.to+1);
    }
  }
  return Decoration.set(result, true);
}
export const noteComments = ViewPlugin.fromClass(class {
  constructor(view) { this.decorations = decorations(view); }
  update(update) {
    if (update.docChanged || update.viewportChanged || syntaxTree(update.startState) !== syntaxTree(update.state)) this.decorations = decorations(update.view);
  }
}, {decorations:value => value.decorations});
