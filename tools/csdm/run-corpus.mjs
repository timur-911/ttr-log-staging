'use strict';
// Runs the grid extractor over a folder of schedules and prints a coverage
// table. Nothing is written and no database is touched.
//
//   node tools/csdm/run-corpus.mjs <folder>
//
// The corpus itself is not part of this repository: real schedules carry the
// names of officials. Keep them outside the working tree.

import { pageItems } from './pdf-items.mjs';
import { extractDocument } from '../../csdm/grid-extract.mjs';
import fs from 'fs';
import path from 'path';

const dir = process.argv[2];
if (!dir) { console.error('usage: run-corpus.mjs <folder with PDFs>'); process.exit(2); }

const files = [];
(function walk(d) {
  for (const e of fs.readdirSync(d, { withFileTypes: true })) {
    const p = path.join(d, e.name);
    if (e.isDirectory()) walk(p);
    else if (e.name.toLowerCase().endsWith('.pdf')) files.push(p);
  }
})(dir);
files.sort();

const totals = { observed: 0, emitted: 0, ignored: 0, unresolved: 0 };
const timeSources = { row: 0, block: 0, carried: 0 };
let blocks = 0, withAssignments = 0;

console.log(`${'document'.padEnd(44)}${'cols'.padStart(5)}${'assign'.padStart(7)}${'seen'.padStart(7)}${'read'.padStart(7)}${'skip'.padStart(6)}${'UNREAD'.padStart(8)}`);
console.log('-'.repeat(84));
for (const f of files) {
  let r;
  try { r = extractDocument(await pageItems(f)); }
  catch (e) { console.log(`${path.basename(f).slice(0, 42).padEnd(44)}  FAILED ${e.message.slice(0, 40)}`); continue; }
  const cols = r.pages.reduce((a, p) => a + p.columns.length, 0);
  const asg = r.blocks.reduce((a, b) => a + b.assignments.length, 0);
  for (const k of Object.keys(totals)) totals[k] += r.coverage[k];
  for (const b of r.blocks) timeSources[b.timeSource] = (timeSources[b.timeSource] || 0) + 1;
  blocks += r.blocks.length;
  if (asg > 0) withAssignments++;
  const c = r.coverage;
  console.log(`${path.basename(f).slice(0, 42).padEnd(44)}${String(cols).padStart(5)}${String(asg).padStart(7)}${String(c.observed).padStart(7)}${String(c.emitted).padStart(7)}${String(c.ignored).padStart(6)}${String(c.unresolved).padStart(8)}`);
}
console.log('-'.repeat(84));
console.log(`documents yielding assignments: ${withAssignments}/${files.length}, session blocks: ${blocks}`);
console.log(`coverage: seen ${totals.observed}, read ${totals.emitted}, skipped ${totals.ignored}, unread ${totals.unresolved}`);
console.log(`session time stated on its own row ${timeSources.row}, on an adjacent row ${timeSources.block}, carried from an earlier block ${timeSources.carried}`);
