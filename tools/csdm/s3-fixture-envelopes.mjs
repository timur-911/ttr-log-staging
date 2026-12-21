'use strict';
// Writes CSDM envelopes for the S3 sandbox tests from the synthetic page models
// in tests/csdm-fixtures.js, through the same readers and envelope builder the
// workbench uses. No real document, name or official is involved.
//
//   node tools/csdm/s3-fixture-envelopes.mjs <out-dir> <competition-id>

import { createRequire } from 'node:module';
import { createHash } from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { readSchedule } from '../../csdm/read-schedule.mjs';
import { readRoster, linkAssignments } from '../../csdm/roster-extract.mjs';
import { buildEnvelope } from '../../csdm/envelope.mjs';

const require = createRequire(import.meta.url);
const F = require('../../tests/csdm-fixtures.js');
const [out, competitionId] = process.argv.slice(2);
if (!out || !competitionId) { console.error('usage: s3-fixture-envelopes.mjs <out-dir> <competition-id>'); process.exit(2); }
fs.mkdirSync(out, { recursive: true });

const plan = [
  ['numeric-grid', F.numericGridRosterRight, { teamEvent: true }],
  ['tie-above-time', F.tieAboveTimeAboveOfficials, { teamEvent: true }],
  ['reserve-shift', F.reserveShiftAndTableReserve, { teamEvent: true }],
  ['row-per-official', F.rowPerOfficial, { teamEvent: false }],
  ['numbered-columns', F.numberedColumnsWithMatchups, { teamEvent: true, videoReview: null }]
];
const index = [];
for (const [name, pages, opts] of plan) {
  const extraction = readSchedule(pages, opts);
  const roster = readRoster(pages);
  linkAssignments(extraction.blocks, roster);
  // The "bytes" of a synthetic document are its page model; the digest is real.
  const bytes = Buffer.from(JSON.stringify(pages));
  const sha256 = createHash('sha256').update(bytes).digest('hex');
  const envelope = buildEnvelope({
    extraction, roster, competitionId, dates: ['2026-01-01'],
    sourceDocument: { localId: 'doc1', sha256, sourceType: 'OFFICIAL_ASSIGNMENTS', issuer: 'synthetic-referee' }
  });
  const documents = [{ local_id: 'doc1', sha256, byte_count: bytes.length, media_type: 'application/pdf',
    object_key: `sandbox/${competitionId}/${sha256}.pdf`, original_name: `${name}.pdf`, issuer: 'synthetic-referee' }];
  fs.writeFileSync(path.join(out, `${name}.envelope.json`), JSON.stringify(envelope));
  fs.writeFileSync(path.join(out, `${name}.documents.json`), JSON.stringify(documents));
  index.push({ name, candidates: envelope.candidates.length, issues: (envelope.issues || []).map(i => i.code) });
}
console.log(JSON.stringify(index));
