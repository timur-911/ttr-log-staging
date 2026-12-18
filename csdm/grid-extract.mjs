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
  duty:     /^(?:CA|Call\s*Area|RES|Re\.?|Reserve\s*\d*|R)$/i,
  timeCol:  /^(?:Start(?:\s*Time)?|End(?:\s*Time)?|Time)$/i,
  time:     /^(\d{1,2}):(\d{2})$/,
  officials:/^\d{1,3}(?:\s*[,+]\s*\d{1,3})*$/,
  tie:      /^[A-Z]{3}\s?-\s?[A-Z]{3}$/,
  round:    /^(?:MS|WS|MD|WD|XD|BS|GS|BD|GD|XT|MT|WT|U\d{2})\s*(?:R\s?\d{1,3}|QF|SF|Q-?F|S-?F|F|Final|Round|Rd|KO(?:\s?\d{1,2}\s?-\s?\d{1,2})?|Prog(?:\s?KO)?|Stg\s?\d*|Stage\s?\d*|Group\s?[A-Z]?|1\/\d+|\(\d+\/\d+\))$/i,
  stageOnly:/^(?:R\s?\d{1,3}|QF|SF|Q-?F|S-?F|Final|KO\s?\d{1,2}\s?-\s?\d{1,2}|\(\d+\/\d+\))$/i,
  empty:    /^(?:x|X|-|–|—|\.|·|\*|o|O)$/,
  marker:   /^(?:Break|Lunch|END\s+OF\s+DAY|End\s+of\s+Day(?:\s+\d+)?|Reserve|Rest|Presentation)$/i,
  code:     /^[A-Z]{2,4}$/,
  name:     /[A-Za-z]{3,}/,
  matchup:  /\svs\.?\s/i,
  assoc:    /^[A-Z]{3}$/,
  rosterRow:/^(\d{1,3})$/
};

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

// The header row is the one naming the most resources. Ties go to the upper row,
// because a document repeating its header on continuation pages should anchor on
// the first occurrence.
export function findHeader(rows) {
  let best = null;
  rows.forEach((row, index) => {
    const tables = row.items.filter(i => RE.table.test(i.text));
    const others = row.items.filter(i => RE.duty.test(i.text) || RE.timeCol.test(i.text));
    // One resource column is a real layout (a single-table final), provided the
    // row also names a time or duty column and is therefore a header, not data.
    const isHeader = tables.length >= 2 || (tables.length === 1 && others.length >= 1);
    if (isHeader && (!best || tables.length > best.tables.length)) {
      best = { index, row, tables };
    }
  });
  return best;
}

export function columnsFrom(header) {
  const cols = [];
  for (const item of header.row.items) {
    if (RE.table.test(item.text)) {
      cols.push({ kind: 'resource', label: item.text, number: Number(item.text.match(RE.table)[1]), x: item.x });
    } else if (RE.duty.test(item.text)) {
      cols.push({ kind: 'duty', label: item.text, x: item.x });
    } else if (RE.timeCol.test(item.text)) {
      cols.push({ kind: 'time', label: item.text, x: item.x });
    }
  }
  cols.sort((a, b) => a.x - b.x);
  // A cell is centred under its header, so the anchor is widened to the midpoint
  // between neighbours rather than matched exactly.
  const grid = cols.filter(c => c.kind !== 'time');
  grid.forEach((c, i) => {
    const prev = grid[i - 1], next = grid[i + 1];
    c.left  = prev ? (prev.x + c.x) / 2 : c.x - 40;
    c.right = next ? (c.x + next.x) / 2 : c.x + 60;
  });
  return { all: cols, grid, gridLeft: grid.length ? grid[0].left : Infinity };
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
    return { type: 'officials', numbers: text.split(/[,+]/).map(s => Number(s.trim())).filter(n => Number.isFinite(n)) };
  }
  if (RE.tie.test(text))       return { type: 'tie', value: text.replace(/\s/g, '') };
  if (RE.round.test(text))     return { type: 'round', value: text.replace(/\s+/g, ' ') };
  if (RE.stageOnly.test(text)) return { type: 'round', value: text.replace(/\s+/g, ' ') };
  if (RE.time.test(text))      return { type: 'time', value: text };
  if (RE.matchup.test(text))   return { type: 'matchup', value: text };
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
    return extractWithColumns(page, rows, -1, options.carriedColumns, true);
  }
  if (!header) {
    return { page: page.page, header: null, columns: [], blocks: [], roster: [],
             coverage: { observed: page.items.length, emitted: 0, ignored: 0, unresolved: page.items.length },
             issues: [{ code: 'NO_HEADER_ROW', message: 'no row names a resource column' }] };
  }
  const { grid } = columnsFrom(header);
  return extractWithColumns(page, rows, header.index, grid, false, header.row.y);
}

function extractWithColumns(page, rows, headerIndex, grid, carried, headerY = null) {
  const coverage = { observed: 0, emitted: 0, ignored: 0, unresolved: 0 };
  const issues = carried ? [{ code: 'HEADER_CARRIED_FORWARD', message: 'continuation page uses the previous page columns' }] : [];
  const gridLeft = grid.length ? grid[0].left : Infinity;
  const pending = new Map();          // column label -> { round, tie, matchup }
  let lastTime = null;
  let timeFresh = false;              // a time has been read since the last block was emitted
  const blocks = [];
  const roster = [];

  for (let i = headerIndex + 1; i < rows.length; i++) {
    const row = rows[i];
    const cells = [];
    let rowTime = null;

    for (const item of row.items) {
      coverage.observed++;
      const info = classify(item.text);

      if (item.x < gridLeft) {                       // left of the grid: times and labels
        if (info.type === 'time') { rowTime = rowTime || info.value; coverage.emitted++; }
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

    const officials = cells.filter(c => c.info.type === 'officials');
    for (const c of cells) {
      if (c.info.type === 'officials') continue;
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
      const p = pending.get(c.col.label) || {};
      if (c.info.type === 'tie')     p.tie = c.info.value;
      if (c.info.type === 'round')   p.round = c.info.value;
      if (c.info.type === 'matchup') p.matchup = c.info.value;
      if (c.info.type === 'time')    rowTime = rowTime || c.info.value;
      pending.set(c.col.label, p);
      coverage.emitted++;
    }

    // A time standing on its own row, between the match row and the officials
    // row, must survive to the row that needs it.
    if (rowTime) { lastTime = rowTime; timeFresh = true; }
    if (!officials.length) continue;

    const time = rowTime || lastTime;
    // Stated on this row, stated on an adjacent row of the same block, or
    // carried from an earlier block — only the last of these is an inference.
    const timeSource = rowTime ? 'row' : (timeFresh ? 'block' : 'carried');
    if (!time) issues.push({ code: 'SESSION_TIME_MISSING', message: `row at y=${Math.round(row.y)} carries officials with no time` });

    const block = { time, timeSource, derivedTime: timeSource === 'carried', assignments: [] };
    for (const c of officials) {
      const p = pending.get(c.col.label) || {};
      block.assignments.push({
        column: c.col.label,
        kind: c.col.kind,                        // resource or duty
        resourceNumber: c.col.number ?? null,
        officialRefs: c.info.numbers,
        round: p.round ?? null,
        tie: p.tie ?? null,
        matchup: p.matchup ?? null,
        locator: { page: page.page, bbox: [c.item.x, c.item.y, c.item.x + c.item.w, c.item.y + c.item.h] }
      });
      coverage.emitted++;
      pending.delete(c.col.label);
    }
    blocks.push(block);
    timeFresh = false;
  }
  return { page: page.page, header: headerY === null ? null : { y: headerY }, columns: grid, blocks, roster, coverage, issues };
}

export function extractDocument(pages, options = {}) {
  const results = [];
  let carriedColumns = null;
  for (const p of pages) {
    const r = extractPage(p, { ...options, carriedColumns });
    if (r.columns && r.columns.length) carriedColumns = r.columns;
    results.push(r);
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
