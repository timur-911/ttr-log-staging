// Run: node tests/csdm-extract.test.js
'use strict';
// Behaviour the CSDM extractor must keep. Each case corresponds to a way the
// extractor was once silently wrong on a real document: dropping half a pair,
// inventing assignments out of a roster, merging two grids printed side by
// side, mistaking gender for a group, or folding a whole page into one cell.
// Wrong output is worse than missing output, so these are the regressions that
// matter most.

const assert = require('node:assert/strict');
const path = require('node:path');
const F = require('./csdm-fixtures.js');

let n = 0;
const check = (name, actual, expected) => { assert.deepEqual(actual, expected, name); n++; };
const ok = (name, value) => { assert.ok(value, name); n++; };

(async () => {
  const grid = await import(path.join('file://', __dirname, '../csdm/grid-extract.mjs'));
  const roster = await import(path.join('file://', __dirname, '../csdm/roster-extract.mjs'));

  // --- A. numeric grid with the roster beside it -------------------------
  {
    const d = grid.extractDocument(F.numericGridRosterRight);
    check('A blocks', d.blocks.length, 2);
    const first = d.blocks[0];
    check('A time', first.time, '10:30');
    check('A time stated on its own row', first.timeSource, 'row');
    check('A assignments', first.assignments.length, 4);
    check('A paired officials in one cell', first.assignments[0].officialRefs, [8, 7]);
    check('A single official', first.assignments[1].officialRefs, [12]);
    check('A duty column is not a resource', first.assignments[3].kind, 'duty');
    check('A a crew of two carries no rotation', first.assignments[0].crewRotation, null);
    check('A a crew of two has no reserve', first.assignments[0].officialRoles, ['U', 'AU']);
    check('A resource number', first.assignments[0].resourceNumber, 1);
    check('A nothing unread', d.coverage.unresolved, 0);

    const r = roster.readRoster(F.numericGridRosterRight);
    check('A roster entries', r.count, 2);
    check('A roster name', r.entries.get(2).name, 'DEMO Alpha');
    check('A roster association', r.entries.get(3).association, 'BBB');
    const link = roster.linkAssignments(d.blocks, r);
    // Ten reference positions over the two rows; this roster defines only 2 and 3.
    check('A resolved references', link.resolved, 2);
    check('A unresolved references', link.unresolved, 8);
    ok('A reports the unknown references', link.issues.length > 0);
  }

  // --- B. identity, time and officials on three rows ---------------------
  {
    const d = grid.extractDocument(F.tieAboveTimeAboveOfficials);
    check('B blocks', d.blocks.length, 1);
    const b = d.blocks[0];
    check('B time', b.time, '10:00');
    check('B time came from an adjacent row, not an inference', b.timeSource, 'block');
    check('B not marked derived', b.derivedTime, false);
    check('B assignments', b.assignments.length, 2);
    check('B tie of the first column', b.assignments[0].tie, 'AAA-BBB');
    check('B tie of the second column', b.assignments[1].tie, 'CCC-DDD');
    check('B three officials in one cell', b.assignments[0].officialRefs, [28, 4, 10]);
    check('B a crew of three in a team tie rotates', b.assignments[0].crewRotation, 'RES->AU->U->RES');
    check('B the second crew of three rotates too', b.assignments[1].crewRotation, 'RES->AU->U->RES');
    check('B reserve role on a real tie', b.assignments[0].officialRoles, ['U', 'AU', 'RES']);
    ok('B no rotation issue is raised when the tie is stated',
       !d.issues.some(x => x.code === 'THREE_OFFICIALS_WITHOUT_TEAM_TIE'));
  }

  // --- C. two grids side by side must not leak into each other -----------
  {
    const d = grid.extractDocument(F.sideBySidePanels);
    const all = d.blocks.flatMap(b => b.assignments);
    check('C assignments', all.length, 2);
    const left = all.find(a => a.panel === 0), right = all.find(a => a.panel === 1);
    ok('C both panels present', left && right);
    check('C left identity', left.tie, 'AAA-BBB');
    check('C right identity', right.tie, 'CCC-DDD');
    ok('C identities are not shared', left.tie !== right.tie);
    check('C left officials', left.officialRefs, [10, 9]);
    check('C right officials', right.officialRefs, [11, 20]);
    check('C left time', left.time, '12:00');
    check('C right time', right.time, '12:00');
  }

  // --- D. a roster page is not a continuation of the grid ----------------
  {
    const d = grid.extractDocument(F.gridThenRosterPage);
    const second = d.pages[1];
    check('D roster page yields no assignments', second.blocks.length, 0);
    ok('D roster page is reported, not parsed', second.issues.some(i => i.code === 'NO_HEADER_ROW'));
    check('D first page unaffected', d.pages[0].blocks.length, 2);
    const r = roster.readRoster(F.gridThenRosterPage);
    check('D roster read from the second page', r.count, 3);
  }

  // --- E. gender is a capital letter too; the group is the rightmost -----
  {
    const r = roster.readRoster(F.letteredGroupsRoster);
    check('E roster entries', r.count, 4);
    check('E groups found', r.groups.size, 2);
    check('E group is a pair, not every official of one gender', r.groups.get('J'), [1, 2]);
    check('E second group', r.groups.get('K'), [3, 4]);
    ok('E gender is not taken as a group', !r.groups.has('M') && !r.groups.has('F'));

    const d = grid.extractDocument(F.letteredGroupsSchedule);
    const a = d.blocks.flatMap(b => b.assignments);
    check('E lettered cells read', a.length, 2);
    check('E group letter kept', a[0].officialGroup, 'J');
    roster.linkAssignments(d.blocks, r);
    check('E group resolved to its officials', a[0].officialRefs, [1, 2]);
    check('E resolved names', a[0].officials.map(o => o.name), ['DEMO Alpha', 'DEMO Bravo']);
  }

  // --- F. names in cells, assistant under the umpire ---------------------
  {
    const d = grid.extractDocument(F.namesInCells);
    check('F blocks', d.blocks.length, 2);
    const first = d.blocks[0].assignments[0];
    check('F umpire and assistant are one assignment', first.officialNames, ['DEMO Echo', 'DEMO Foxtrot']);
    check('F first name not lost to a narrow column', first.officialNames[0], 'DEMO Echo');
    check('F time', first.time, '11:00');
    const second = d.blocks[1].assignments[0];
    check('F a distant row starts a new block', second.officialNames, ['DEMO Golf', 'DEMO Hotel']);
    ok('F the roster beside the grid is not read as an assignment',
       !d.blocks.some(b => b.assignments.some(a => (a.officialNames || []).includes('AAA'))));
  }

  // --- G. the interchange envelope ---------------------------------------
  {
    const env = await import(path.join('file://', __dirname, '../csdm/envelope.mjs'));
    const d = grid.extractDocument(F.tieAboveTimeAboveOfficials);
    const e = env.buildEnvelope({
      extraction: d, competitionId: 'synthetic', dates: ['2026-12-19'],
      sourceDocument: { localId: 'doc1', sha256: 'a'.repeat(64), sourceType: 'COMBINED_SCHEDULE' }
    });
    check('G schema version', e.schema_version, '1.0');
    check('G candidates', e.candidates.length, 2);
    check('G entity kind is within the declared scope', e.declared_scope.entity_kinds, ['assignment']);
    check('G coverage adds up', e.coverage.observed, e.coverage.emitted + e.coverage.ignored + e.coverage.unresolved);
    for (const c of e.candidates) {
      check(`G evidence matches the asserted fields of ${c.candidate_id}`,
            Object.keys(c.evidence).sort(), ['identity', ...Object.keys(c.fields)].sort());
      ok(`G every locator names a declared source in ${c.candidate_id}`,
         Object.values(c.evidence).every(ls => ls.every(l => l.document === 'doc1')));
    }
    ok('G carries no actor', !('actor_id' in e));
    ok('G carries no approval', e.candidates.every(c => !('approval_id' in c)));

    let refused = false;
    try { env.buildEnvelope({ extraction: d, competitionId: 'synthetic', sourceDocument: { sha256: 'a'.repeat(64) } }); }
    catch { refused = true; }
    ok('G refuses to invent a scope the operator did not declare', refused);
  }

  // --- H. separators and the roles the order carries ---------------------
  {
    const d = grid.extractDocument(F.separatorVariants);
    const first = d.blocks[0].assignments;
    check('H every separator read', first.length, 4);
    for (const a of first) {
      check(`H ${a.column} officials`, a.officialRefs, [8, 7]);
      check(`H ${a.column} umpire first, assistant second`, a.officialRoles, ['U', 'AU']);
    }
    const third = d.blocks[1].assignments[0];
    check('H three officials in one cell', third.officialRefs, [28, 4, 10]);
    check('H the third official is the reserve', third.officialRoles, ['U', 'AU', 'RES']);
    check('H no rotation is claimed without a team tie', third.crewRotation, null);
    ok('H three officials without a tie are reported',
       d.issues.some(x => x.code === 'THREE_OFFICIALS_WITHOUT_TEAM_TIE'));

    const env = await import(path.join('file://', __dirname, '../csdm/envelope.mjs'));
    const e = env.buildEnvelope({
      extraction: d, competitionId: 'synthetic', dates: ['2026-12-19'],
      sourceDocument: { localId: 'doc1', sha256: 'b'.repeat(64) }
    });
    const value = e.candidates[0].fields.officials.value;
    check('H role reaches the envelope', value.map(o => o.role_code), ['U', 'AU']);
    const triple = e.candidates.find(c => c.fields.officials.value.length === 3).fields.officials.value;
    check('H reserve reaches the envelope', triple[2].role_code, 'RES');
  }

  console.log(`${n} CSDM extraction assertions passed`);
})().catch(e => { console.error(e); process.exit(1); });
