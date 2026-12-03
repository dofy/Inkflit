// Everything after the separator and its padding is literal, including quotes and trailing spaces.
export function environmentEntry(text) {
  const match = /^([ \t]*(?:export[ \t]+)?)([A-Za-z_][\w.-]*)[ \t]*[:=][ \t]*/.exec(text);
  if (!match) return null;
  return { key: match[2], keyFrom: match[1].length, valueFrom: match[0].length };
}

export function environmentValueForCopy(value) {
  const quote = value[0];
  if ((quote !== '"' && quote !== "'") || value.at(-1) !== quote) return value;
  // Match the first unescaped closing quote. Copy the original interior verbatim.
  for (let i = 1; i < value.length; i++) {
    if (value[i] === '\\') i++;
    else if (value[i] === quote) return i === value.length - 1 ? value.slice(1, -1) : value;
  }
  return value;
}

export const environmentMask = '******';
