import test from 'node:test';
import assert from 'node:assert/strict';
import { classHighlighter, highlightTree } from '@lezer/highlight';
import { codeLanguage } from '../web/code-languages.js';
test('JSON keys, strings, booleans and numbers have distinct semantic classes',async()=>{
  const support=await codeLanguage('json').load();
  const text='{"name":"Inkflit","active":true,"count":42}', found={};
  highlightTree(support.language.parser.parse(text),classHighlighter,(from,to,classes)=>{found[text.slice(from,to)]=classes;});
  assert.match(found['"name"'],/tok-propertyName/);assert.match(found['"Inkflit"'],/tok-string/);
  assert.match(found.true,/tok-bool/);assert.match(found['42'],/tok-number/);
});
