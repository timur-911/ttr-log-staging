// The day a schedule is for, as printed in its header: "Day One, Saturday, 11th October, 2025",
// "Sunday 12 Oct 2025", "October 12, 2025" or "2025-10-12". Returns 'YYYY-MM-DD', or null when the
// first page prints no date, or prints several different ones.
const MONTHS = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'];
const MON = '(Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|June?|July?|Aug(?:ust)?|Sep(?:t(?:ember)?)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?)';
const PATTERNS = [
  [new RegExp(`\\b(\\d{1,2})(?:st|nd|rd|th)?\\.?\\s+${MON}\\.?,?\\s+(\\d{4})\\b`, 'gi'), m => [m[3], m[2], m[1]]],
  [new RegExp(`\\b${MON}\\.?\\s+(\\d{1,2})(?:st|nd|rd|th)?,?\\s+(\\d{4})\\b`, 'gi'), m => [m[3], m[1], m[2]]],
  [/\b(\d{4})-(\d{2})-(\d{2})\b/g, m => [m[1], MONTHS[Number(m[2]) - 1], m[3]]]
];

function iso([y, mon, d]) {
  const mi = MONTHS.indexOf(String(mon).slice(0, 3).toLowerCase());
  if (mi < 0) return null;
  const dt = new Date(Date.UTC(Number(y), mi, Number(d)));
  if (dt.getUTCDate() !== Number(d) || dt.getUTCMonth() !== mi) return null;
  return dt.toISOString().slice(0, 10);
}

export function printedDate(pages) {
  const page = pages?.[0];
  if (!page) return null;
  const text = page.items.map(i => i.text ?? i.str ?? '').join(' ').replace(/\s+/g, ' ');
  const found = new Set();
  for (const [re, parts] of PATTERNS) for (const m of text.matchAll(re)) { const d = iso(parts(m)); if (d) found.add(d); }
  return found.size === 1 ? [...found][0] : null;
}
