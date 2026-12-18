import { t, lang } from './i18n.js';
import { Decoration, ViewPlugin, WidgetType } from '@codemirror/view';
import { analyzeScopes, scopeAt, scopesOf, mathHighlights, nestedLines, headerRanges, calculationModes } from './features.js';
import { codeLanguage } from './code-languages.js';
import { highlightTree, classHighlighter, tagHighlighter, tags } from '@lezer/highlight';
import { markdownLanguage } from '@codemirror/lang-markdown';
import { openBlockMenu } from './block-menu.js';
import { languageLabel, openLanguageMenu } from './language-menu.js';
import { currentRates, currencyCodes, refreshRates } from './rates.js';
import { isChecklistItem, taskMarker, TaskCheckbox } from './tasks.js';
import { decorateCard, markCardEdges, finishCardHeader } from './block-cards.js';
export { setRateListener } from './rates.js';
class Result extends WidgetType {
  constructor(text, date, inline = false) { super(); this.text = text; this.date = date; this.inline = inline; }
  eq(other) { return this.text === other.text && this.date === other.date && this.inline === other.inline; }
  toDOM() {
    const result = document.createElement('span');
    result.className = 'calculation-result';
    result.textContent = this.text;
    if (this.date) {
      const date = document.createElement('span');
      date.className = 'calculation-rate-date';
      date.textContent = ' · ' + this.date;
      result.append(date);
    }
    if (!this.inline) return result;
    // CodeMirror measures the widget's outer edge for the end-of-line caret.
    // Float only its child so the insertion point stays next to the equals sign.
    const anchor = document.createElement('span');
    anchor.className = 'calculation-anchor';
    anchor.append(result);
    return anchor;
  }
}
const pendingLanguages=new Set();
const blockNames={list:'block.checklist',math:'block.math',sum:'block.sum',avg:'block.average',count:'block.count',code:'block.code',env:'block.env'};
class BlockHeader extends WidgetType {
  constructor(scope, summary) {super();this.scope=scope;this.language=lang();this.summary=summary;}
  eq(other) {
    return this.language === other.language && this.summary?.text === other.summary?.text &&
      this.summary?.empty === other.summary?.empty &&
      this.scope.start === other.scope.start && this.scope.mode === other.scope.mode &&
      this.scope.language === other.scope.language && this.scope.end === other.scope.end &&
      this.scope.closed === other.scope.closed;
  }
  toDOM(view) {
    const wrap=document.createElement('span');wrap.className='block-header';
    const button=document.createElement('button');button.type='button';button.className='block-type';button.textContent=t(blockNames[this.scope.mode])+' ▾';button.setAttribute('aria-label',t('block.menuLabel')+': '+t(blockNames[this.scope.mode]));
    button.addEventListener('mousedown',e=>e.preventDefault());button.addEventListener('click',e=>{e.preventDefault();openBlockMenu({from:view.state.doc.line(this.scope.start).from,scope:this.scope});});wrap.append(button);
    if(this.scope.mode==='code') {
      const language=document.createElement('button');language.type='button';language.className='block-language';language.tabIndex=-1;
      language.textContent=languageLabel(this.scope.language);language.setAttribute('aria-label',t('editor.codeLanguage'));language.setAttribute('aria-haspopup','listbox');language.setAttribute('aria-expanded','false');language.setAttribute('aria-controls','language-results');language.title=t('editor.chooseCodeLanguage');
      language.addEventListener('mousedown',event=>event.preventDefault());language.addEventListener('click',event=>{event.preventDefault();openLanguageMenu(view,this.scope,language);});wrap.append(language);
    }
    if (this.summary) finishCardHeader(view, wrap, button, this.scope, this.summary);
    return wrap;
  }
  ignoreEvent(event){return !!event.target?.closest?.('.block-language, .block-copy');}
}
class BlockEnd extends WidgetType { toDOM(){const el=document.createElement('span');el.className='block-end';el.textContent='';return el;} }
const codeLine=Decoration.line({class:'cm-code-line'}), calcLine=Decoration.line({class:'cm-calc-line'});
const mathLine=Decoration.line({class:'cm-calc-line cm-code-line'});
const resultLine = Decoration.line({ class: 'cm-calc-result-line' });
// Math has its own tokenizer, but uses the same styles as code languages.
const mathTokenClasses = {
  variable: 'tok-variableName',
  number: 'tok-number',
  function: 'tok-function',
  unit: 'tok-keyword',
  currency: 'tok-keyword',
  operator: 'tok-operator',
  equals: 'tok-operator',
  punctuation: 'tok-punctuation',
  comment: 'tok-comment',
};
const markdownDescription = codeLanguage('markdown');
const markdownHighlighters = [classHighlighter, tagHighlighter([
  {tag: tags.monospace, class: 'tok-monospace'},
  {tag: tags.strikethrough, class: 'tok-strikethrough'},
  {tag: tags.contentSeparator, class: 'tok-meta'}
])];
function decorateCode(view,scope,decorations) {
  if(!scope.language || scope.start>=view.state.doc.lines)return;
  const description=codeLanguage(scope.language); if(!description)return;
  const markdown = description === markdownDescription;
  if(!markdown && !description.support) {
    if(!pendingLanguages.has(description)) {pendingLanguages.add(description);description.load().then(()=>view.dispatch({effects:rateEffect.of(null)})).catch(()=>{}).finally(()=>pendingLanguages.delete(description));}
    return;
  }
  const doc=view.state.doc, from=doc.line(scope.start+1).from, to=doc.line(Math.min(doc.lines,scope.last)).to;
  if(to<=from)return;
  const parser = markdown ? markdownLanguage.parser : description.support.language.parser;
  try {
    highlightTree(parser.parse(doc.sliceString(from,to)), markdown ? markdownHighlighters : classHighlighter, (a,b,classes) => {
      if(classes && b>a) {
        const className = markdown ? 'cm-markdown-code-token ' + classes : classes;
        decorations.push(Decoration.mark({class:className}).range(from+a,from+b));
      }
    });
  } catch (_) {}
}
// One analysis per document, rates and language (summaries are translated),
// shared by the decorations and the footer summary.
let analysis={doc:null,rates:null,language:null,scopes:null};
function analysisOf(doc) {
  const rates=currentRates(), language=lang();
  if(analysis.doc!==doc || analysis.rates!==rates || analysis.language!==language) analysis={doc,rates,language,scopes:analyzeScopes(doc.toString(),rates,scopesOf(doc))};
  return analysis.scopes;
}
function decorate(view) {
  const doc=view.state.doc, text=doc.toString(), scopes=analysisOf(doc), decorations=[], currencies=new Set(currencyCodes());
  if (scopes.some(s=>s.mode==='math')) refreshRates();
  // A first line that sets the note's mode shows its keyword (and language) as a tag.
  for (const range of headerRanges(text)) decorations.push(Decoration.mark({class:range.kind==='keyword' ? 'cm-note-mode' : 'cm-note-mode-language'}).range(range.from,range.to));
  for (const scope of scopes) {
    const card = decorateCard(doc, scope, decorations);
    if(scope.kind==='block') {
      const first = doc.line(scope.start);
      markCardEdges(doc, scope, card, decorations);
      decorations.push(Decoration.replace({widget:new BlockHeader(scope, card)}).range(first.from,first.to));
      if (scope.closed) {
        const last = doc.line(scope.end);
        decorations.push(Decoration.replace({widget:new BlockEnd()}).range(last.from,last.to));
      }
      if(scope.mode==='code') decorateCode(view,scope,decorations);
    }
    if(scope.global && scope.mode==='code') decorateCode(view,scope,decorations);
    // Calculation lines: "12." is a number, not a list marker.
    if(!card && calculationModes.has(scope.mode)) {
      const last=Math.min(doc.lines,scope.last);
      // Lines of blocks nested in a whole-note mode belong to those blocks.
      const lineStyle = scope.mode === 'math' ? mathLine : calcLine;
      for(let n=scope.start+1;n<=last;n++) { const at=scopeAt(doc,n); if(at && at.start===scope.start && at.end===scope.end) decorations.push(lineStyle.range(doc.line(n).from)); }
    }
    // Code lines keep Markdown's own styling ("# x" as a heading) out of the code.
    if(scope.mode==='code' && !card) {
      const last=Math.min(doc.lines,scope.last);
      for(let n=scope.start+1;n<=last;n++) decorations.push(codeLine.range(doc.line(n).from));
    }
    if(scope.mode==='math') {
      const first=scope.start+1, last=Math.min(doc.lines,scope.last), lines=[], nested=scope.global ? nestedLines(scopes) : new Set();
      for(let n=first;n<=last;n++) lines.push(nested.has(n) ? '' : doc.line(n).text);
      for(const range of mathHighlights(lines,currencies)) {
        const line=doc.line(first+range.line);
        decorations.push(Decoration.mark({class:mathTokenClasses[range.kind]}).range(line.from+range.from,line.from+range.to));
      }
    }
    for (const result of scope.results) {
      const row = doc.line(result.line);
      decorations.push(resultLine.range(row.from));
      decorations.push(Decoration.widget({ widget: new Result(result.text, result.rateDate, true), side: 1 }).range(row.to));
    }
    if (!scope.global && scope.summary && scope.end<=doc.lines) {
      const row = doc.line(scope.end);
      const summary = scope.kind === 'block' ? scope.summary : '   ' + scope.summary;
      decorations.push(Decoration.widget({ widget: new Result(summary), side: 1 }).range(row.to));
    }
  }
  for(let n=2;n<=doc.lines;n++) {
    const scope=scopeAt(doc,n); if(scope?.mode!=='list') continue;
    const line=doc.line(n);
    if (!isChecklistItem(line) || taskMarker(line)) continue;
    const indent=/^\s*/.exec(line.text)[0].length;
    const pos = line.from + indent;
    decorations.push(Decoration.widget({widget:new TaskCheckbox(pos, false, true),side:-1}).range(pos));
  }
  return Decoration.set(decorations,true);
}
export const features = ViewPlugin.fromClass(class {
  constructor(view){this.decorations=decorate(view);}
  // Decorations cover the whole document, so scrolling or resizing changes nothing.
  update(u){if(u.docChanged || u.transactions.some(t=>t.effects.some(e=>e.is(rateEffect)))) this.decorations=decorate(u.view);}
},{decorations:v=>v.decorations});
import { StateEffect } from '@codemirror/state';
export const rateEffect=StateEffect.define();
export const analyzeCurrent = doc => analysisOf(doc).find(scope=>scope.global) || {summary:''};
