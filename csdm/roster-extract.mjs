'use strict';
// CSDM S4 — roster reader.
//
// Umpire schedules identify officials by a reference number and carry the
// number-to-person list somewhere else: beside the grid, below it, on a later
// page, or in a separate document. This module reads that list wherever it
// sits, so assignments can name people instead of integers.
//
// It resolves nothing against the database and proposes no identity: a roster
// entry is what the document states, with its location kept as evidence.

const RE = {
  index:  /^\d{1,3}$/,
  assoc:  /^[A-Z]{3}$/,
  letters:/[A-Za-z]{2,}/,
  header: /^(?:NO|No\.?|N|#|Name|Names|Asso|Assoc|Association|ASS|Gender|Status|Group|Umpire(?:\s+List)?|Umpires)$/i
};

// One pass per row, left to right. A bare number opens an entry, the text after
// it accumulates as a name, and a three-letter association closes it. A second
// number arriving before the association means the first was a grid cell, not a
// roster index, so the attempt is dropped rather than guessed at.
export function readRosterRow(row, page) {
  const entries = [];
  let open = null;
  let closed = null;                  // the entry just finished, still collecting its trailing columns
  const drop = [];
  for (const item of row.items) {
    const t = item.text;
    if (RE.header.test(t)) { if (open) { drop.push(open); open = null; } closed = null; continue; }
    if (RE.index.test(t)) {
      if (open) drop.push(open);
      closed = null;
      open = { ref: Number(t), parts: [], assoc: null, extras: [], locator: { page, bbox: [item.x, item.y, item.x + item.w, item.y + item.h] } };
      continue;
    }
    // Columns printed after the association — gender, status, group letter —
    // still belong to the entry that was just closed.
    if (!open && closed) { closed.extras.push({ text: t, x: item.x }); continue; }
    if (!open) continue;
    if (RE.assoc.test(t) && open.parts.length) { open.assoc = t; entries.push(open); closed = open; open = null; continue; }
    if (RE.letters.test(t)) { open.parts.push(t); continue; }
    // digits mixed with punctuation, single letters, group codes: not a name
    open.extras.push({ text: t, x: item.x });
  }
  if (open) drop.push(open);
  return { entries, dropped: drop.length };
}

// Several issuers roster officials into lettered groups and then print the
// letter in the schedule instead of the numbers. The letter is a trailing
// column of the roster, so the mapping is read from the same document.
export function groupIndex(roster) {
  const groups = new Map();
  for (const [ref, entry] of roster.entries) {
    // Gender is also printed as a single capital letter, so position decides:
    // the group is the rightmost such column, gender and status sit left of it.
    const letters = (entry.extras || []).filter(e => /^[A-Z]$/.test(e.text));
    if (!letters.length) continue;
    const letter = letters.reduce((a, b) => (b.x > a.x ? b : a)).text;
    if (!groups.has(letter)) groups.set(letter, []);
    if (!groups.get(letter).includes(ref)) groups.get(letter).push(ref);
  }
  for (const list of groups.values()) list.sort((a, b) => a - b);
  return groups;
}

export function readRoster(pages, options = {}) {
  const tol = options.rowTolerance ?? 3;
  const byRef = new Map();
  const duplicates = [];
  let dropped = 0, rows = 0;

  for (const page of pages) {
    const sorted = [...page.items].sort((a, b) => a.y - b.y || a.x - b.x);
    const grouped = [];
    for (const it of sorted) {
      const last = grouped[grouped.length - 1];
      if (last && Math.abs(last.y - it.y) <= tol) last.items.push(it);
      else grouped.push({ y: it.y, items: [it] });
    }
    for (const r of grouped) r.items.sort((a, b) => a.x - b.x);
    for (const row of grouped) {
      rows++;
      const { entries, dropped: d } = readRosterRow(row, page.page);
      dropped += d;
      for (const e of entries) {
        const name = e.parts.join(' ').replace(/\s+/g, ' ').trim();
        const entry = { ref: e.ref, name, association: e.assoc, extras: e.extras, locator: e.locator };
        const existing = byRef.get(e.ref);
        if (!existing) byRef.set(e.ref, entry);
        else if (existing.name !== entry.name || existing.association !== entry.association) {
          duplicates.push({ ref: e.ref, first: existing, second: entry });
        }
      }
    }
  }

  const refs = [...byRef.keys()].sort((a, b) => a - b);
  const gaps = [];
  if (refs.length) {
    for (let n = refs[0]; n < refs[refs.length - 1]; n++) if (!byRef.has(n)) gaps.push(n);
  }
  const issues = [];
  for (const d of duplicates) {
    issues.push({ code: 'ROSTER_REF_CONFLICT', message: `reference ${d.ref} names both "${d.first.name}" and "${d.second.name}"` });
  }
  if (gaps.length) issues.push({ code: 'ROSTER_GAPS', message: `no entry for reference ${gaps.slice(0, 12).join(', ')}${gaps.length > 12 ? '…' : ''}` });

  const result = { entries: byRef, count: byRef.size, range: refs.length ? [refs[0], refs[refs.length - 1]] : null, gaps, duplicates, droppedCandidates: dropped, rows, issues };
  result.groups = groupIndex(result);
  return result;
}

// Attaches people to the references an assignment carries. An unknown reference
// is reported, never invented and never silently dropped: the assignment stays,
// with that position marked unresolved.
export function linkAssignments(blocks, roster) {
  let resolved = 0, unresolved = 0, stated = 0;
  const missing = new Map();
  for (const block of blocks) {
    for (const a of block.assignments) {
      // Some forms print the official's name on the same line as the
      // reference. There the document has already said who this is, and a
      // roster read from that same document is a reading of these very rows:
      // letting it overwrite them replaced names with the role glued to the
      // name. What a document states about itself is not improved by guessing.
      if (Array.isArray(a.officials) && a.officials.some(o => o.source === 'document')) {
        stated += a.officials.length;
        continue;
      }
      // A lettered group resolves to the officials the roster puts in it.
      if (a.officialGroup && roster.groups && roster.groups.has(a.officialGroup)) {
        a.officialRefs = roster.groups.get(a.officialGroup);
      }
      a.officials = a.officialRefs.map(ref => {
        const e = roster.entries.get(ref);
        if (e) { resolved++; return { ref, name: e.name, association: e.association, source: 'roster', locator: e.locator }; }
        unresolved++;
        missing.set(ref, (missing.get(ref) || 0) + 1);
        return { ref, name: null, association: null, source: 'unresolved' };
      });
    }
  }
  const issues = [...missing.entries()]
    .sort((a, b) => b[1] - a[1])
    .map(([ref, n]) => ({ code: 'OFFICIAL_REF_NOT_IN_ROSTER', message: `reference ${ref} used ${n} time(s), absent from the roster` }));
  return { resolved, unresolved, stated, missing, issues };
}
