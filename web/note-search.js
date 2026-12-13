import { reference, attachmentName } from './attachment-reference.js';
import { isProtected } from './note-protection.js';
import { lang, t } from './i18n.js';
import { environmentEntry, environmentMask } from './environment.js';
import { scopeAt, scopesOf } from './features.js';

function hiddenRanges(content) {
  const lines=content.split('\n'), starts=[];
  let offset=0;
  for(const line of lines) {starts.push(offset);offset+=line.length+1;}
  const ranges=[];
  for(const scope of scopesOf(content)) {
    if(scope.mode==='env') {
      for(let n=scope.start+1;n<=scope.last;n++) {
        if(scopeAt(content,n)!==scope) continue;
        const line=lines[n-1], entry=environmentEntry(line);
        if(entry && entry.valueFrom<line.length) ranges.push({from:starts[n-1]+entry.valueFrom,to:starts[n-1]+line.length,mask:true});
      }
    }
    if(scope.kind!=='block')continue;
    for(const number of [scope.start,...(scope.closed?[scope.end]:[])]) {
      const start=starts[number-1];ranges.push({from:start,to:start+lines[number-1].length});
    }
  }
  // Hide the managed path even in a clipped snippet, without shifting source offsets.
  ranges.sort((a,b) => a.from - b.from);
  const markerCount = ranges.length;
  let marker = 0;
  for (const match of content.matchAll(reference)) {
    const start = match.index, end = start + match[0].length;
    while (marker < markerCount && ranges[marker].to <= start) marker++;
    if (marker < markerCount && ranges[marker].from < end) continue;
    const label = start + match[1].length + 1;
    ranges.push({from:start,to:label,attachment:true}, {from:label+match[2].length,to:end,attachment:true});
  }
  return markerCount && ranges.length > markerCount ? ranges.sort((a,b) => a.from - b.from) : ranges;
}
function previewSlice(content, from, to, ranges) {
  let text='', offset=from;
  for(const range of ranges) {
    if(range.from>=to) break;
    if(range.to<=from) continue;
    text+=content.slice(offset,Math.max(offset,range.from))+(range.mask ? environmentMask : '');
    offset=Math.min(range.to,to);
  }
  return text+content.slice(offset,to);
}
export function notePreview(content) {
  if(isProtected(content))return t('protection.locked');
  const markers=hiddenRanges(content), lines=content.split('\n');let offset=0;
  for(const line of lines) {
    if(line.trim() && !markers.some(marker=>marker.from===offset && !marker.mask && !marker.attachment))return previewSlice(content,offset,offset+line.length,markers);
    offset+=line.length+1;
  }
  return '';
}
// Return one result per note, in the same order as the note navigation.
export function searchNotes(notes, query) {
  const needle = query.trim();
  return needle ? Array.from(matches(notes, needle), ({hit}) => hit) : [];
}

// Keep the hidden ranges available for the matching row, without reparsing
// the note or including any internal ranges in automation results.
function cachedSummary(cache, note) {
  const entry = cache?.get(note);
  return entry?.content === note.content && entry.language === lang() ? entry : null;
}

function* matches(notes, needle, cache) {
  const pattern=new RegExp(needle.replace(/[.*+?^${}()|[\]\\]/g,'\\$&'),'giu');
  for(let index=0;index<notes.length;index++) {
    // Block markers are only worked out for notes that match at all.
    const note=notes[index];let match, markers=null, marker=0;
    if (!needle) { yield {hit:{id:note.id,index:index+1}}; continue; }
    if(isProtected(note.content))continue;
    pattern.lastIndex=0;
    while((match=pattern.exec(note.content))) {
      markers ??= cachedSummary(cache, note)?.ranges ?? hiddenRanges(note.content);
      while (marker < markers.length && markers[marker].to <= match.index) marker++;
      if (marker === markers.length || match.index + match[0].length <= markers[marker].from) break;
    }
    const at=match?.index ?? -1;
    if(at<0)continue;
    const lineStart=note.content.lastIndexOf('\n',at-1)+1;
    const lineEnd=note.content.indexOf('\n',at), end=lineEnd<0?note.content.length:lineEnd;
    const from=Math.max(lineStart,at-48), to=Math.min(end,at+match[0].length+72);
    const snippet = (from>lineStart?'…':'') + previewSlice(note.content,from,to,markers) + (to<end?'…':'');
    yield {hit:{id:note.id,index:index+1,at,length:match[0].length,snippet}, markers};
  }
}

const typeKeys = {list:'block.checklist', math:'block.math', sum:'block.sum', avg:'block.average',
  count:'block.count', env:'block.env', code:'block.code'};

const taskPrefix = /^[-*+] \[[ xX]\] /;
const plainLine = text => text.replace(/^#{1,6}\s+/, '').replace(taskPrefix, '');

// Build UI-only summaries from the same masked slices as search. Do not read
// decrypted drafts, expose internal attachment paths, or change MCP result fields.
function summarize(content, markers) {
  if (isProtected(content)) return { title:t('protection.locked'), type:'locked', preview:'' };
  const ranges = markers ?? hiddenRanges(content);
  const lines = [];
  const firstScope = scopesOf(content)[0];
  // A calculation halfway through a meeting note is not its page type.
  let type = firstScope?.start === 1 ? firstScope.mode : '';
  let offset = 0, file;
  for (const line of content.split('\n')) {
    let value = previewSlice(content, offset, offset + line.length, ranges).trim();
    if (value) {
      if (!lines.length) {
        const match = line.trimStart().matchAll(reference).next().value;
        if (match?.index === 0 && ranges.some(r => r.attachment && r.from === offset + line.indexOf(match[0]))) {
          file = { image:!!match[1] };
          value = attachmentName(match[2]) + value.slice(match[2].length);
        }
      }
      if (!type && taskPrefix.test(value)) type = 'list';
      lines.push((file && !lines.length) || type === 'code' ? value : plainLine(value));
      if (lines.length === 2) break;
    }
    offset += line.length + 1;
  }
  return {title:lines[0] || t('note.empty'), preview:lines[1] || '', file,
    type:typeKeys[type] ? t(typeKeys[type]) : ''};
}

export function noteRows(notes, selected, query, cache) {
  const needle = query.trim();
  return Array.from(matches(notes, needle, cache), ({hit, markers}) => {
    const note = notes[hit.index - 1];
    let summary = cachedSummary(cache, note)?.summary;
    if (!summary) {
      const ranges = markers ?? (isProtected(note.content) ? [] : hiddenRanges(note.content));
      summary = summarize(note.content, ranges);
      cache?.set(note, { content:note.content, language:lang(), ranges, summary });
    }
    let preview = summary.preview;
    if (hit.snippet && !summary.title.toLowerCase().includes(needle.toLowerCase())) {
      const clean = plainLine(hit.snippet.trim());
      // A search for the marker itself still needs to show the literal match.
      preview = clean.toLowerCase().includes(needle.toLowerCase()) ? clean : hit.snippet;
    }
    // CodeMirror counts a CRLF pair as a single document character.
    const at = hit.length ? note.content.slice(0, hit.at).replace(/\r\n/g, '\n').length : null;
    return { ...summary, id:hit.id, index:hit.index, updated:note.updated, preview, needle,
      current:!needle && note.id === selected, at, length:hit.length || 0 };
  });
}
