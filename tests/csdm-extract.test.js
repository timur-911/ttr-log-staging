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
  const { printedDate } = await import(path.join('file://', __dirname, '../csdm/printed-date.mjs'));
  const pd = text => printedDate([{ items: [{ text }] }]);
  check('printed date: header of the Asian Team Championships', pd('Day One, Saturday, 11th October, 2025'), '2025-10-11');
  check('printed date: short month', pd('Sunday 12 Oct 2025'), '2025-10-12');
  check('printed date: month first', pd('October 13, 2025'), '2025-10-13');
  check('printed date: ISO', pd('Day 4 2025-10-14'), '2025-10-14');
  check('printed date: impossible day', pd('31 Feb 2025'), null);
  check('printed date: two different dates', pd('12 Oct 2025 and 13 Oct 2025'), null);
  check('printed date: none', pd('Table 1 Table 2'), null);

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

  // --- I. a reserve shift is not a table reserve -------------------------
  {
    const d = grid.extractDocument(F.reserveShiftAndTableReserve);
    const all = d.blocks.flatMap(b => b.assignments);
    const table = all.find(a => a.column === 'Table 1');
    const shift = all.find(a => a.kind === 'duty');
    ok('I a heading printed above the header row is still a column', shift);
    check('I the hall reserve is a standby shift', shift.dutyKind, 'reserve_shift');
    check('I its scope is the hall', shift.dutyScope, 'hall 1');
    check('I a shift carries no umpire or assistant role', shift.officialRoles, [null, null]);
    check('I a shift does not rotate', shift.crewRotation, null);
    check('I the table crew keeps its roles', table.officialRoles, ['U', 'AU', 'RES']);
    check('I the table crew rotates', table.crewRotation, 'RES->AU->U->RES');

    const env = await import(path.join('file://', __dirname, '../csdm/envelope.mjs'));
    const e = env.buildEnvelope({
      extraction: d, competitionId: 'synthetic', dates: ['2026-12-19'],
      sourceDocument: { localId: 'doc1', sha256: 'c'.repeat(64) }
    });
    const dutyCandidate = e.candidates.find(c => c.identity.duty_kind);
    check('I duty kind reaches the envelope', dutyCandidate.identity.duty_kind, 'reserve_shift');
    ok('I no role is claimed for a shift',
       dutyCandidate.fields.officials.value.every(o => o.role_code === undefined));
  }

  // --- J. the competition the operator chose ------------------------------
  {
    const comp = await import(path.join('file://', __dirname, '../csdm/competitions.mjs'));
    const fs = require('node:fs');
    const cat = comp.loadCompetitions(JSON.parse(fs.readFileSync(path.join(__dirname, '../csdm/competitions.json'), 'utf8')));
    ok('J the list carries the date it was checked', !!cat.checked);
    ok('J every entry states an event type', cat.all.every(c => c.event_type));
    ok('J keys are namespaced by their governing body', cat.all.every(c => /^(ittf|wtt):/.test(c.key)));
    check('J a team event is recognised', comp.isTeamEvent(cat.get('ittf:mixed-team-world-cup-2026-chengdu')), true);
    check('J an individual event is recognised', comp.isTeamEvent(cat.get('wtt:contender-almaty-2026')), false);
    check('J an unknown competition leaves the question open', comp.isTeamEvent(null), null);

    // Three officials, no tie printed: the document alone cannot say.
    const silent = [{ page: 1, width: 800, height: 600, rotate: 0, items: [
      { text: 'Start', x: 169, y: 100, w: 20, h: 8 }, { text: 'T1', x: 220, y: 100, w: 20, h: 8 }, { text: 'T2', x: 263, y: 100, w: 20, h: 8 },
      { text: '10:30', x: 167, y: 112, w: 20, h: 8 }, { text: '28,4,10', x: 219, y: 112, w: 20, h: 8 }, { text: '24,3,1', x: 263, y: 112, w: 20, h: 8 }
    ] }];
    const unknown = grid.extractDocument(silent);
    check('J without a declaration no rotation is claimed', unknown.blocks[0].assignments[0].crewRotation, null);
    ok('J and the gap is reported', unknown.issues.some(i => i.code === 'THREE_OFFICIALS_WITHOUT_TEAM_TIE'));

    const declared = grid.extractDocument(silent, { teamEvent: true });
    check('J the operator declaring a team event settles it', declared.blocks[0].assignments[0].crewRotation, 'RES->AU->U->RES');
    ok('J and nothing is left to report', !declared.issues.some(i => i.code === 'THREE_OFFICIALS_WITHOUT_TEAM_TIE'));

    // Operator says individual, document prints a team tie.
    const conflict = grid.extractDocument(F.tieAboveTimeAboveOfficials, { teamEvent: false });
    check('J a declaration of individual suppresses the rotation', conflict.blocks[0].assignments[0].crewRotation, null);
    ok('J but the disagreement with the document is reported',
       conflict.issues.some(i => i.code === 'DECLARED_INDIVIDUAL_BUT_TIE_PRINTED'));
  }

  // --- K. a roster given is a roster used -------------------------------
  // Whether the caller linked the references beforehand must not change what
  // the envelope says. Left to call order, a forgotten link turned every
  // official into "unresolved" with the roster sitting right there.
  {
    const env = await import(path.join('file://', __dirname, '../csdm/envelope.mjs'));
    const book = roster.readRoster(F.numericGridRosterRight);
    ok('K the fixture carries a roster at all', book.count > 0);

    const linkedFirst = grid.extractDocument(F.numericGridRosterRight);
    roster.linkAssignments(linkedFirst.blocks, book);
    const a = env.buildEnvelope({
      extraction: linkedFirst, roster: book, competitionId: 'synthetic', dates: ['2026-12-19'],
      sourceDocument: { localId: 'doc1', sha256: 'c'.repeat(64) }, batchId: 'fixed'
    });

    const b = env.buildEnvelope({
      extraction: grid.extractDocument(F.numericGridRosterRight),
      roster: book, competitionId: 'synthetic', dates: ['2026-12-19'],
      sourceDocument: { localId: 'doc1', sha256: 'c'.repeat(64) }, batchId: 'fixed'
    });

    const named = e => e.candidates.flatMap(c => c.fields.officials.value).filter(o => o.raw_name).length;
    ok('K linking first names somebody', named(a) > 0);
    check('K an envelope built without linking first names the same people', named(b), named(a));
    check('K and is identical in every other respect', JSON.stringify(b), JSON.stringify(a));

    // Without a roster the references stay references: that is honest, not a bug.
    const c = env.buildEnvelope({
      extraction: grid.extractDocument(F.numericGridRosterRight),
      competitionId: 'synthetic', dates: ['2026-12-19'],
      sourceDocument: { localId: 'doc1', sha256: 'c'.repeat(64) }, batchId: 'fixed'
    });
    ok('K with no roster every official is marked unresolved',
       c.candidates.flatMap(x => x.fields.officials.value).every(o => o.unresolved === true));
  }

  // --- L. one official per row -------------------------------------------
  {
    const rowmod = await import(path.join('file://', __dirname, '../csdm/row-extract.mjs'));
    const read = await import(path.join('file://', __dirname, '../csdm/read-schedule.mjs'));
    const env = await import(path.join('file://', __dirname, '../csdm/envelope.mjs'));

    const d = rowmod.readRowSchedule(F.rowPerOfficial);
    check('L one duty per match, the printed blank not among them', d.blocks.length, 4);
    check('L the coverage ledger balances',
          d.coverage.observed, d.coverage.emitted + d.coverage.ignored + d.coverage.unresolved);
    check('L nothing on the page went unread', d.coverage.unresolved, 0);

    const first = d.blocks[0].assignments[0];
    check('L the table is read', first.column, 'Table 1');
    check('L the time is read from the row it is printed on', first.time, '19:00');
    check('L the references are read', first.officialRefs, [13, 29]);
    check('L the roles come from the document, not from the order', first.officialRoles, ['U', 'AU']);
    check('L the officials are named without a roster',
          first.officials.map(o => `${o.name} ${o.association}`), ['ALVES Mariana BRA', 'KOWALSKI Piotr POL']);
    check('L the document, not a roster, is the source', first.officials[0].source, 'document');
    check('L the two sides name the match', first.tie, 'UZB-KAZ');

    const second = d.blocks[1].assignments[0];
    check('L a match between one association and itself is not collapsed', second.tie, 'QAT-QAT');
    check('L and keeps its own table', second.column, 'Table 2');

    // The printed blank must not become an assignment of nobody.
    ok('L no duty is empty of officials', d.blocks.every(b => b.assignments[0].officialRefs.length > 0));

    // Two crews on one table at one time is the document contradicting itself.
    ok('L a table booked twice at one time is reported',
       d.issues.some(i => i.code === 'RESOURCE_DOUBLE_BOOKED'));
    check('L and reported once, not per crew',
          d.issues.filter(i => i.code === 'RESOURCE_DOUBLE_BOOKED').length, 1);

    // A grid document must not be taken for this form, nor this one for a grid.
    check('L the router keeps a grid a grid', read.readSchedule(F.numericGridRosterRight).form, 'grid');
    check('L the router recognises the row form', read.readSchedule(F.rowPerOfficial).form, 'row');
    check('L and reads the same duties through the router',
          read.readSchedule(F.rowPerOfficial).blocks.length, d.blocks.length);

    // A roster read from these very rows must not overwrite what they state.
    // Read as a roster, a row-per-official page yields the role glued to the
    // name, and letting that win replaced every assistant's name with "AU ...".
    {
      const sameRows = roster.readRoster(F.rowPerOfficial);
      const again = rowmod.readRowSchedule(F.rowPerOfficial);
      const link = roster.linkAssignments(again.blocks, sameRows);
      check('L the stated name survives a roster read from the same rows',
            again.blocks[0].assignments[0].officials[0].name, 'ALVES Mariana');
      check('L and the stated officials are counted as stated, not resolved', link.resolved, 0);
      ok('L with some officials stated by the document itself', link.stated > 0);
    }

    // The same envelope builder serves both forms.
    const e = env.buildEnvelope({
      extraction: d, competitionId: 'synthetic', dates: ['2026-12-19'],
      sourceDocument: { localId: 'doc1', sha256: 'd'.repeat(64), sourceType: 'OFFICIAL_ASSIGNMENTS' }
    });
    check('L every duty becomes a candidate', e.candidates.length, 4);
    check('L the name reaches the envelope', e.candidates[0].fields.officials.value[0].raw_name, 'ALVES Mariana');
    check('L the role reaches the envelope', e.candidates[0].fields.officials.value[1].role_code, 'AU');
    check('L the match reaches the envelope', e.candidates[0].fields.match_identity.value.tie, 'UZB-KAZ');
    ok('L a named official is not marked unresolved',
       e.candidates[0].fields.officials.value.every(o => o.unresolved === undefined));
  }

  // --- M. tables headed by the bare number, matches printed above ---------
  {
    const d = grid.extractDocument(F.numberedColumnsWithMatchups);
    const cols = d.pages[0].columns.map(c => c.label);
    check('M the bare numbers become the playing tables',
          cols.filter(l => l.startsWith('Table')), ['Table 1', 'Table 2', 'Table 3']);
    check('M a heading printed as two words is one column', cols.includes('Racket Control'), true);
    check('M and so is the other one', cols.includes('FoP Rev.'), true);
    check('M six columns, not nine', cols.length, 6);

    const kinds = Object.fromEntries(d.pages[0].columns.map(c => [c.label, c.kind === 'duty' ? c.dutyKind : c.kind]));
    check('M the call area is named', kinds['CA'], 'call_area');
    check('M racket control is named', kinds['Racket Control'], 'racket_control');
    check('M "Rev." is not guessed at', kinds['FoP Rev.'], null);
    ok('M and the unguessed column is reported',
       d.issues.some(i => i.code === 'DUTY_COLUMN_NOT_CLASSIFIED' && /FoP Rev\./.test(i.message)));

    // What settles "Rev." is whether the competition had review at all. Said to
    // have had none, the heading can only be the misprint of "Res." it looks
    // like; said to have had review, the abbreviation fits both and stays open.
    {
      const none = grid.extractDocument(F.numberedColumnsWithMatchups, { videoReview: false });
      const col = none.pages[0].columns.find(c => c.label === 'FoP Rev.');
      check('M at a competition without review the heading reads as a reserve shift',
            col.dutyKind, 'reserve_shift');
      check('M and the prefix says where that shift stands', col.scope, 'field of play');
      ok('M with nothing left to report',
         !none.issues.some(i => i.code === 'DUTY_COLUMN_NOT_CLASSIFIED'));

      const had = grid.extractDocument(F.numberedColumnsWithMatchups, { videoReview: true });
      check('M at a competition with review the abbreviation still fits both',
            had.pages[0].columns.find(c => c.label === 'FoP Rev.').dutyKind, null);
      ok('M and is still reported',
         had.issues.some(i => i.code === 'DUTY_COLUMN_NOT_CLASSIFIED'));
    }

    const tables = d.blocks.flatMap(b => b.assignments).filter(a => a.kind === 'resource');
    check('M three tables staffed', tables.length, 3);
    check('M the officials a row below the time still belong to it',
          tables.map(a => a.time), ['11:00', '11:00', '11:00']);
    check('M and the time is known to have come from a neighbouring row',
          [...new Set(tables.map(a => a.timeSource))], ['carried']);
    check('M the crews are read', tables.map(a => a.officialRefs.join(',')), ['16,13', '2,5', '12,14']);

    // The match overflows its column at both ends; both ends must survive.
    check('M the match is read whole, first word to last',
          tables[0].matchup, 'ALVARES Rui - Ana POR vs NDIAYE Awa Sow SEN');
    check('M and so is the one whose last word sits past the next column edge',
          tables[2].matchup, 'OKONKWO Chidi NGR vs HAN Soo - Jin KOR');
    check('M each table gets its own match',
          new Set(tables.map(a => a.matchup)).size, 3);

    // A roster below the grid, with reference numbers inside a resource column.
    ok('M no duty is invented from the roster printed below the grid',
       !d.blocks.some(b => b.assignments.some(a => a.officialRefs.includes(41) || a.officialRefs.includes(42))));
    check('M the coverage ledger balances',
          d.coverage.observed, d.coverage.emitted + d.coverage.ignored + d.coverage.unresolved);
    check('M nothing on the page went unread', d.coverage.unresolved, 0);
  }

  // --- N. a review column where there was no review -----------------------
  // Spelled out in full, "Review" is nobody's misprint. At a competition
  // declared to have used none, that is the document and the operator
  // disagreeing, and neither is overruled in silence.
  {
    const comp = await import(path.join('file://', __dirname, '../csdm/competitions.mjs'));
    check('N an unstated flag leaves the question open', comp.usesVideoReview({}), null);
    check('N and so does a competition nobody chose', comp.usesVideoReview(null), null);
    check('N a stated flag is read', comp.usesVideoReview({ video_review: false }), false);

    const page = [{ page: 1, width: 800, height: 600, rotate: 0, items: [
      { text: 'Time', x: 36, y: 100, w: 19, h: 8 }, { text: '1', x: 150, y: 100, w: 4, h: 8 },
      { text: '2', x: 250, y: 100, w: 4, h: 8 }, { text: 'Review', x: 400, y: 100, w: 34, h: 8 },
      { text: '10:00', x: 35, y: 112, w: 25, h: 8 },
      { text: '1,2', x: 148, y: 112, w: 16, h: 8 }, { text: '3,4', x: 248, y: 112, w: 16, h: 8 },
      { text: '9', x: 404, y: 112, w: 5, h: 8 }
    ] }];
    const had = grid.extractDocument(page, { videoReview: true });
    check('N where review was used, a column headed "Review" is the review duty',
          had.pages[0].columns.find(c => c.label === 'Review').dutyKind, 'review');
    const none = grid.extractDocument(page, { videoReview: false });
    check('N where it was not, no duty is claimed',
          none.pages[0].columns.find(c => c.label === 'Review').dutyKind, null);
    ok('N and the disagreement is reported',
       none.issues.some(i => i.code === 'REVIEW_COLUMN_AT_EVENT_WITHOUT_REVIEW'));
    ok('N the officials in it are still read either way',
       none.blocks.some(b => b.assignments.some(a => a.column === 'Review' && a.officialRefs.includes(9))));
  }

  // --- K. reserves for the day beside a roster printed below the grid -----
  {
    const d = grid.extractDocument(F.rosterBelowWithDayReserves);
    const all = d.pages[0].blocks.flatMap(b => b.assignments.map(a => ({ time: b.time, column: a.column, refs: a.officialRefs })));
    check('K only the two sessions, two tables each', all.length, 4);
    ok('K the 18:00 crews are the printed ones', all.filter(a => a.time === '18:00').every(a => a.refs.length === 3));
    ok('K the day reserves are no crew', !all.some(a => a.refs.includes(7) || a.refs.includes(8)));
    ok('K the day reserves are reported', d.pages[0].issues.some(i => /Reserve Umpires: 7,8/.test(i.message)));
    ok('K start time, not end time', all.every(a => a.time === '10:00' || a.time === '18:00'));
    const slip = grid.extractDocument([{ ...F.rosterBelowWithDayReserves[0], items: F.rosterBelowWithDayReserves[0].items.map(i => i.text === '1,3,5' ? { ...i, text: '1,3,5,' } : i) }]);
    const t1 = slip.pages[0].blocks.flatMap(b => b.assignments).find(a => a.column === 'Table 1');
    check('K a comma after the last number ("1,3,5,") is read as the crew 1, 3, 5', t1?.officialRefs, [1, 3, 5]);
    ok('K and is not reported as unreadable', !slip.pages[0].issues.some(i => /1,3,5,/.test(i.message)));
    const r = roster.readRoster(F.rosterBelowWithDayReserves);
    check('K roster still read', r.count, 2);
  }

  console.log(`${n} CSDM extraction assertions passed`);
})().catch(e => { console.error(e); process.exit(1); });
