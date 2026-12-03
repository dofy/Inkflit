// Everything after the separator and its padding is literal, including quotes and trailing spaces.
export function environmentEntry(text) {
  const match = /^([ \t]*(?:export[ \t]+)?)([A-Za-z_][\w.-]*)[ \t]*[:=][ \t]*/.exec(text);
  if (!match) return null;
  return { key: match[2], keyFrom: match[1].length, valueFrom: match[0].length };
}

export const environmentMask = '••••••';
