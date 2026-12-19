'use strict';
// CSDM S4 — builds the interchange envelope defined in section 4 of the
// Canonical Schedule Data Model & Import Specification v1.0, against the
// transport schema in docs/architecture/s1/import-envelope.schema.json.
//
// The envelope is untrusted candidate data. It carries no actor, no approval
// and no database identity: the resolver and the server decide those. What this
// module does is state what a document said and where each statement was read.

import { ROLE_BY_POSITION } from './grid-extract.mjs';
import { linkAssignments } from './roster-extract.mjs';

const uuid = () => (globalThis.crypto && globalThis.crypto.randomUUID)
  ? globalThis.crypto.randomUUID()
  : 'xxxxxxxx-xxxx-4xxx-8xxx-xxxxxxxxxxxx'.replace(/[x]/g, () => Math.floor(Math.random() * 16).toString(16));

function locator(documentId, l) {
  return { document: documentId, page: l.page, bbox: l.bbox.map(v => Math.round(v * 10) / 10) };
}

// One assignment cell becomes one candidate. The officials it names are a single
// asserted field: a cell that reads "12,25" is one statement about one duty, not
// two unrelated ones.
function candidateOf(assignment, index, documentId, roster) {
  const id = `a${index + 1}`;
  const identity = {
    resource_label: assignment.column,
    resource_kind: assignment.kind,
    panel: assignment.panel ?? 0
  };
  if (assignment.resourceNumber !== null && assignment.resourceNumber !== undefined) identity.resource_number = String(assignment.resourceNumber);
  if (assignment.dutyKind) identity.duty_kind = assignment.dutyKind;      // reserve_shift or call_area
  if (assignment.dutyScope) identity.duty_scope = assignment.dutyScope;
  if (assignment.time) { identity.local_time = assignment.time; identity.local_time_source = assignment.timeSource; }

  // Three states, and none of them may quietly become an empty list: linked to
  // people, stated as references the roster has not defined, or written out by
  // name in the cell itself.
  // An explicit null means the document assigns no role — a reserve shift, for
  // instance. Only the absence of the array falls back to position, or "no
  // role" would quietly become "umpire".
  const stated = assignment.officialRoles;
  const roleAt = k => Array.isArray(stated) ? stated[k] : ROLE_BY_POSITION[k];
  const fromRefs = () => (assignment.officialRefs || []).map((ref, k) => {
    const out = { reference: String(ref), unresolved: true };
    const role = roleAt(k);
    if (role) out.role_code = role;
    return out;
  });

  const officials = (assignment.officials && assignment.officials.length)
    ? assignment.officials.map((o, k) => {
        const out = { reference: String(o.ref) };
        if (o.name) out.raw_name = o.name;
        if (o.association) out.association = o.association;
        const role = roleAt(k);
        if (role) out.role_code = role;          // U or AU, from the order in the cell
        if (!o.name) out.unresolved = true;
        return out;
      })
    : (assignment.officialNames && assignment.officialNames.length)
      ? assignment.officialNames.map((name, k) => {
          const out = { raw_name: name };
          const role = roleAt(k);
          if (role) out.role_code = role;
          return out;
        })
      : fromRefs();

  const fields = { officials: { op: 'ASSERT', value: officials } };
  const evidence = {
    identity: [locator(documentId, assignment.locator)],
    officials: [locator(documentId, assignment.locator)]
  };

  const match = {};
  if (assignment.tie) match.tie = assignment.tie;
  if (assignment.round) match.round = assignment.round;
  if (assignment.matchup) match.matchup = assignment.matchup;
  if (Object.keys(match).length) {
    fields.match_identity = { op: 'ASSERT', value: match };
    evidence.match_identity = [locator(documentId, assignment.identityLocator || assignment.locator)];
  }
  if (assignment.crewRotation) {
    // Stated as the convention the crew follows, not as a per-match roster:
    // deriving who umpires which individual match is a decision for the
    // application, with the reserve excluded while off the playing area.
    fields.crew_rotation = { op: 'ASSERT', value: assignment.crewRotation };
    evidence.crew_rotation = [locator(documentId, assignment.identityLocator || assignment.locator)];
  }
  if (assignment.officialGroup) {
    fields.official_group = { op: 'ASSERT', value: assignment.officialGroup };
    evidence.official_group = [locator(documentId, assignment.locator)];
  }

  return { candidate_id: id, entity_kind: 'assignment', proposed_action: 'UPSERT', identity, fields, evidence };
}

export function buildEnvelope(options) {
  const {
    extraction, roster = null, competitionId, sourceDocument, competitionProfile = null,
    dates = null, allDates = false, coverageMode = 'PATCH', baseRevision = 0,
    adapterId = 'pdf.session_resource_grid', adapterVersion = '0.1.0', batchId = uuid()
  } = options;

  if (!competitionId) throw new Error('competition_id is required: the operator states which competition this batch targets');
  if (!sourceDocument || !sourceDocument.sha256) throw new Error('source document digest is required');
  if (!dates && !allDates) throw new Error('declared scope needs dates, or an explicit all_dates declaration by the operator');
  if (dates && allDates) throw new Error('declared scope is either dates or all_dates, never both');

  const documentId = sourceDocument.localId || 'doc1';
  const blocks = extraction.blocks || [];

  // Supplying a roster is a statement that these references belong to these
  // people, so the envelope does not depend on the caller having linked them
  // first. Left to call order, a forgotten linkAssignments turns every official
  // into "unresolved" while a roster sits right there — a silent loss of the
  // names, and exactly the kind of quiet wrongness this layer exists to avoid.
  if (roster && blocks.some(b => b.assignments.some(a => a.officials === undefined))) {
    linkAssignments(blocks, roster);
  }

  const assignments = blocks.flatMap(b => b.assignments);
  const candidates = assignments.map((a, i) => candidateOf(a, i, documentId, roster));

  const cov = extraction.coverage;
  const coverage = {
    observed: cov.observed, emitted: cov.emitted, ignored: cov.ignored, unresolved: cov.unresolved,
    sections: (cov.sections || []).map(s => ({
      document: documentId, section: s.section,
      observed: s.observed, emitted: s.emitted, ignored: s.ignored, unresolved: s.unresolved
    }))
  };
  if (!coverage.sections.length) delete coverage.sections;

  const issues = (extraction.issues || []).map(i => ({ code: i.code, message: String(i.message).slice(0, 2000) }));

  const envelope = {
    schema_version: '1.0',
    competition_id: competitionId,
    batch_id: batchId,
    adapter: { id: adapterId, version: adapterVersion },
    source_documents: [{
      local_id: documentId,
      media_type: sourceDocument.mediaType || 'application/pdf',
      sha256: sourceDocument.sha256,
      source_type: sourceDocument.sourceType || 'OFFICIAL_ASSIGNMENTS',
      ...(sourceDocument.issuer ? { issuer: sourceDocument.issuer } : {}),
      ...(sourceDocument.issuedAt ? { issued_at: sourceDocument.issuedAt } : {}),
      ...(sourceDocument.sourceVersion ? { source_version: sourceDocument.sourceVersion } : {})
    }],
    declared_scope: {
      entity_kinds: ['assignment'],
      ...(allDates ? { all_dates: true } : { dates })
    },
    coverage_mode: coverageMode,
    base_revision: baseRevision,
    candidates,
    coverage
  };
  if (issues.length) envelope.issues = issues;
  if (competitionProfile) {
    // The schema admits no new top-level fields, and rightly: the profile is a
    // statement by the operator about which event this batch targets, so it
    // travels in a namespaced extension and the resolver decides what to do
    // with it. The key the operator chose is kept, not just its name.
    envelope.extensions = {
      'ttr:competition_profile': {
        external_key: competitionProfile.key,
        name: competitionProfile.name,
        event_type: competitionProfile.event_type,
        country: competitionProfile.country ?? null,
        dates: competitionProfile.dates ?? null,
        declared_by: 'operator'
      }
    };
  }
  return envelope;
}
