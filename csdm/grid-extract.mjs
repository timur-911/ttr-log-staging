'use strict';
// CSDM S4 — structural extractor for session × resource umpire schedule grids.
//
// Input is a normalised text model: pages of items carrying viewport-space
// coordinates, produced by pdf.js in the browser or by the Node harness.
// Output is a structured reading of the document plus a coverage ledger.
//
// This module decides nothing about identity and writes nothing: it reports
// what the document says, including the parts it could not interpret.

const RE = {
  table:    /^(?:T|Table)\s?(\d{1,2})$/i,
  // Reserve columns are written in many ways, and one of them names a hall.
  duty:     /^(?:CA|Call\s*Area|RES|Re\.?|Reserve\s*\d*|R(?:\s*Hall\s*\d+)?|(?:FoP|CA)[\s.]*Rev\.?|FoP|Rev\.?|Review|Umpire\s*Review|Racket\s*Control|RC)$/i,
  callArea: /^(?:CA|Call\s*Area)$/i,
  racketCtl:/^(?:Racket\s*Control|RC)$/i,
  // "Rev." abbreviates Review — the duty this whole application exists for —
  // and is also a common misprint of "Res." for Reserve. The two are opposites
  // here: a reserve stands off the playing area and cannot be the calling
  // official of a review. The abbreviation alone cannot say which, so what
  // settles it is whether the competition had review at all; until someone
  // states that, the column is carried with its printed heading and no claimed
  // meaning. Spelled out in full, "Review" is nobody's misprint and is read as
  // what it says.
  reviewShort: /^(?:(FoP|CA)[\s.]*)?Rev\.?$/i,
  reviewFull:  /^(?:Umpire\s*)?Review$/i,
  fieldOfPlay: /^FoP$/i,
  // Some issuers head the playing tables with the bare number alone.
  bareResource: /^(\d{1,2})$/,
  hallRes:  /^R\s*Hall\s*(\d+)$/i,
  timeCol:  /^(?:Start(?:\s*Time)?|End(?:\s*Time)?|Time)$/i,
  time:     /^(\d{1,2}):(\d{2})$/,
  // Issuers separate the officials of one duty with a comma, a plus, a hyphen
  // or a slash. Order carries the roles: first the umpire, then the assistant.
  officials:/^\d{1,3}(?:\s*[,+\-\/]\s*\d{1,3})*(?:\s*[,\/])?$/,
  tie:      /^[A-Z]{3}\s?-\s?[A-Z]{3}$/,
  round:    /^(?:MS|WS|MD|WD|XD|BS|GS|BD|GD|XT|MT|WT|U\d{2})\s*(?:R\s?\d{1,3}|QF|SF|Q-?F|S-?F|F|Final|Round|Rd|KO(?:\s?\d{1,2}\s?-\s?\d{1,2})?|Prog(?:\s?KO)?|Stg\s?\d*|Stage\s?\d*|Group\s?[A-Z]?|1\/\d+|\(\d+\/\d+\))$/i,
  stageOnly:/^(?:R\s?\d{1,3}|QF|SF|Q-?F|S-?F|Final|KO\s?\d{1,2}\s?-\s?\d{1,2}|\(\d+\/\d+\))$/i,
  empty:    /^(?:x|X|-|–|—|\.|·|\*|o|O)$/,
  marker:   /^(?:Break|Lunch|END\s+OF\s+DAY|End\s+of\s+Day(?:\s+\d+)?|Reserve|Rest|Presentation|(?:AWARD\s+)?CEREMONY|Trophy(?:\s+Presentation)?|Opening|Closing)$/i,
  code:     /^[A-Z]{2,4}$/,
  group:    /^[A-Z]$/,
  name:     /[A-Za-z]{3,}/,
  matchup:  /\svs\.?\s/i,
  assoc:    /^[A-Z]{3}$/,
  rosterRow:/^(\d{1,3})$/,
  // The heading of a roster printed below the grid rather than beside it.
  rosterHead:/^(?:No\.?|#|Num|(?:Umpire\s+)?Number|Name|Names|Official|Officials|Ass\.?|Asso\.?|Assoc\.?|ASSO|Association|Nat\.?|Nation|Country|Status|Reserve\s+Umpires?)$/i,
  // A list of reserves printed beside the roster: standby for the day, no session.
  dayReserve: /^Reserves?(?:\s+Umpires?)?$/i
};

// Order inside a cell carries the roles: umpire, assistant umpire, and — in
// team ties only — a reserve held for that particular table, who takes part in
// the rotation. A reserve named in a column of its own is a different thing: a
// standby shift for the session, bound to no table and in no rotation. The two
// must not share a role code.
export const ROLE_BY_POSITION = ['U', 'AU', 'RES'];

// In a team tie a crew of three rotates between individual matches, reserve to
// assistant to umpire and back. What the document states is the crew and its
// starting order; which role each official holds in a given individual match
// follows from the rotation and is the application's to derive, not the
// extractor's to assert. A reserve is not on the playing area, so a reserve
// cannot be the calling official of a review.
export const TEAM_TIE_CREW_ROTATION = 'RES->AU->U->RES';

export function groupRows(items, tol = 3) {
  const sorted = [...items].sort((a, b) => a.y - b.y || a.x - b.x);
  const out = [];
  for (const it of sorted) {
    const last = out[out.length - 1];
    if (last && Math.abs(last.y - it.y) <= tol) {
      last.items.push(it);
      last.y = (last.y * last.items.length + it.y) / (last.items.length + 1);
    } else out.push({ y: it.y, items: [it] });
  }
  for (const r of out) r.items.sort((a, b) => a.x - b.x);
  return out;
}

// A heading printed as two words arrives as two items — "Racket" and "Control",
// "FoP" and "Rev." — because pdf.js breaks a text run wherever the writer did.
// Items that all but touch are one heading; a real gap between columns is an
// order of magnitude wider, so the threshold does not need to be clever.
export function joinHeadingWords(items, maxGap = 6) {
  const sorted = [...items].sort((a, b) => a.x - b.x);
  const out = [];
  for (const it of sorted) {
    const last = out[out.length - 1];
    if (last && it.x - (last.x + last.w) <= maxGap && it.x >= last.x) {
      last.text += ' ' + it.text;
      last.w = it.x + it.w - last.x;
    } else out.push({ ...it });
  }
  return out;
}

// The header row is the one naming the most resources. Ties go to the upper row,
// because a document repeating its header on continuation pages should anchor on
// the first occurrence.
export function findHeader(rows) {
  let best = null;
  rows.forEach((row, index) => {
    const items = joinHeadingWords(row.items);
    const tables = items.filter(i => RE.table.test(i.text));
    const others = items.filter(i => RE.duty.test(i.text) || RE.timeCol.test(i.text));

    // Some issuers head the playing tables with the bare number. A bare number
    // is also the commonest thing in the body of these documents, so this is
    // read only where the word "Table" appears nowhere in the row, a time
    // heading stands to the left of the numbers, and the numbers ascend. Those
    // three together are a header; any one of them alone is data.
    let numbered = [];
    if (tables.length === 0) {
      const timeCol = items.find(i => RE.timeCol.test(i.text));
      if (timeCol) {
        const nums = items.filter(i => RE.bareResource.test(i.text) && i.x > timeCol.x);
        const ascends = nums.every((it, k) => k === 0 || Number(it.text) > Number(nums[k - 1].text));
        // One numbered column is a real layout — a single-table final — provided
        // the row also names a duty column, which a row of data never does.
        const duties = items.filter(i => RE.duty.test(i.text));
        if (ascends && (nums.length >= 2 || (nums.length === 1 && duties.length >= 1))) numbered = nums;
      }
    }

    const resources = tables.length ? tables : numbered;
    // One resource column is a real layout (a single-table final), provided the
    // row also names a time or duty column and is therefore a header, not data.
    const isHeader = resources.length >= 2 || (resources.length === 1 && others.length >= 1);
    if (isHeader && (!best || resources.length > best.tables.length)) {
      best = { index, row: { ...row, items }, tables: resources, numbered: numbered.length > 0 };
    }
  });
  return best;
}

// A header is not always one line. Reserve columns in particular are printed a
// line above or below the row that names the tables. Headings from nearby rows
// are folded in, but only headings — a row carrying officials is data, and
// reading it as a header would invent columns.
export function mergeHeaderRows(rows, headerIndex, window = 40) {
  const header = rows[headerIndex];
  const items = [...header.items];
  const taken = new Set(items.map(i => Math.round(i.x)));
  for (let j = 0; j < rows.length; j++) {
    if (j === headerIndex) continue;
    const row = rows[j];
    if (Math.abs(row.y - header.y) > window) continue;
    if (row.items.some(i => RE.officials.test(i.text))) continue;   // data, not a heading
    for (const i of row.items) {
      if (!RE.duty.test(i.text) && !RE.table.test(i.text)) continue;
      if (taken.has(Math.round(i.x))) continue;
      taken.add(Math.round(i.x));
      items.push(i);
    }
  }
  items.sort((a, b) => a.x - b.x);
  return { y: header.y, items: joinHeadingWords(items) };
}

export function columnsFrom(header, options = {}) {
  // Whether the competition used video review: true, false, or null for "nobody
  // has said". The operator states it by choosing the competition.
  const videoReview = options.videoReview ?? null;
  const unclassified = [];
  const cols = [];
  // Every item of the header row bounds the grid, including the ones this
  // module does not name — a roster's "Names" or "ASS" heading keeps the last
  // resource column from swallowing the roster beside it.
  const anchors = header.row.items.map(i => i.x).sort((a, b) => a - b);
  for (const item of header.row.items) {
    if (RE.table.test(item.text)) {
      cols.push({ kind: 'resource', label: item.text, number: Number(item.text.match(RE.table)[1]), x: item.x });
    } else if (header.numbered && RE.bareResource.test(item.text)) {
      // The document heads the column with the number alone. The number is the
      // identity; the label is written out so that one table reads the same
      // whichever document it came from.
      const number = Number(item.text);
      cols.push({ kind: 'resource', label: `Table ${number}`, number, x: item.x });
    } else if (RE.duty.test(item.text)) {
      const hall = item.text.match(RE.hallRes);
      const short = item.text.match(RE.reviewShort);
      let dutyKind, scope = hall ? `hall ${hall[1]}` : null, note = null;
      if (RE.callArea.test(item.text)) dutyKind = 'call_area';
      else if (RE.racketCtl.test(item.text)) dutyKind = 'racket_control';
      else if (RE.fieldOfPlay.test(item.text)) { dutyKind = null; note = 'unclear'; }
      else if (RE.reviewFull.test(item.text)) {
        // Written out in full it is not a misprint of anything.
        if (videoReview === false) { dutyKind = null; note = 'contradiction'; }
        else dutyKind = 'review';
      } else if (short) {
        if (videoReview === false) {
          // The competition had no review, so the heading is the misprint of
          // "Res." it looks like, and the prefix says where the shift stands.
          dutyKind = 'reserve_shift';
          const where = (short[1] || '').toUpperCase();
          if (where === 'FOP') scope = 'field of play';
          else if (where === 'CA') scope = 'call area';
        } else { dutyKind = null; note = 'unclear'; }
      } else dutyKind = 'reserve_shift';
      if (note) unclassified.push({ label: item.text, why: note });
      cols.push({
        kind: 'duty',
        // A reserve column is a standby shift for the session, not a crew bound
        // to one table: its officials hold no umpire or assistant role.
        dutyKind,
        scope,
        label: item.text, x: item.x });
    } else if (RE.timeCol.test(item.text)) {
      cols.push({ kind: 'time', label: item.text, x: item.x });
    }
  }
  cols.sort((a, b) => a.x - b.x);
  // Some issuers print two independent grids side by side on one page — two days,
  // or two halls. A time column reappearing after a resource column opens a new
  // panel, so a match identity on the left cannot leak into the right.
  let panel = 0, seenResource = false;
  for (const c of cols) {
    if (c.kind === 'time' && seenResource) { panel++; seenResource = false; }
    if (c.kind !== 'time') seenResource = true;
    c.panel = panel;
  }
  // A cell is centred under its header, so the anchor is widened to the midpoint
  // between neighbours rather than matched exactly.
  const grid = cols.filter(c => c.kind !== 'time');
  grid.forEach((c, i) => {
    const prev = grid[i - 1], next = grid[i + 1];
    c.id = i;
    // A cell is centred under its heading and may be far wider than it — a name
    // is wider than a number — so the edge is the midpoint to the neighbouring
    // heading rather than a fixed margin.
    const leftAnchor  = [...anchors].reverse().find(x => x < c.x - 1);
    const rightAnchor = anchors.find(x => x > c.x + 1);
    c.left  = prev && prev.panel === c.panel ? (prev.x + c.x) / 2
            : (leftAnchor !== undefined ? (leftAnchor + c.x) / 2 : c.x - 40);
    c.right = next && next.panel === c.panel ? (c.x + next.x) / 2
            : (rightAnchor !== undefined ? (c.x + rightAnchor) / 2 : c.x + 60);
  });
  return { all: cols, grid, panels: panelsOf(grid), unclassified, gridLeft: grid.length ? grid[0].left : Infinity };
}

// Each panel owns a left gutter, where its session times are printed, and the
// run of columns that follows.
export function panelsOf(grid) {
  const panels = [];
  for (const c of grid) {
    const k = c.panel || 0;
    if (!panels[k]) panels[k] = { index: k, gridLeft: c.left, gridRight: c.right, columns: [] };
    panels[k].gridLeft = Math.min(panels[k].gridLeft, c.left);
    panels[k].gridRight = Math.max(panels[k].gridRight, c.right);
    panels[k].columns.push(c);
  }
  const list = panels.filter(Boolean);
  list.forEach((pz, i) => { pz.gutterLeft = i === 0 ? -Infinity : list[i - 1].gridRight; });
  return list;
}

// Carrying a header onto a page that is not a continuation invents assignments
// out of roster text, which is worse than reporting the page as unread. A page
// qualifies only if several rows put officials under two or more resources.
function looksLikeContinuation(rows, grid) {
  const resources = grid.filter(c => c.kind === 'resource');
  if (resources.length < 2) return false;
  let qualifying = 0;
  for (const row of rows) {
    const hit = new Set();
    for (const item of row.items) {
      if (!RE.officials.test(item.text)) continue;
      const col = resources.find(c => item.x >= c.left && item.x < c.right);
      if (col) hit.add(col.label);
    }
    if (hit.size >= 2) qualifying++;
  }
  return qualifying >= 2;
}

function classify(text) {
  if (RE.officials.test(text)) {
    return { type: 'officials', numbers: text.split(/[,+\-\/]/).map(s => s.trim()).filter(Boolean).map(Number).filter(n => Number.isFinite(n)) };
  }
  if (RE.tie.test(text))       return { type: 'tie', value: text.replace(/\s/g, '') };
  if (RE.round.test(text))     return { type: 'round', value: text.replace(/\s+/g, ' ') };
  if (RE.stageOnly.test(text)) return { type: 'round', value: text.replace(/\s+/g, ' ') };
  if (RE.time.test(text))      return { type: 'time', value: text };
  if (RE.matchup.test(text))   return { type: 'matchup', value: text };
  if (RE.group.test(text))     return { type: 'group', value: text };
  if (RE.empty.test(text))     return { type: 'empty', value: text };
  if (RE.marker.test(text))    return { type: 'marker', value: text };
  if (RE.code.test(text))      return { type: 'code', value: text };
  if (RE.name.test(text))      return { type: 'name', value: text };
  return { type: 'unknown', value: text };
}

function columnOf(item, grid) {
  for (const c of grid) if (item.x >= c.left && item.x < c.right) return c;
  return null;
}

// Reads one page. Rows are walked top to bottom; a row carrying officials in
// resource columns closes a session block and emits its assignments, using the
// round, match identity and time most recently seen for that same column.
export function extractPage(page, options = {}) {
  const rows = groupRows(page.items, options.rowTolerance ?? 3);
  const header = findHeader(rows);
  // A continuation page repeats the grid without repeating its header; the
  // columns of the page before it are carried forward rather than guessed.
  if (!header && options.carriedColumns && options.carriedColumns.length && looksLikeContinuation(rows, options.carriedColumns)) {
    return extractWithColumns(page, rows, -1, options.carriedColumns, true, null, null, options.namesAsOfficials === true, options.teamEvent ?? null, options.videoReview ?? null);
  }
  if (!header) {
    return { page: page.page, header: null, columns: [], blocks: [], roster: [],
             coverage: { observed: page.items.length, emitted: 0, ignored: 0, unresolved: page.items.length },
             issues: [{ code: 'NO_HEADER_ROW', message: 'no row names a resource column' }] };
  }
  const merged = { index: header.index, row: mergeHeaderRows(rows, header.index), tables: header.tables, numbered: header.numbered };
  const { grid, panels } = columnsFrom(merged, { videoReview: options.videoReview ?? null });
  return extractWithColumns(page, rows, header.index, grid, false, header.row.y, panels, options.namesAsOfficials === true, options.teamEvent ?? null, options.videoReview ?? null);
}

function extractWithColumns(page, rows, headerIndex, grid, carried, headerY = null, panels = null, namesAsOfficials = false, teamEvent = null, videoReview = null) {
  if (!panels) panels = panelsOf(grid);
  // The gutter is wherever the session times are actually printed. Some issuers
  // put the time heading on a line of its own, so the header row alone does not
  // show where a column may begin.
  for (const pz of panels) {
    const first = pz.columns[0];
    if (!first) continue;
    let maxTimeX = -Infinity;
    for (const row of rows) for (const it of row.items) {
      if (it.x < first.x && it.x > pz.gutterLeft && RE.time.test(it.text)) maxTimeX = Math.max(maxTimeX, it.x);
    }
    if (maxTimeX > -Infinity) {
      const widened = (maxTimeX + first.x) / 2;
      if (widened < first.left) { first.left = widened; pz.gridLeft = Math.min(pz.gridLeft, widened); }
    }
  }
  const coverage = { observed: 0, emitted: 0, ignored: 0, unresolved: 0 };
  const issues = carried ? [{ code: 'HEADER_CARRIED_FORWARD', message: 'continuation page uses the previous page columns' }] : [];
  // A duty column whose heading could mean either the review official or a
  // reserve is reported so that a person decides. The officials in it are still
  // read and still carried — what is withheld is only the claim about what they
  // were doing.
  for (const c of grid) {
    if (c.kind !== 'duty' || c.dutyKind !== null) continue;
    if (videoReview === false && RE.reviewFull.test(c.label)) {
      // The document names a review duty at a competition declared to have had
      // no review. Neither side is overruled quietly.
      issues.push({ code: 'REVIEW_COLUMN_AT_EVENT_WITHOUT_REVIEW',
                    message: `the column headed "${c.label}" names a review duty, yet the competition was declared to have used no video review` });
    } else {
      issues.push({ code: 'DUTY_COLUMN_NOT_CLASSIFIED',
                    message: videoReview === true
                      ? `the column headed "${c.label}" is read as neither review nor reserve: the competition used video review, and the abbreviation fits both`
                      : `the column headed "${c.label}" is read as neither review nor reserve: no competition has been declared, so whether this event used video review is unknown` });
    }
  }
  const gridLeft = grid.length ? grid[0].left : Infinity;
  const pending = new Map();          // column label -> { round, tie, matchup }
  const lastTime = new Map();         // panel index -> last time seen
  const timeFresh = new Map();        // panel index -> a time was read since its last block
  const blocks = [];
  let lastEmitRow = -99;              // row index that opened the current block
  const roster = [];

  // A roster is sometimes printed below the grid instead of beside it, and its
  // own columns of reference numbers can fall inside a resource column. Read on
  // past its heading and a list of officials becomes a list of assignments: one
  // corpus document invented twelve duties on table 3 that way. The grid ends
  // where the roster begins, because no schedule resumes below its own roster.
  let rosterStart = rows.length;
  for (let i = headerIndex + 1; i < rows.length; i++) {
    const heads = rows[i].items.filter(it => RE.rosterHead.test(it.text));
    const data = rows[i].items.some(it => RE.officials.test(it.text) || RE.time.test(it.text));
    if (heads.length >= 2 && !data) { rosterStart = i; break; }
  }
  for (let i = rosterStart; i < rows.length; i++) {
    for (const it of rows[i].items) {
      coverage.observed++; coverage.ignored++;
      roster.push({ text: it.text, x: it.x, y: it.y });
    }
  }
  // Reserves listed beside the roster belong to the day, not to a table or a
  // session, so they are not crews; they are reported for a person to see.
  if (rosterStart < rows.length) {
    const head = rows[rosterStart].items.find(it => RE.dayReserve.test(it.text));
    if (head) {
      const next = rows[rosterStart].items.filter(it => it.x > head.x).reduce((m, it) => Math.min(m, it.x), Infinity);
      const refs = [];
      for (let i = rosterStart + 1; i < rows.length; i++)
        for (const it of rows[i].items) if (it.x >= head.x - 4 && it.x < next - 4 && RE.officials.test(it.text)) refs.push(it.text);
      if (refs.length) issues.push({ code: 'UNREADABLE_CELL', message: `${head.text}: ${refs.join(', ')} — reserves for the day printed beside the roster, not a crew of any session; not imported` });
    }
  }

  for (let i = headerIndex + 1; i < rosterStart; i++) {
    const row = rows[i];
    const cells = [];
    const rowTime = new Map();        // panel index -> time stated on this row

    // An identity row: it names the matches that the session below it plays,
    // and nothing else. "CHANG Yu-An TPE vs WONG Chun Ting HKG" arrives as a
    // dozen items, one word apiece, because the writer broke the text run, and
    // the run is wider than the column it is centred on — the first and last
    // words fall outside its edges. Read by those edges, the match came out
    // beheaded. On a row like this the words belong to the nearest column
    // centre, and each column's words are one statement.
    const rowText = row.items.map(i => i.text).join(' ');
    const identityRow = RE.matchup.test(rowText)
      && !row.items.some(i => RE.officials.test(i.text) || RE.time.test(i.text));
    if (identityRow && grid.length) {
      coverage.observed += row.items.length;
      // The words of one cell run together; the gap to the next cell is several
      // times a word space. Cutting the row at the wide gaps recovers each cell
      // whole, which matching against the column edges could not do — the text
      // overflows them at both ends — and nearest-centre could not either, since
      // the overflow reaches past the midpoint to the neighbouring column.
      const runs = joinHeadingWords(row.items, 24);
      const groups = new Map();
      for (const run of runs) {
        const middle = run.x + run.w / 2;
        let nearest = grid[0];
        for (const c of grid) if (Math.abs(middle - c.x) < Math.abs(middle - nearest.x)) nearest = c;
        if (!groups.has(nearest.id)) groups.set(nearest.id, { col: nearest, items: [], words: 0 });
        groups.get(nearest.id).items.push(run);
        groups.get(nearest.id).words += run.text.split(' ').length;
      }
      for (const { col, items, words } of groups.values()) {
        const text = items.map(i => i.text).join(' ').replace(/\s+/g, ' ').trim();
        const info = classify(text);
        if (info.type !== 'matchup' && info.type !== 'tie' && info.type !== 'round') {
          coverage.ignored += words;
          continue;
        }
        const first = items[0], last = items[items.length - 1];
        const where = { page: page.page, bbox: [first.x, first.y, last.x + last.w, last.y + last.h] };
        const p = pending.get(col.id) || {};
        if (info.type === 'matchup') { p.matchup = info.value; p.matchupLocator = where; }
        else if (info.type === 'tie') { p.tie = info.value; p.tieLocator = where; }
        else { p.round = info.value; p.roundLocator = where; }
        pending.set(col.id, p);
        coverage.emitted += words;
      }
      continue;
    }

    for (const item of row.items) {
      coverage.observed++;
      const info = classify(item.text);

      // The gutter of a panel: its session times and row labels live here.
      const zone = panels.find(pz => item.x < pz.gridLeft && item.x > pz.gutterLeft);
      if (zone) {
        if (info.type === 'time') { if (!rowTime.has(zone.index)) rowTime.set(zone.index, info.value); coverage.emitted++; }
        else coverage.ignored++;                      // "followed by", "starting at", day captions
        continue;
      }
      const col = columnOf(item, grid);
      if (!col) {                                    // right of the grid: roster territory
        if (RE.rosterRow.test(item.text) || RE.assoc.test(item.text) || /[A-Za-z]{2,}/.test(item.text)) {
          roster.push({ text: item.text, x: item.x, y: item.y });
          coverage.emitted++;
        } else coverage.ignored++;
        continue;
      }
      cells.push({ col, item, info });
    }

    // Some issuers write the umpires' names straight into the grid instead of
    // their reference numbers. Reading names as officials is decided for the
    // document as a whole, never cell by cell: a roster printed underneath a
    // numeric grid would otherwise turn into assignments that were never made.
    const officials = cells.filter(c => c.info.type === 'officials' || c.info.type === 'group'
      || (namesAsOfficials && c.info.type === 'name'));
    for (const c of cells) {
      if (c.info.type === 'officials' || c.info.type === 'group') continue;
      if (namesAsOfficials && c.info.type === 'name') continue;
      if (c.info.type === 'unknown') {
        coverage.unresolved++;
        issues.push({ code: 'UNREADABLE_CELL', message: `${c.col.label}: ${c.item.text.slice(0, 60)}` });
        continue;
      }
      // Roster text, placeholders and structural captions are accounted for as
      // deliberately ignored — never silently dropped, never treated as data.
      if (c.info.type === 'name' || c.info.type === 'code' || c.info.type === 'empty' || c.info.type === 'marker') {
        if (c.info.type === 'name' || c.info.type === 'code') roster.push({ text: c.item.text, x: c.item.x, y: c.item.y });
        coverage.ignored++;
        continue;
      }
      const p = pending.get(c.col.id) || {};
      // The envelope demands evidence for every asserted field, so where the
      // match identity was read is kept alongside what it said.
      const where = { page: page.page, bbox: [c.item.x, c.item.y, c.item.x + c.item.w, c.item.y + c.item.h] };
      if (c.info.type === 'tie')     { p.tie = c.info.value; p.tieLocator = where; }
      if (c.info.type === 'round')   { p.round = c.info.value; p.roundLocator = where; }
      if (c.info.type === 'matchup') { p.matchup = c.info.value; p.matchupLocator = where; }
      if (c.info.type === 'time' && !rowTime.has(c.col.panel || 0)) rowTime.set(c.col.panel || 0, c.info.value);
      pending.set(c.col.id, p);
      coverage.emitted++;
    }

    // A time standing on its own row, between the match row and the officials
    // row, must survive to the row that needs it.
    for (const [k, v] of rowTime) { lastTime.set(k, v); timeFresh.set(k, true); }
    if (!officials.length) continue;

    const panelOf = c => c.col.panel || 0;
    const timeFor = k => rowTime.has(k) ? rowTime.get(k) : (lastTime.has(k) ? lastTime.get(k) : null);
    // Stated on this row, stated on an adjacent row of the same block, or
    // carried from an earlier block — only the last of these is an inference.
    const sourceFor = k => rowTime.has(k) ? 'row' : (timeFresh.get(k) ? 'block' : 'carried');
    const firstPanel = panelOf(officials[0]);
    const time = timeFor(firstPanel);
    const timeSource = sourceFor(firstPanel);
    if (!time) issues.push({ code: 'SESSION_TIME_MISSING', message: `row at y=${Math.round(row.y)} carries officials with no time` });

    // Two names printed one under the other in the same column, with no new time
    // between them, are the umpire and the assistant of one session, not two
    // sessions. They are folded into the assignment already recorded.
    const previous = blocks[blocks.length - 1];
    // Only the one or two rows printed directly beneath the block's own row can
    // be its assistant and reserve; anything further down is a new session.
    const fold = namesAsOfficials && !rowTime.size && previous
      && i <= lastEmitRow + 2
      && officials.every(c => c.info.type === 'name');
    if (fold) {
      for (const c of officials) {
        const existing = previous.assignments.find(a => a.column === c.col.label && a.panel === (c.col.panel || 0));
        if (existing) { existing.officialNames = (existing.officialNames || []).concat(c.info.value); }
        else previous.assignments.push({
          column: c.col.label, panel: c.col.panel || 0, time: previous.time, timeSource: previous.timeSource,
          kind: c.col.kind, resourceNumber: c.col.number ?? null, officialRefs: [], officialGroup: null,
          officialNames: [c.info.value], round: null, tie: null, matchup: null,
          locator: { page: page.page, bbox: [c.item.x, c.item.y, c.item.x + c.item.w, c.item.y + c.item.h] }
        });
        coverage.emitted++;
      }
      continue;
    }

    const block = { time, timeSource, derivedTime: timeSource === 'carried', assignments: [] };
    for (const c of officials) {
      const k = panelOf(c);
      const p = pending.get(c.col.id) || {};
      block.assignments.push({
        column: c.col.label,
        panel: k,                                // independent grid on the same page
        time: timeFor(k),
        timeSource: sourceFor(k),
        kind: c.col.kind,                        // resource or duty
        resourceNumber: c.col.number ?? null,
        officialRefs: c.info.numbers || [],
        // Position inside the cell is the role: first the umpire, then the
        // assistant. A third entry has no documented meaning, so it is left
        // without a role rather than guessed at.
        // Position means a role only inside a resource column. In a reserve or
        // call-area column the officials are a shift, and calling the first of
        // them an umpire would state something the document does not say.
        officialRoles: c.col.kind === 'resource'
          ? (c.info.numbers || []).map((_, k) => ROLE_BY_POSITION[k] ?? null)
          : (c.info.numbers || []).map(() => null),
        dutyKind: c.col.dutyKind ?? null,
        dutyScope: c.col.scope ?? null,
        // A crew of three only rotates in a team tie, and a tie is what the
        // document shows above the cell. Three officials without one is
        // reported rather than assumed.
        // A team tie is established either by the operator's choice of
        // competition or by the tie the document prints above the cell. Where
        // the operator says the event is individual, a crew of three is not
        // turned into a rotation on the strength of a printed tie alone.
        crewRotation: c.col.kind === 'resource' && (c.info.numbers || []).length === 3
          && teamEvent !== false && (teamEvent === true || !!p.tie)
          ? TEAM_TIE_CREW_ROTATION : null,
        officialGroup: c.info.type === 'group' ? c.info.value : null,
        officialNames: c.info.type === 'name' ? [c.info.value] : null,
        round: p.round ?? null,
        tie: p.tie ?? null,
        matchup: p.matchup ?? null,
        identityLocator: p.tieLocator || p.matchupLocator || p.roundLocator || null,
        locator: { page: page.page, bbox: [c.item.x, c.item.y, c.item.x + c.item.w, c.item.y + c.item.h] }
      });
      // The operator says one thing and the document shows another: neither is
      // overruled quietly, the disagreement is reported for a person to settle.
      if (teamEvent === false && p.tie) {
        issues.push({ code: 'DECLARED_INDIVIDUAL_BUT_TIE_PRINTED',
                      message: `${c.col.label}: the competition was declared individual, yet the document prints the tie ${p.tie}` });
      }
      if (c.col.kind === 'resource' && (c.info.numbers || []).length === 3 && !p.tie && teamEvent !== true) {
        issues.push({ code: 'THREE_OFFICIALS_WITHOUT_TEAM_TIE',
                      message: `${c.col.label}: a crew of three implies a team tie, which neither the cell nor the declared competition states` });
      }
      if (c.col.kind === 'resource' && (c.info.numbers || []).length > 3) {
        issues.push({ code: 'CREW_LARGER_THAN_THREE',
                      message: `${c.col.label}: ${c.info.numbers.length} officials in one cell, no role convention covers this` });
      }
      coverage.emitted++;
      pending.delete(c.col.id);
    }
    blocks.push(block);
    lastEmitRow = i;
    for (const c of officials) timeFresh.set(panelOf(c), false);
  }
  return { page: page.page, header: headerY === null ? null : { y: headerY }, columns: grid, blocks, roster, coverage, issues };
}

export function extractDocument(pages, options = {}) {
  const run = opts => {
    const out = [];
    let carriedColumns = null;
    for (const p of pages) {
      const r = extractPage(p, { ...opts, carriedColumns });
      if (r.columns && r.columns.length) carriedColumns = r.columns;
      out.push(r);
    }
    return out;
  };
  let results = run(options);
  // A document that names no official by number is read a second time with the
  // names in its cells taken as the officials themselves.
  if (options.namesAsOfficials === undefined) {
    const numeric = results.reduce((a, r) => a + r.blocks.reduce((b, k) => b + k.assignments.length, 0), 0);
    if (numeric === 0) {
      const second = run({ ...options, namesAsOfficials: true });
      const named = second.reduce((a, r) => a + r.blocks.reduce((b, k) => b + k.assignments.length, 0), 0);
      if (named > 0) results = second;
    }
  }
  const coverage = { observed: 0, emitted: 0, ignored: 0, unresolved: 0, sections: [] };
  for (const r of results) {
    for (const k of ['observed', 'emitted', 'ignored', 'unresolved']) coverage[k] += r.coverage[k];
    coverage.sections.push({ document: 'doc1', section: `page-${r.page}`, ...r.coverage });
  }
  return {
    pages: results,
    coverage,
    issues: results.flatMap(r => r.issues),
    blocks: results.flatMap(r => r.blocks.map(b => ({ ...b, page: r.page })))
  };
}
