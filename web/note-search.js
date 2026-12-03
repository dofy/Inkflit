import { isProtected } from './note-protection.js';
import { t } from './i18n.js';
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
  return ranges.sort((a,b)=>a.from-b.from);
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
    if(line.trim() && !markers.some(marker=>marker.from===offset && !marker.mask))return previewSlice(content,offset,offset+line.length,markers);
    offset+=line.length+1;
  }
  return '';
}
// Return one result per note, in the same order as the note navigation.
export function searchNotes(notes, query) {
  const needle=query.trim();
  if(!needle)return [];
  const pattern=new RegExp(needle.replace(/[.*+?^${}()|[\]\\]/g,'\\$&'),'giu');
  const results=[];
  for(let index=0;index<notes.length;index++) {
    // Block markers are only worked out for notes that match at all.
    const note=notes[index];let match, markers=null;
    if(isProtected(note.content))continue;
    pattern.lastIndex=0;
    while((match=pattern.exec(note.content))) {
      markers??=hiddenRanges(note.content);
      if(!markers.some(marker=>match.index < marker.to && match.index+match[0].length > marker.from))break;
    }
    const at=match?.index ?? -1;
    if(at<0)continue;
    const lineStart=note.content.lastIndexOf('\n',at-1)+1;
    const lineEnd=note.content.indexOf('\n',at), end=lineEnd<0?note.content.length:lineEnd;
    const from=Math.max(lineStart,at-48), to=Math.min(end,at+match[0].length+72);
    results.push({id:note.id,index:index+1,at,length:match[0].length,snippet:(from>lineStart?'…':'')+previewSlice(note.content,from,to,markers)+(to<end?'…':'')});
  }
  return results;
}
