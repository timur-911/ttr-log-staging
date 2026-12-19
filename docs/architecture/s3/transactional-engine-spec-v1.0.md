# CSDM S3 — Transactional engine, design specification v1.0

**Status:** proposed; sections 4, 6.1, 6.2 and 6.3 carry owner decisions of 20 December 2026. Nothing here is executable.
**Depends on:** the master specification sections 5–7 (resolution, lifecycle, conflict codes), the S2 foundation as actually built, and the S4 adapters as they now behave.

## 0. What S3 is

S2 built the machinery as tables. The import pipeline already exists in the database: `import_batch`, `batch_document`, `source_document`, `candidate`, `resolution`, `import_issue`, `import_plan`, `approval`, `commit_receipt`, `revision`, `entity_delta`, `evidence`, `field_evidence`, `audit_event`. S4 produces envelopes that the transport contract accepts, on all twenty documents of the corpus.

What does not exist is the behaviour between them. No function moves a batch from `RECEIVED` to `COMMITTED`, nothing turns a candidate into a row, and nothing increments a revision. That is S3, and it adds no tables except where section 6 names a gap.

This document does not re-decide the policy in the master specification. It specifies the mechanism, and it reports what four weeks of reading real documents has shown about where that policy meets the schema as built.

## 1. The pipeline, table by table

| Step | Function | Reads | Writes | Status after |
|---|---|---|---|---|
| Receive | `csdm.receive_batch(envelope jsonb, documents)` | — | `source_document`, `import_batch`, `batch_document`, `candidate`, `import_issue` | `NORMALIZED` |
| Resolve | `csdm.resolve_batch(batch_id)` | `candidate`, `reference_alias`, `external_identity`, canonical tables | `import_issue`, suggestions | `RESOLVING` → `WAITING_RESOLUTION` or `VALIDATING` |
| Decide | `csdm.record_resolution(batch_id, candidate_key, choice, reason)` | — | `resolution`, `audit_event` | unchanged |
| Plan | `csdm.build_plan(batch_id, base_revision)` | everything above | `import_plan` | `PREVIEW_READY` |
| Approve | `csdm.approve_plan(plan_id, digest, acknowledged)` | `import_plan`, `import_issue` | `approval`, `audit_event` | `APPROVED` |
| Commit | `csdm.commit_plan(plan_id, digest, idempotency_key)` | `import_plan`, `approval` | canonical tables, `revision`, `entity_delta`, `commit_receipt`, `audit_event` | `COMMITTED` or `NO_CHANGE` |

The envelope carries no actor, no approval and no database identity, so `receive_batch` takes the actor from the authenticated server context and never from the payload. `import_batch.adapter_id`, `adapter_version` and `schema_version` are copied from the envelope as a record of what produced the candidates, not as authority.

Each candidate of the envelope becomes one `candidate` row, keyed by its `candidate_id` within the batch, with the whole assertion kept as `jsonb`. Nothing in the envelope is reshaped on receipt: what the document said is stored as the adapter stated it, and every later step is a separate, attributable decision.

## 2. How a candidate becomes a row

### 2.1 Officials

`csdm.assignment.official_id` is `bigint NOT NULL` against `public.officials`. A reference printed in a cell — `28` — is not an official. It becomes one only through `csdm.reference_alias`, whose `approved_by` is `NOT NULL`: no alias exists without a person having made it.

The resolution order is the master specification's: a verified provider external identity, then an approved alias in scope, then a unique exact name and association, then structural evidence, then a human. The adapters help at the third step, because two of the corpus's printed forms give the name and association beside the reference, and one gives the reference alone.

The consequence is worth stating plainly: **the first import for a new competition resolves almost nothing automatically.** It produces a resolution queue. The mitigation is in the key: an alias is per `(competition_id, provider, raw_key)`, not per candidate, so approving `28 → KHOJAYEV Timur` once resolves every cell in that competition that uses 28. The largest corpus document has 267 cells and 42 roster entries; it needs at most 42 decisions, not 267.

### 2.2 What an assignment is attached to

`csdm.assignment` requires exactly one target: `target_contest_id` or `target_duty_id`.

A crew printed under a table for a session is **a duty block bound to that resource**, not an assignment to a contest. This is what the document actually says: who stands at that table during that session. It does not say which individual match each of them officiates — and in a team tie it cannot, because the crew of three rotates between the individual matches. The extractor already refuses to assert more than the rotation; the engine keeps that refusal.

Assignments to a contest come only from a document that identifies the contest, or from the application deriving the rotation later. A document that names the match above the table — as three of the corpus documents do — supplies evidence for matching that session's placement, but the crew is still recorded against the duty block, not split across the bouts.

### 2.3 Resources and venues

`csdm.resource.venue_id` is `NOT NULL`, and no umpire schedule names its venue. The foundation anticipated this: `csdm.venue.is_placeholder`. A resource created from a document attaches to the competition's placeholder venue, and a later document or a human may bind it to a real one. The resource's `kind` follows the column it came from: a numbered column is `table`, a call-area column is `call_area`, a reserve column is `reserve_area`, racket control is `other`.

## 3. Revisions, idempotency and the lock

`csdm.revision` enforces `parent_revision_no = revision_no - 1`, so revisions per competition are a strict chain. Commits therefore serialise, which is what the master specification's per-competition lock already requires. The lock is taken in `commit_plan` only, held for the length of the write, and never during extraction, resolution or preview.

Inside the lock, in this order: take the competition row, compare `competition_state.revision_no` against the plan's `base_revision`, compare `competition_state.permission_epoch` against the plan's, re-read every target entity, re-check authorisation, then write. A mismatch on either comparison is `V11_STALE_PLAN` and the plan must be rebuilt and re-approved; a stale plan is never silently rebased, because what a person approved was a diff against a state that no longer exists.

Idempotency is `commit_receipt (competition_id, idempotency_key)` with `request_digest`. The same key with the same request returns the same receipt; the same key with a different request is a conflict. `UNIQUE (competition_id, plan_id)` means a plan commits at most once, whatever the client does. An empty diff is `NO_CHANGE` with a receipt and no new revision.

Every committed row is accompanied by an `entity_delta` carrying `before_state` and `after_state`, and `UNIQUE (competition_id, revision_no, entity_kind, entity_id)` means one revision touches an entity once.

Nothing is deleted. `assignment.status` moves to `replaced` or `cancelled`; `duty_block.status` to `cancelled`. History is retained, and a reversal is a compensating revision revalidated against whatever happened since, never a restore.

## 4. PATCH, SNAPSHOT, and a hazard the corpus revealed

`coverage_mode` is on the batch. Under `PATCH`, a row absent from the document means unchanged, and **no import can cancel anything**. Under `SNAPSHOT`, a row in the declared scope and absent from the document is a *proposed* cancellation, which needs explicit approval and is a blocker where the match has been reviewed or has started.

The adapters currently declare `PATCH` for every document, and this should remain the default. But the corpus shows why `SNAPSHOT` needs more than the mode:

**`declared_scope` as the adapters emit it is `{entity_kinds, dates}` and nothing more.** Two of the corpus documents are `Day 5 Morning` and `Day 5 Evening` — one date, two documents, each covering half of it. A snapshot scoped by date alone would have each of them propose cancelling every duty the other asserts. The preview would show it, and a tired referee at midnight might approve it.

**Owner decision: warn, do not refuse, and make the commit undoable.** A snapshot is therefore accepted at any scope the operator declares, and three things carry the weight instead.

First, the warning says what would actually happen, not that something might. Before the preview, the engine looks for the duties inside the declared scope that this document does not assert, and for each it names where it came from: `18 duties on 8 February would be cancelled; they were asserted by "Umpires Schedule - Day 5 Morning.pdf", received on 19 December`. A referee can decide against that sentence. "Some rows may be cancelled" is not a sentence anyone can decide against.

Second, the warning is material, so it cannot pass unnoticed: approval records it in `approval.acknowledged_issue_ids`, and the acknowledgement names the count and the scope it applied to. An approval of a plan whose cancellation count has since changed is stale by digest and must be rebuilt.

Third, what the master specification already makes a blocker stays one: a cancellation touching a match that has been reviewed or has started is not a warning and is not acknowledgeable, because no undo restores a review's context.

### 4.1 Undoing a commit

Reversal is already in the model: `import_batch.origin` admits `reversal`, and the master specification requires a compensating revision rather than a restore. S3 implements `csdm.reverse_revision(revision_no, reason)`, which builds a batch proposing, for every `entity_delta` of that revision, the operation that undoes it — reinstating what was cancelled, restoring `before_state` where a row was updated, cancelling what was created.

It is a proposal, not a rollback, and it goes through the same preview, approval and commit as any other batch. That is what makes it safe, and it is also why it can fail honestly:

* An entity a later revision has touched is excluded and named. Undoing a cancellation by overwriting someone's subsequent correction would be a second mistake dressed as a remedy.
* An entity a review now depends on is excluded and named.
* Everything else is reinstated with its original values, and the audit keeps both revisions — the mistake and its reversal — because history is not edited.

So the answer to "can this be undone" is: the cancellations, yes, as long as nobody has built on them since; and where somebody has, the reversal says exactly which rows it will not touch and why, before anything is committed.

## 5. Issues, blockers and what cannot be approved away

`import_issue.severity` is `blocker`, `warning` or `info`. The adapters' issue codes map as follows, and the mapping is part of this specification because the adapters now emit them on real documents:

| Adapter code | Severity | Why |
|---|---|---|
| `NO_HEADER_ROW` | info | the page asserted nothing; it is not an error that a roster is not a schedule |
| `HEADER_CARRIED_FORWARD` | warning | the columns are the previous page's; a person should confirm the page is a continuation |
| `DUTY_COLUMN_NOT_CLASSIFIED` | **blocker for its column**, not for the batch | see 6.2 |
| `REVIEW_COLUMN_AT_EVENT_WITHOUT_REVIEW` | **blocker** | the document and the operator disagree about the competition |
| `DECLARED_INDIVIDUAL_BUT_TIE_PRINTED` | **blocker** | the same |
| `THREE_OFFICIALS_WITHOUT_TEAM_TIE` | warning | the crew is recorded; only the rotation is unstated |
| `CREW_LARGER_THAN_THREE` | warning | recorded as printed, for a person to look at |
| `RESOURCE_DOUBLE_BOOKED` | **blocker** | the document contradicts itself; only the referee knows which line is the misprint |
| `OFFICIAL_REF_NOT_IN_ROSTER` | warning | resolution will ask anyway |
| `ROSTER_REF_CONFLICT` | **blocker** | two documents disagree about who a number is |
| `SESSION_TIME_MISSING`, `RESOURCE_NOT_STATED` | warning | the duty is recorded without the field it lacks |
| `UNREADABLE_CELL` | warning | counted as unread in the ledger, which the preview shows |

A warning may be acknowledged at approval and the acknowledgement is recorded in `approval.acknowledged_issue_ids`. A blocker may not be acknowledged; it is resolved by a person changing something — a classification, a corrected document, an alias — and the plan is rebuilt.

## 6. Gaps found by holding S4's output against S2's schema

These are the parts where the foundation and the adapters do not meet. Each needs an owner decision before S3 is implemented.

### 6.1 A duty block cannot record the time the document printed

*Owner decision: approved. `duty_block` gains the local time and the zone, mirroring `placement`.*


`csdm.placement` keeps the wall clock, the zone and the instant together — `local_time time`, `timezone text`, `planned_at timestamptz` — with a check that for a fixed time all three are present. `csdm.duty_block` has only `local_date date NOT NULL` and `starts_at/ends_at timestamptz`.

An umpire schedule prints `11:00` and names no zone. The zone would have to come from the venue, and the venue is a placeholder because no schedule names it. So a duty block read from a document can record the date, and then it has nowhere to put `11:00` — the one thing every such document states.

**Recommendation:** duty_block gains `local_time time` and `timezone text`, mirroring placement, with the same check — a timed duty block carries all three or none of them. This is additive and small. The alternative, requiring a real venue before any timed duty, makes the common case depend on information the documents never carry.

### 6.2 An unclassified duty column cannot become a duty block

`duty_block.duty_kind` is `NOT NULL`. The reader deliberately withholds the kind where a heading reads `Rev.` and nobody has said whether the competition used video review. So those candidates cannot be written at all — which is right, and is why the issue is a blocker above rather than a warning.

**Who intervenes.** Two different people are involved and conflating them is how a wrong classification gets recorded with full authority.

The person who *knows* is the referee who issued the schedule. The heading is their abbreviation, and at their competition it had one meaning. The person who *can record it* is whoever holds import rights, which in the RC12 matrix is an admin with `schedule.manage`. These are often the same person and sometimes not.

So the engine asks the person importing, and gives them enough to forward the question if the answer is not theirs: the heading as printed, the page and position it came from, the officials listed in that column, the competition, and what the two readings would mean. The batch waits in `WAITING_RESOLUTION` meanwhile; it does not fail.

The operator has two honest answers, and guessing is not among them:

* **Classify it.** Recorded as a `resolution` with `actor_id` and `reason`, like any other decision.
* **Leave it out of this batch.** The column's candidates are excluded, the exclusion is recorded with its reason, and the rest of the document imports. A later batch, once somebody has asked the referee, brings the column in. A single ambiguous heading must not make a 267-cell document unimportable.

Asking once per batch is too often. Three corpus documents from one event carry the same headings, and next season's documents from the same issuer will carry them again. A classification should therefore persist the way an alias does — `csdm.duty_label_map (competition_id, issuer, raw_label) → duty_kind`, with `approved_by` and `reason` both `NOT NULL`, scoped to the competition and never global. The same heading from a different issuer is a different question, because the abbreviation is theirs, not the sport's.

It must not be a default, and it must not be inferred from the heading.

### 6.3 The first import of a competition is a resolution queue

*Owner decision: approved. The alias is keyed by competition and raw reference, so one approval resolves every cell that uses that number.*


Stated in 2.1. The consequence for the workbench is a bulk path: propose all aliases a document implies, each with its evidence — the printed name and association where the form gives them — and let a person approve them as a reviewed list rather than one dialogue per cell. The approval is still per alias, and `reference_alias.reason` is still `NOT NULL`.

### 6.4 `local_time_source` has no home

The adapters record how a time was learned: printed with the duty, read from a neighbouring row, or carried from an earlier block. Across the corpus, 104 of 915 assignment cells — better than one in nine — carry a time no row of theirs prints, inherited from a block above. Counted by session block rather than by cell, the grid reader reports 72 times stated on their own row, 57 on an adjacent row and 40 carried.

The canonical tables have nowhere to record this, and a carried time is materially weaker evidence than a printed one.

**Recommendation:** keep it in `field_evidence` against the time field, rather than adding a column. The evidence tables exist for exactly this, and a reader of the schedule should be able to ask why a duty is believed to start at 11:00.

## 7. Out of scope for the first cut

Contest-level assignments derived from a rotation; reversal revisions; the legacy write-path cutover (`competition_state.write_mode` stays `legacy`, and S3 writes only in an isolated sandbox until a separate decision); multi-competition scoping; and any production deployment. The engine is built and proven against the S2 isolated restore, exactly as the foundation was.

## 8. Acceptance

The engine is accepted when, on an isolated restore of RC12:

1. A real corpus envelope is received, and every candidate appears as a `candidate` row with its assertion unaltered.
2. Resolution produces a queue, and approving one alias resolves every cell that uses that reference.
3. A plan's digest is stable across rebuilds given the same inputs, and changes when any input changes.
4. A plan cannot be committed twice; the second attempt returns the first receipt.
5. A commit under a changed `revision_no` or `permission_epoch` fails as `V11_STALE_PLAN` and writes nothing.
6. An empty diff returns `NO_CHANGE` with a receipt and no revision.
7. Re-importing the same document with the same scope and mappings produces `NO_CHANGE`.
8. A `SNAPSHOT` whose scope covers duties another document asserted produces a warning naming the count, the scope and the source document of each duty it would cancel; the approval records the acknowledgement; and a change in that count makes the approval stale.
9. A committed revision can be reversed: its cancellations are reinstated with their original values, entities a later revision touched or a review depends on are excluded and named, and both revisions remain in the history.
10. A blocker cannot be acknowledged; a warning can, and the acknowledgement is recorded against the approval.
11. Every committed row has an `entity_delta` with its before and after state, and the revision chain has no gaps.
12. Nothing in `public` is written, and the RC12 fixture manifest still matches afterwards.
