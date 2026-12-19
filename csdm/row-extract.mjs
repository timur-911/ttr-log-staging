'use strict';
// CSDM S4 — the row-per-official schedule.
//
// A second printed form of the same information. Where the session grid puts
// resources across the top and crews in the cells, this form puts one official
// on each row and the fields in columns:
//
//   Time | Table | ID | U/AU | Umpire | Ass. | Match
//
// The differences that matter:
//   * the role is printed, so it is read rather than inferred from position;
//   * the official's reference number and name are both printed, so the
//     document names people without a roster;
//   * time and table are printed once per match, on the first of its rows, and
//     the rows that follow belong to the same duty;
//   * the match is identified by one value per row, which together name the two
//     sides.
//
// Output is the same assignment shape the grid reader emits, so the envelope
// builder, the coverage ledger and the preview all work unchanged.

export const ROW_FIELDS = ['time', 'resource', 'ref', 'role', 'name', 'association', 'match'];

const RE = {
  time: /^\d{1,2}[:.]\d{2}$/,
  ref: /^\d{1,3}$/,
  role: /^(U|AU|RES|R)\.?$/i,
  association: /^[A-Z]{3}$/,
  // A printed blank. These documents fill empty rows with placeholder glyphs
  // rather than leaving them out, and a row of them is not an assignment.
  blank: /^[ox.\-–—·*_]$/i,
  header: {
    time: /^(time|start|start\s*time)$/i,
    resource: /^(table|court|tbl|table\s*no\.?)$/i,
    ref: /^(id|no\.?|num|ref|reference)$/i,
    role: /^(u|au|role|duty|function)$/i,
    name: /^(umpire|umpires|name|official|officials)$/i,
    association: /^(ass\.?|assoc\.?|association|nat\.?|nation|country)$/i,
    match: /^(match|matches|tie|fixture|event)$/i
  }
};

// The header may be split over two lines: "U" above "AU" is one column, not two.
export function findRowHeader(rows) {
  for (let i = 0; i < rows.length; i++) {
    const hits = new Map();
    for (const it of rows[i].items) {
      for (const [field, re] of Object.entries(RE.header)) {
        if (re.test(it.text) && !hits.has(field)) hits.set(field, it);
      }
    }
    // A time or resource column plus a name column plus one more field is
    // enough to tell this form apart from prose that happens to say "match".
    const strong = (hits.has('time') || hits.has('resource')) && hits.has('name');
    if (strong && hits.size >= 3) return { index: i, hits };
  }
  return null;
}

// Column boundaries sit halfway between neighbouring headings. Fixed widths
// cost the grid reader a whole column of umpires once already.
export function rowColumns(hits) {
  const cols = [...hits.entries()]
    .map(([field, it]) => ({ field, x: it.x, w: it.w }))
    .sort((a, b) => a.x - b.x);
  return cols.map((c, i) => {
    const prev = cols[i - 1], next = cols[i + 1];
    return {
      field: c.field,
      from: prev ? (prev.x + prev.w + c.x) / 2 : c.x - 24,
      to: next ? (c.x + c.w + next.x) / 2 : c.x + c.w + 90
    };
  });
}

function cellsOf(row, columns) {
  const cells = new Map();
  const spare = [];
  for (const it of row.items) {
    const col = columns.find(c => it.x >= c.from && it.x < c.to);
    if (!col) { spare.push(it); continue; }
    const seen = cells.get(col.field);
    // A name arrives in pieces — "FURUYA" then "Midori" — and the pieces belong
    // to one value in the order they were printed.
    if (seen) { seen.text += ' ' + it.text; seen.items.push(it); }
    else cells.set(col.field, { text: it.text, items: [it], x: it.x });
  }
  return { cells, spare };
}

// One value per row. Two associations name the two sides of the match, and a
// match between two players of one association reads as that association twice
// — collapsing it would lose half the statement. A value repeated on every row
// that is not an association is the match's own label, not a side.
export function tieOf(sides) {
  if (sides.length < 2) return null;
  const all = new Set(sides);
  if (all.size === 1 && !RE.association.test(sides[0])) return sides[0];
  return sides.join('-');
}

const isBlank = cell => !cell || cell.items.every(i => RE.blank.test(i.text));
const value = cell => (isBlank(cell) ? null : cell.text.trim());

export function readRowPage(page, options = {}) {
  const tol = options.tol ?? 3;
  const rows = [];
  for (const it of [...page.items].sort((a, b) => a.y - b.y || a.x - b.x)) {
    const r = rows.find(r => Math.abs(r.y - it.y) <= tol);
    if (r) r.items.push(it); else rows.push({ y: it.y, items: [it] });
  }

  const header = findRowHeader(rows);
  const coverage = { observed: page.items.length, emitted: 0, ignored: 0, unresolved: 0 };
  if (!header) {
    coverage.unresolved = page.items.length;
    return { page: page.page, columns: null, blocks: [], coverage,
             issues: [{ code: 'NO_HEADER_ROW', message: `page ${page.page}: no row-per-official header was found` }] };
  }

  const columns = rowColumns(header.hits);
  const issues = [];
  const blocks = [];
  let open = null;                       // the duty the following rows belong to

  // Everything at or above the header is title and heading: recognised, set
  // aside, and counted as such rather than quietly dropped.
  for (let i = 0; i <= header.index; i++) coverage.ignored += rows[i].items.length;

  const close = () => {
    if (!open) return;
    if (open.officials.length) blocks.push(open.block);
    else coverage.ignored += open.counted;
    open = null;
  };

  for (let i = header.index + 1; i < rows.length; i++) {
    const row = rows[i];
    const { cells, spare } = cellsOf(row, columns);
    coverage.unresolved += spare.length;

    const time = value(cells.get('time'));
    const resource = value(cells.get('resource'));
    const ref = value(cells.get('ref'));
    const role = value(cells.get('role'));
    const name = value(cells.get('name'));
    const association = value(cells.get('association'));
    const match = value(cells.get('match'));
    const counted = row.items.length - spare.length;

    // A printed blank row: every cell a placeholder. It separates matches and
    // asserts nothing.
    if (!ref && !name && !time && !resource) { coverage.ignored += counted; continue; }

    if (time || resource) {
      close();
      const number = resource && /^\d+$/.test(resource) ? resource : null;
      open = {
        counted: 0,
        officials: [],
        sides: [],
        block: {
          time: time || null,
          timeSource: time ? 'row' : null,
          derivedTime: false,
          assignments: []
        },
        identity: {
          column: resource ? (number ? `Table ${number}` : resource) : 'unstated',
          number,
          locator: { page: page.page, bbox: [row.items[0].x, row.items[0].y, row.items[0].x + row.items[0].w, row.items[0].y + row.items[0].h] }
        }
      };
      if (!time) issues.push({ code: 'SESSION_TIME_MISSING', message: `${open.identity.column} on page ${page.page}: no start time is printed for this duty` });
      if (!resource) issues.push({ code: 'RESOURCE_NOT_STATED', message: `page ${page.page}, row at ${Math.round(row.y)}: a duty begins without a table or court` });
    }

    if (!open) { coverage.unresolved += counted; continue; }
    open.counted += counted;

    if (!ref && !name) { coverage.ignored += counted; continue; }

    // A role column that reads neither U nor AU is left without a role rather
    // than guessed at: the document is the authority here, not the order.
    let roleCode = null;
    if (role) {
      if (RE.role.test(role)) roleCode = role.replace('.', '').toUpperCase().replace(/^R$/, 'RES');
      else issues.push({ code: 'ROLE_NOT_RECOGNISED', message: `page ${page.page}: the role column reads "${role}", which is not a role this reader knows` });
    }
    if (ref && !RE.ref.test(ref)) {
      issues.push({ code: 'UNREADABLE_CELL', message: `page ${page.page}: the reference column reads "${ref}"` });
    }
    if (association && !RE.association.test(association)) {
      issues.push({ code: 'UNREADABLE_CELL', message: `page ${page.page}: the association column reads "${association}"` });
    }

    open.officials.push({
      ref: ref && RE.ref.test(ref) ? Number(ref) : null,
      name: name || null,
      association: association && RE.association.test(association) ? association : null,
      role: roleCode
    });
    if (match) open.sides.push(match);
    coverage.emitted += counted;

    // The duty is rebuilt from every row read so far, so the block is complete
    // whether the match has two rows or three.
    const o = open.officials;
    open.block.assignments = [{
      column: open.identity.column,
      panel: 0,
      time: open.block.time,
      timeSource: open.block.timeSource,
      kind: 'resource',
      resourceNumber: open.identity.number,
      officialRefs: o.map(x => x.ref).filter(x => x !== null),
      officialRoles: o.filter(x => x.ref !== null || x.name).map(x => x.role),
      officialNames: o.every(x => x.ref === null) ? o.map(x => x.name).filter(Boolean) : [],
      officials: o.filter(x => x.ref !== null).map(x => ({ ref: x.ref, name: x.name, association: x.association, source: 'document' })),
      dutyKind: null,
      dutyScope: null,
      tie: tieOf(open.sides),
      round: null,
      crewRotation: null,
      officialGroup: null,
      locator: open.identity.locator,
      identityLocator: open.identity.locator
    }];
  }
  close();

  return { page: page.page, columns, blocks, coverage, issues };
}

export function readRowSchedule(pages, options = {}) {
  const results = pages.map(p => readRowPage(p, options));
  const coverage = { observed: 0, emitted: 0, ignored: 0, unresolved: 0, sections: [] };
  for (const r of results) {
    for (const k of ['observed', 'emitted', 'ignored', 'unresolved']) coverage[k] += r.coverage[k];
    coverage.sections.push({ document: 'doc1', section: `page-${r.page}`, ...r.coverage });
  }
  const blocks = results.flatMap(r => r.blocks.map(b => ({ ...b, page: r.page })));

  // Two crews printed on one table at one time is a contradiction in the
  // document itself. It is reported, not resolved: only the referee knows which
  // line is the typing error.
  const issues = results.flatMap(r => r.issues);
  const seen = new Map();
  for (const b of blocks) {
    for (const a of b.assignments) {
      if (!a.time || !a.resourceNumber) continue;
      const key = `${a.time} ${a.column}`;
      if (seen.has(key)) {
        issues.push({ code: 'RESOURCE_DOUBLE_BOOKED',
                      message: `${a.column} at ${a.time} carries two crews in this document` });
      } else seen.set(key, a);
    }
  }
  return { pages: results, coverage, issues, blocks };
}
