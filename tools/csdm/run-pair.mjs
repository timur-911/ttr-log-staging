'use strict';
// Reads a schedule together with a roster that the operator declares belongs to
// it, and reports how far the pair resolves.
//
//   node tools/csdm/run-pair.mjs <schedule.pdf> <roster.pdf> [more rosters…]
//
// The pairing is explicit on purpose. Reference numbers are only comparable
// inside one competition, so rosters are never merged across documents by
// guesswork: the operator states which documents belong together, and this tool
// reports what follows from that statement.

import { pageItems } from './pdf-items.mjs';
import { extractDocument } from '../../csdm/grid-extract.mjs';
import { readRoster, linkAssignments, groupIndex } from '../../csdm/roster-extract.mjs';
import path from 'path';

const [schedulePath, ...rosterPaths] = process.argv.slice(2);
if (!schedulePath) { console.error('usage: run-pair.mjs <schedule.pdf> [roster.pdf …]'); process.exit(2); }

const schedulePages = await pageItems(schedulePath);
const doc = extractDocument(schedulePages);

const own = readRoster(schedulePages);
console.log(`schedule : ${path.basename(schedulePath)}`);
console.log(`           ${doc.blocks.length} session blocks, ${doc.blocks.reduce((a, b) => a + b.assignments.length, 0)} assignment cells`);
console.log(`           roster inside the schedule: ${own.count} entries`);

const before = linkAssignments(doc.blocks, own);
console.log(`           resolved from its own roster: ${before.resolved}, unresolved ${before.unresolved}`);

if (!rosterPaths.length) process.exit(0);

// Merge the declared rosters on top of whatever the schedule carried itself.
const merged = { entries: new Map(own.entries) };
const conflicts = [];
for (const rp of rosterPaths) {
  const r = readRoster(await pageItems(rp));
  console.log(`roster   : ${path.basename(rp)} — ${r.count} entries, references ${r.range ? r.range.join('–') : '—'}`);
  for (const [ref, entry] of r.entries) {
    const existing = merged.entries.get(ref);
    if (existing && (existing.name !== entry.name || existing.association !== entry.association)) {
      conflicts.push({ ref, first: existing, second: entry });
      continue;                       // a disputed reference is left unresolved, not overwritten
    }
    if (!existing) merged.entries.set(ref, entry);
  }
}
for (const c of conflicts) {
  console.log(`  CONFLICT reference ${c.ref}: "${c.first.name}" (${c.first.association}) vs "${c.second.name}" (${c.second.association}) — left unresolved`);
}

// Lettered groups are rebuilt over the merged entries, so a schedule that names
// groups resolves through a roster supplied separately.
merged.groups = groupIndex(merged);
if (merged.groups.size) console.log(`           lettered groups: ${merged.groups.size}`);

const after = linkAssignments(doc.blocks, merged);
console.log(`result   : resolved ${after.resolved}, unresolved ${after.unresolved}`);
for (const i of after.issues.slice(0, 5)) console.log(`  ${i.code}: ${i.message}`);

const sample = doc.blocks.find(b => b.assignments.some(a => a.officials && a.officials.some(o => o.name)));
if (sample) {
  const a = sample.assignments.find(x => x.officials.some(o => o.name));
  console.log(`sample   : ${sample.time} ${a.column} ${a.tie || a.round || ''} → ${a.officials.map(o => o.name ? `${o.name} (${o.association})` : `#${o.ref} unresolved`).join(', ')}`);
}
