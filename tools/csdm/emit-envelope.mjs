'use strict';
// Reads a schedule and prints the CSDM interchange envelope for it.
//
//   node tools/csdm/emit-envelope.mjs <schedule.pdf> --competition <id> \
//        --date 2026-12-19 [--roster <roster.pdf>] [--source-type COMBINED_SCHEDULE] [--out out.json]
//
// Scope is declared by the operator, never inferred: which competition the batch
// targets and which dates it covers are statements a person makes, and the
// envelope records them as such.

import { pageItems } from './pdf-items.mjs';
import { readSchedule } from '../../csdm/read-schedule.mjs';
import { readRoster, linkAssignments, groupIndex } from '../../csdm/roster-extract.mjs';
import { buildEnvelope } from '../../csdm/envelope.mjs';
import { loadCompetitions, isTeamEvent, usesVideoReview } from '../../csdm/competitions.mjs';
import { createHash } from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';

const args = process.argv.slice(2);
const flag = name => { const i = args.indexOf(`--${name}`); return i >= 0 ? args[i + 1] : null; };
const file = args.find(a => !a.startsWith('--') && args[args.indexOf(a) - 1] !== undefined ? !args[args.indexOf(a) - 1].startsWith('--') || args.indexOf(a) === 0 : true);
const schedulePath = args[0];
if (!schedulePath || schedulePath.startsWith('--')) { console.error('usage: emit-envelope.mjs <schedule.pdf> --competition <id> --date <YYYY-MM-DD>'); process.exit(2); }

// The operator chooses the competition from the reviewed list; its event type
// decides how a crew of three is read, and its dates are available for scope.
const catalogue = loadCompetitions(JSON.parse(fs.readFileSync(new URL('../../csdm/competitions.json', import.meta.url), 'utf8')));
const chosen = flag('competition') ? catalogue.get(flag('competition')) : null;
if (flag('competition') && !chosen) {
  const near = catalogue.find(flag('competition')).map(c => c.key);
  console.error(`unknown competition "${flag('competition')}"${near.length ? `; did you mean ${near.join(', ')}` : ''}`);
  console.error(`the list was last checked ${catalogue.checked}; add the event there rather than typing it here`);
  process.exit(2);
}
if (args.includes('--list')) { for (const c of catalogue.all) console.log(`${c.key}\t${c.event_type}\t${c.name}`); process.exit(0); }

const pages = await pageItems(schedulePath);
const extraction = readSchedule(pages, { teamEvent: isTeamEvent(chosen), videoReview: usesVideoReview(chosen) });

let roster = readRoster(pages);
const rosterPath = flag('roster');
if (rosterPath) {
  const extra = readRoster(await pageItems(rosterPath));
  for (const [ref, entry] of extra.entries) if (!roster.entries.has(ref)) roster.entries.set(ref, entry);
  roster.groups = groupIndex(roster);
}
linkAssignments(extraction.blocks, roster);

const envelope = buildEnvelope({
  extraction,
  roster,
  competitionId: chosen ? chosen.key : (flag('competition') || null),
  competitionProfile: chosen,
  dates: flag('date') ? [flag('date')] : null,
  allDates: args.includes('--all-dates'),
  coverageMode: flag('coverage-mode') || 'PATCH',
  baseRevision: Number(flag('base-revision') || 0),
  sourceDocument: {
    localId: 'doc1',
    mediaType: 'application/pdf',
    sha256: createHash('sha256').update(fs.readFileSync(schedulePath)).digest('hex'),
    sourceType: flag('source-type') || 'OFFICIAL_ASSIGNMENTS',
    issuer: flag('issuer') || undefined
  }
});

const out = flag('out');
const text = JSON.stringify(envelope, null, 2);
if (out) { fs.writeFileSync(out, text); console.error(`${path.basename(schedulePath)}: ${envelope.candidates.length} candidates → ${out}`); }
else console.log(text);
