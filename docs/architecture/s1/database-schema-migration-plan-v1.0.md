# TTR Log — S1 Database Schema & Migration Plan v1.0

**Date:** 2026-12-18 (Asia/Almaty)  
**Baseline:** RC12 — Final Production Release, PostgreSQL 17.12  
**Status:** S1 DESIGN / READY FOR OWNER REVIEW — not authority for migration  
**Parent:** [CSDM & Import Specification v1.0](../canonical-schedule-data-model-import-spec-v1.0.md), commit 103b78c008b6f87b1ec70b35c771a5bd53648037  
**Repository:** timur-911/ttr-log-staging, design/csdm-v1

## 0. Deliverables and decisions

User authorized S1. This plan translates the CSDM direction into a physical model, migration sequencing and implementation work package. It does not imply permission to deploy or change live SQL. Companion artifacts:

- [schema-design.sql](schema-design.sql): proposed PostgreSQL DDL for private additive model. **Not an executable migration package**: no production run, no write services, no backfill or cutover triggers, no public privileges, no migration history. Its cross-row invariants are specified below.
- [import-envelope.schema.json](import-envelope.schema.json): JSON Schema draft 2020-12 for untrusted source envelope, version 1.0; per-entity semantic types and cross-references in §5.
- [validate-contract.py](validate-contract.py): isolated contract test (1 valid and 16 invalid examples), not DB or identity tests.
- [baseline-manifest.readonly.sql](baseline-manifest.readonly.sql): aggregate SHA-256 baseline manifest, no row contents, for authorized backup/restore comparisons.

Use existing public reference entities, UUID canonical IDs plus bigint legacy crosswalk. Proposed private PostgreSQL schema csdm, revision-protected current projection and append-only deltas, single writer, exact historical review projection. Additive S2 first; S3 transactional commit and manual/review path coordination; public cutover only after full stage gates. No destructive migration. Normative terms MUST/SHOULD as S0.

## 1. Evidence and new findings

Inspected source baseline production commit [47b3c8b6db2c4c1e671ef667ad1706b71c835387](https://github.com/timur-911/ttr-log/commit/47b3c8b6db2c4c1e671ef667ad1706b71c835387), S0 design branch document, earlier closed RC12 [final report](https://github.com/timur-911/ttr-log-staging/blob/901412a4b5d5a89e5bb398183220e2d662e8a31b/db/rbac-11/final-go-no-go-report.md), live schema/columns/indexes, view definitions, grants and aggregate counts (SELECT only). Production DB engine reports PostgreSQL 17.12. Prior audit demonstrated direct multi-request schedule writes, global admin role and team-only review model.

| Baseline metric | 2026-12-18 read-only check |
|---|---:|
| competitions / team_matches | 1 / 63 |
| days / sessions / numeric tables | 8 / 16 / 2 |
| team or crew missing | 0 / 0 |
| NB / FB qualifiers | 47 / 16 |
| native reviews / reviewed matches | 60 / 23 |
| physical supplemental records (all history/statuses) | 198 |
| Combined observations: native + Google Sheets | 130 = 60 + 70 |
| angles | 97 |

These are snapshot evidence, not future fixed thresholds when legitimately adding reviews. Preserve native review IDs, raw measurements, 11 reconciled additional records and approved 36.42° record, outcomes, existing observation keys, supplemental provenance. Live source views security_invoker=true. Existing grants permit authenticated INSERT/UPDATE/DELETE on team_matches, controlled by admin RLS; reviews read/member, write/admin/own subject to RC12. No canonical tables deployed.

**Critical migration dependency (new S1 finding):** ttr_analytics_observations and ttr_analytics_angle_observations currently join team_matches for match_date/table/teams; ttr_supplemental_angles_available uses match_date/table & observed_through_date in duplicate detection. Merely moving a fixture could reclassify supplemental observations and change Combined count. Do not change the current slot or release canonical reschedules until review context and all dependent views, deduplication and exports are switched atomically and compared. Existing RLS/invoker flags preserved. Do not resolve supplemental NULL dates/tables/player identities from inferred schedule facts. 198 physical rows are not 198 active observations.

Other risks: players uniqueness(name, sex) and officials uniqueness(name, association_code) are reference limitations, not proof of identity. competition_entries PK(competition_id,player_id) supports only one team per competition; new event-level entry membership solves discipline/pair modeling without modifying legacy roster rules. Legacy stage strings include literal 5/08, 13/16, etc.; preserve verbatim rather than reinterpreting. No actual start or fixture ID available from legacy qualifier alone.

## 2. Physical ERD / ownership

Postgres schema csdm (not exposed to Data API); no public browser direct permissions. S2 can create it privately in isolated database. Preserve public.competitions, teams, players, officials, profiles, competition_entries, team_matches, ttr_reviews, ttr_sheet_snapshots/observations, ttr_supplemental_reviews and existing views until planned cutover. Public identity tables remain referenced by stable bigint/text; a person can independently be a player and official, no automatic merge. Actor UUID stored as audit value rather than FK to auth.users, so audit retained on account deletion; server checks valid authenticated actor on interactive writes. No actor supplied by source.

```mermaid
erDiagram
 COMPETITION_STATE ||--o{ EVENT : contains
 EVENT ||--o{ STAGE : has
 EVENT ||--o{ ENTRY : registers
 ENTRY ||--o{ ENTRY_MEMBER : includes
 EVENT ||--o{ CONTEST : contains
 CONTEST o|--o{ CONTEST : parent_tie
 CONTEST ||--|{ CONTEST_SIDE : has
 CONTEST_SIDE ||--o{ BOUT_PLAYER : selected
 CONTEST ||--o{ PLACEMENT : history
 VENUE ||--o{ RESOURCE : provides
 RESOURCE o|--o{ PLACEMENT : assigned
 SESSION o|--o{ PLACEMENT : groups
 CONTEST o|--o{ ASSIGNMENT : target
 DUTY_BLOCK o|--o{ ASSIGNMENT : target
 OFFICIAL ||--o{ ASSIGNMENT : serves
 CONTEST ||--o| LEGACY_MATCH_MAP : maps
 CONTEST ||--o{ REVIEW_CONTEXT : protects
 IMPORT_BATCH ||--o{ CANDIDATE : proposes
 IMPORT_BATCH ||--o{ BATCH_DOCUMENT : links
 SOURCE_DOCUMENT ||--o{ BATCH_DOCUMENT : linked
 IMPORT_BATCH ||--o{ IMPORT_PLAN : previews
 IMPORT_PLAN ||--o{ APPROVAL : authorized
 IMPORT_PLAN o|--o| REVISION : commits
 REVISION ||--o{ ENTITY_DELTA : records
 ENTITY_DELTA ||--o{ FIELD_EVIDENCE : supported
 EVIDENCE ||--o{ FIELD_EVIDENCE : cites
```

Cardinalities simplified: exactly two contest sides (A/B) even if TBD; for assignment XOR contest/duty; all scoped links use competition_id + UUID composite FK, and stage/event/venue consistency at FK level where feasible. Current projection fields mutable only through server; revisions immutable. For legacy source, frozen team_matches becomes compatibility anchor not new contest identity.

### 2.1 Tables / physical attributes

Detailed columns/types/checks/indices are in companion SQL; this is ownership and phase map. All FKs default RESTRICT/NO ACTION, never cascaded across TTR or history. UUID IDs server-generated, timestamps timestamptz, local date/time separate, bigint revisions and inherited IDs (JSON string when arbitrary bigint; envelope base_revision limited to safe JS integer). No public writable new tables.

| Table | Purpose and physical key | Guard |
|---|---|---|
| competition_state | PK competition_id text; revision, mode, permission epoch | one lock row |
| event | PK uuid; unique competition/code | team/singles/doubles |
| stage | uuid; scoped event/source_key | preserve raw stage |
| venue | uuid; scoped code | explicit placeholder, not venue fact |
| resource | uuid; scoped venue/code | arbitrary table labels |
| session | uuid; scoped session code/date | time bounds only if known |
| entry | uuid; scoped event/code, kind, legacy team FK | no global abbreviation identity |
| entry_member | scoped entry/player PK | team ≥1, single 1, pair 2 when confirmed |
| contest | uuid; scoped event, stage, parent/ordinal | stable identity, unknown status |
| contest_side | scoped contest/side PK | A/B distinct, typed selector or entry |
| bout_player | scoped contest/side/player | selected players only when known |
| placement | uuid; contest scope, temporal fields, previous statuses | one active; fixed collision index |
| duty_block | uuid; scoped code, resource/session/time | no contest required |
| role_definition | role_code text PK | controlled role vocabulary |
| rule_profile | uuid; competition/event/version | immutable semantics for roles/rotation |
| assignment | uuid; official, role, XOR target, role slot and bout range | partial active unique indexes |
| legacy_match_map | legacy competition/bigint PK; unique contest | one-to-one persisted |
| entity_key | scoped kind/uuid PK | register concrete entity in transaction |
| external_identity | issuer/namespace/kind/key scoped PK | only approved mapping |
| reference_alias | uuid; scoped provider/raw name and dates | no inferred aliases |
| import_batch | uuid; origin/scope/adapter/base/state/actor | server lifecycle |
| source_document | uuid; scoped SHA-256 unique and object key | private immutable bytes |
| batch_document | scope/batch/document PK | allows same bytes reused in plans |
| candidate | scope/batch/local key PK | raw assertion JSONB |
| evidence | uuid; batch and locator/source kind | document/manual/legacy/derived |
| resolution | uuid; candidate, decision, reason | append decisions |
| import_issue | uuid; batch and severity | blocker queue |
| import_plan | uuid; batch/base/digest/epoch/expiry | immutable preview |
| approval | uuid; plan/actor/acknowledgements/expiry | actor-bound |
| revision | scope/revision_no PK; batch unique | monotone; parent = previous |
| entity_delta | uuid; revision/kind/id unique | before/after JSONB no deletion |
| field_evidence | scope/delta/field/evidence PK | complete provenance |
| commit_receipt | scope/idempotency UUID PK; unique plan | atomic exactly-once effect |
| audit_event | bigint ID; scope, redacted detail/time | append-only events incl. failure |
| review_context | review uuid PK; scoped contest, optional child, revision, context JSONB | historical anchor; controlled correction only |

Additional cutover objects (not DDL in additive draft): canonical_contest_id nullable then validated on public.ttr_reviews; optional child link in context; public.ttr_review_context_v1 sanitized row-level projection for invoker views, keyed review_id, competition_id, contest_id and context fields listed §4.5. RLS on public projection initially exactly existing member read, no browser writes; private csdm.review_context retains audit provenance. Existing legacy match FK retained with nullable match_id only in new-client cutover. Add composite FK (competition_id,canonical_contest_id) to csdm.contest and review validation; review FK references private schema via controlled migration, no browser private table grants. New competition grants not activated at S2.

### 2.2 Database vs service invariants

| Enforced by DDL | Enforced in S2/S3 database guard / transaction service |
|---|---|
| PK/unique, scoped FK, NOT NULL, status and XOR CHECK | phase transitions, exactly 2 sides, selector lineage/cycles, parent team_tie and child roster, entry counts and event-kind agreement |
| one active placement, fixed same table instant uniqueness | interval overlap (definite only), local date/time/zone/offset consistency, session/venue consistency, predecessor sequence & cycles, no arbitrary reassignment |
| exact active role slot uniqueness | role cardinality, inclusive bout-range overlaps, exclusive simultaneous official duties, role scope, explicit per-bout override and rule-profile compatibility |
| entity registry FK | registry kind concrete row match; normalized key namespaces & validity; field evidence for every asserted change; no history rewrite |
| revision monotone arithmetic | compare head, require continuous parent exists (0 means no published revision), single committed batch/plan, provenance consistency, correct actor, status and digest |
| FK from context to contest/revision | immutable protected facts, child belongs to parent, review identity binding, controlled correction/delete and tombstone maintenance |

S2 must implement guard functions/constraints for structural cross-row checks before allowing any canonical write other than verified backfill. S3 mandatory checks on all write paths incl. manual edit, review insert/edit/delete and rollback. Exclusion constraints not used as blanket rule: NB/FB windows uncertain; known fixed overlap includes explicit duration only. Use index/row locking plus server validation to avoid false certainty. Missing expected_end is not a duration. Source profile validates timezone via pg_timezone_names plus explicit offset/ambiguous local time handling. For legacy FOLLOWED_BY, sequence_unresolved allowed only baseline origin with issue marker; no new FB publication without predecessor or verified order.

Status unknown is deliberate addition to S0 (§2.2 had planned/confirmed/...): RC12 has no reliable status field; do not label completed solely from elapsed date or absence of review. Child bouts under team event use kind singles/doubles, same parent event and team sides; bout_player enforces actual roster when asserted, not standalone pair entry. Standalone singles/pairs use event entries. Unresolved legacy rules (e.g. parity crew) recorded as existing operational profile, not fact of actual assignment per bout.

### 2.3 Index and performance plan

Primary and unique keys already produce indexes. DDL adds calendar partial index by competition/date/resource/time active only, fixed-slot partial unique, assignment official and duty indexes, contest event/stage, entry member player, reference alias lookup, external key reverse lookup, issue queue, audit history, context contest. S2 add FK-support indexes that EXPLAIN and deletion/update paths justify (e.g. evidence batch/candidate/document, revision and entity deltas, approval batch, placement predecessor); avoid redundant duplicate PK-prefix indexes. Large indexes on existing hot tables created outside blocking transaction with explicit concurrent-index runbook; check invalid indexes after failure. For new empty private tables normal creation. Test exact critical queries with EXPLAIN (ANALYZE, BUFFERS) only on staging/synthetic read cases; p95 per S0, no >10% median comparable RC12 page regression. No eager new browser dependencies, no raw evidence in general list projections. Realtime publishes committed revision only, not intermediate private writes; existing Realtime schema untouched. Retention of draft evidence and source objects is owner policy gate; do not delete active history or invalidate verified evidence.

## 3. RBAC and transaction authority

### 3.1 Access matrix

| Operation | Admin | Match Official | Observer | anon |
|---|---|---|---|---|
| RC12 read schedule/review/analytics | yes | yes | yes | no |
| create/update own review | yes | yes | no | no |
| update any/delete review | yes | no | no | no |
| upload/resolve/preview/approve/commit schedule | yes, governed endpoint | no | no | no |
| import provenance, source bytes and history | yes, scoped endpoint | no | no | no |
| modify raw canonical tables or audit rows directly | no | no | no | no |
| reference manage | RC12 authorized path | no | no | no |
| login audit | independently entitled | independently entitled | independently entitled | no |

No change to existing role matrix until coordinated cutover. At S2 private schema not exposed, revoke PUBLIC/anon/authenticated/service_role direct access, RLS enabled every table, default privileges checked for creator/migration role, no client secret. S3 server-side endpoint using dedicated restricted DB login (not postgres or bypassrls; least privileges, no arbitrary SQL) and transactional functions in private schema. Maintain isolated NOLOGIN owner and minimal executor role; prefer SECURITY INVOKER with narrow privileges/RLS; if truly necessary narrow private privileged function with fixed search_path, explicit auth check and EXECUTE revocation from PUBLIC. Public endpoint must not accept asserted actor, role, revision digest or SQL as authorization. Server verifies session with trusted Supabase auth mechanism; checks profiles row locked FOR SHARE against revocation. Server obtains actor_id from verified session, never source. No direct authenticated canonical DML, no new grant to global service role. Explicit grants/policies and advisors verified in S2/S3, not implied by draft. Private schema cannot be exposed through arbitrary public invoker view; sanitized public projection with actual RLS for legacy analytics, authorized server query for new workbench. No RLS bypass from view owner.

RC12 current global membership is NOT tenant isolation. New multi-competition production blocked until owner-approved competition membership/role grants (future scoped roles and RLS on existing read projections too), negative cross-scope tests. During S2/S3 same single-competition behavior only. Auth session expiry and live role checks, approval actor-bound, separate review correction and source admin authorization. No auth role changes here.

### 3.2 Atomic concurrency design

S3 uses ordinary transactional isolation with explicit serialization on competition_state row FOR UPDATE, short transaction. Before lock actor/profile check with row lock FOR SHARE (profile mutation conflicts); lock order for all new services actor profile then competition (sorted if multiple, although one competition per plan); no cross-competition import. Then plan, batch and affected entities in stable key order. Review mutations share exact competition lock before protected references validation; admin delete/patch and manual schedule editor use same service. Avoid legacy direct writes bypass by maintenance + revoke direct authenticated writes at coordinated S3 cutover, with compatible new clients. No active canonical commits while legacy writes authoritative. For review migration guard that needs old direct path temporarily, operational maintenance or proven serialized trigger only; do not hold comp lock after acquiring arbitrary review row locks or wait on rows held by conflicting old paths. Review authorization/role revocation checked in same transaction. Tests with two DB connections for import/import and import/review, adversarial ordering.

Commit sequence:
1. Verify session outside txn; within txn authorize live profile, take lock; verify owned plan/approval scope and actor and recompute request digest. Check receipt as step 2 before rejecting expired or stale plans. For a new commit only, assert write_mode=canonical, plan/approval unexpired, expected revision/permission epoch, server-calculated plan digest and immutable sources.
2. Check receipt by key: same request digest+actor authorized → same outcome even if approval expired; for exact already committed plan with different key return existing receipt (no second effect); different request/key reuse blocked. Order replay checks before rejecting stale/expired approvals; still authorize live actor.
3. Re-read current refs, blockers, warning acknowledgments tied to frozen plan, review protection and conflicts under lock. Do not hold lock for OCR/extraction or network. Reject stale plan if base changed; new preview/approval mandatory.
4. Apply approved ops using typed fields (not arbitrary SQL or JSON patch supplied by browser); update current state, register entity keys, evidence, immutable deltas; revision increment exactly once if changes. NO_CHANGE receipt, no new revision; mark batch terminal.
5. Store commit receipt/status and redacted audit success in same transaction. Emit revision notification after commit; clients recover by fetching latest revision. On error rollback all; separately persist typed failure event, never partial revision. Timeout query receipt using authenticated status endpoint before retry. Commit uses plan_id/digest/idempotency UUID; unique plan & batch; separate retry draft not reuse approval.

Guard against direct privileged changes with append-only history grants/triggers; record source object digest, expected before_state and all field evidence in same transaction. Test no-op, stale, replay, network timeout, partial fault and concurrent review. Idempotency belongs to canonical request, not raw filename or SHA alone. Snapshot deletion is proposed cancellation only, always reviewed, never hard delete. Reverse is compensating new revision, revalidates subsequent changes.

## 4. Migration work packages, data mapping and cutover

### 4.1 M0 — freeze, baseline and restore

S2 begins only after user approves S1. Pin RC12 source and SQL security baseline, backup source & environment manifest on owner-controlled encrypted storage (not Git), verify independent restore to isolated PG17.12 compatible Supabase image; use pinned versions, CLI help and generated migration names, do not invent migration timestamps. Block accidental production targets by explicit host/project denylist, physical isolation and separate credentials. Save schema-only dump incl. permissions, functions, views, triggers, policies, publications; backup rows and storage descriptors, checksums, capture source/destination versions and UTC timestamps. Auth and production backup sensitive, test in isolated restricted local restore; CI uses synthetic or sanitized data. Run read-only manifest under repeatable read to compare full-row hashes / key counts before and after. Byte-level PDF fixture hashes recorded after acquiring original files; do not fabricate them. Legacy immutable report correction retained. No production snapshots stored in Git.

### 4.2 M1 — additive foundation (S2)

Generated migration groups (logical names only; CLI creates filenames): foundation private schema + scoped FKs/indexes; roles/history/source schema; semantic guard functions and baseline-only authorization; shadow backfill helper and manifest comparator. Use transactional DDL where safe, separate concurrent index changes if required. S2 owner migration role can create private state; no member web access. No modification to public legacy SQL writes/reads and no mutation to ttr_reviews by backfill. Additive implementation on isolated restore first; database advisors, pg_catalog ownership checks, protected role/grant checks. Backfill uses deterministic natural mapping keys within a competition and persisted UUIDs: INSERT conflict only on same verified identity; compare existing mapped contents on rerun, error if unexpected drift; never overwrite existing canonical rows to mask mismatch. Backfill required even if unknown fields (flagged). Record imported baseline as revision 1 with batch origin migration, system actor explicitly null and reason/source evidence from legacy DB; revision 0 reserved no publish. No accepted upload/approval for system backfill; narrow migration-only role and log, not available to web. Source capture is SQL snapshot fingerprint, not pretend PDF.

| Legacy source | Canonical mapping | Preserve/notes |
|---|---|---|
| competitions.id / timezone / dates / regulation_version | competition_state FK to existing | names/versions remain unchanged |
| one team competition | event code legacy-team, kind team | event structural label, not invented organizer event ID |
| stage text | scoped stage.source_key + exact label | G1/G2 etc; unknown classification flagged |
| no physical venue ID | placeholder venue explicitly is_placeholder=true | no inferred hall name |
| table_number | resource code legacy-table-N, int table_number | legacy table label preserved |
| session_number + date | session stable scoped key with date | check same legacy number across dates, no assumed interval |
| teams / entries | event-scoped team entries + entry_member from competition_entries | existing roster IDs and association unchanged |
| team_matches id | map one stable uuid contest per row; team_tie; status unknown | 63 IDs no regeneration |
| team_a / team_b | contest_side A/B with entry, TBD if actual null | original orientation immutable for reviewed |
| crew FK columns | assignment roles U/AU initial planned | snapshot scheduled crew; preserve parity profile only RC12 |
| match_date / scheduled_time / NB | placement date/time, NOT_BEFORE, UTC lower bound using competition timezone | 47 rows; not actual start |
| FB | FOLLOWED_BY, displayed local_time, no planned_at; sequence_unresolved unless independently verified | 16 rows, no fabricated next-match chain |
| ttr_reviews | no data write S2; private review_context points to mapped contest | preserve current old reporting snapshot, not proven historical match-time context |
| individual_match_number | keep ordinal and discipline in review; optional child link null | no invented bout or roster |
| supplemental rows, source sheet snapshots/views | unchanged | 11 missing values unchanged, no false canonical links |

Each row or field change gets evidence (source_kind legacy_db with stable table/key/column locator, baseline fingerprint, original value). Entity_key for each entity, provenance for side/member changes via whole owning entry/contest aggregate snapshots; deltas include side/member arrays and order, deterministic. Per-record UUID map and entity counts across rerun unchanged. Validate FK consistency, no duplicates, exact projection back to original columns (including qualifier and stage), zero unmatched reviews; restore baseline row-level check. Shadow stays unpublished while legacy active; refresh/reconcile legacy source at freeze if source changed, compare snapshots under explicit new migration revision; don't blindly overwrite dual states.

### 4.3 M2 — parity gate and staged writer (S2/S3)

Compare source to restored legacy and canonical-to-legacy reconstruction:
- FULL OUTER JOIN by (competition_id,legacy_match_id); compare original stable IDs, dates/times/session/table/stage/teams/crew/NB/FB including NULL using IS DISTINCT FROM.
- Before/after original public tables equal at S2 (row hashes incl. review UUID, creator, timestamps, decision/measurement). For tables with new columns later compare original-column projection rather than to_jsonb including new fields; compare observation keys and **all** output fields for views, including Google Sheets dedup state, classifications and caller/role. Different observed counts after genuine user additions compare via captured baseline subset + independently reconciled delta.
- Test membership RLS using admin, match_official, observer, unapproved authenticated and anon; actual API and browser harness RC12; privileges/no raw evidence. Re-run RBAC-11 suite gates incl. 117 real API scenarios and 12 browser tests as appropriate with baseline scope; don't claim prior RC12 PASS proves new stage.
- Repeat backfill twice no added entries/maps/deltas; snapshot and hashes same; deliberate mismatch raises blocking error; run advisor + PG restore checks. Canonical write mode still legacy, no general service writes. S3 implement lock writer while isolated; tests C14–22, C28. Only S3 readiness permits maintenance switch on staged environment.

### 4.4 M3 — compatibility and review schema switch (S3/S5 phased)

No live dual-write. Keep public.team_matches and immutable crosswalk for RC12 IDs; after cutover legacy table is baseline identity anchor and no direct updates; old clients forced refresh/upgrade before accepting writes. New compatibility API reports live canonical schedule (legacy view fields only for mapped contests and representable labels/times), uses current canonical ID context rather than slot identity; v1 RC12 exports kept for existing competition, v2 new contests expose canonical ID and optional legacy match_id. New standalone and new team contests need no synthetic legacy row. For UI/analytics versioned new consumers; do not expose a partial compatibility projection as full schedule. Legacy SQL FK retained for old rows; new review receives canonical_contest_id, match_id nullable only for unmapped new contests after fully migrated API/validators. Add and validate canonical FK with NOT VALID then VALIDATE where supported; backfill canonical_contest_id via map under maintenance (preserve existing audit identity/timestamps by controlled migration, do not fire old validation to overwrite metadata; explicit staging-only demonstration and audited maintenance method). Existing review created_by/created_at/updated_at/updated_by and fields exact; if trigger-safe metadata preservation cannot be proven, use link table and defer column alteration. Do not disable protections under normal access. Never drop legacy unique key/FK in S2. After backfill set NOT NULL canonical reference at cutover; require equality with legacy map when legacy match_id present. New review path validates canonical context rather than old team_matches; use scoped contest and actual approved crew/roster, for standalone event allow appropriate participants by entry kind instead of legacy competition_entries restriction. Existing public composite FK (competition_id, player_id) to team competition entries is incompatible with new non-team participants if not represented there: replace with canonical event-roster validation in same cutover, retaining global player FKs and explicit guard for historical legacy reviews. Replacement FK/trigger strategy tested with both team and individual cases before enabling individual registration; do not fabricate competition_entries. Existing review identity guard remains, expand to canonical linkage as immutable except separately authorized correction.

### 4.5 M3A — review-snapshot projection and analytics parity (mandatory before schedule reschedules)

At baseline capture *same values shown by current RC12 views*, including competition/contest/legacy match IDs, side A/B, match_date, table_number, stage, displayed time/NB/FB, discipline and ordinal, actual review umpire/assistant/challenger/subject/role as recorded, plus caller attribution and challenger/subject team projection. Distinguish historical basis legacy_baseline (observed current schedule at migration, not event-time fact) or at_review_entry for new records; actual measurement/decision/outcome kept in native review, never modified by schedule. Optionally store labels used for review historical display; not rewrite verified identity mappings. Context correction only in separate reviewed/admin workflow with prior value/reason/audit; authorized review caller/measurement/decision corrections use RC12 policy and recalculate outcomes as legitimate changes, not as schedule changes. Deletion keeps private audit tombstone, public projection filtered/deleted in same authorized transaction, no ghost analytics rows. Review_context FK contest restrict; no review FK so private history can survive RC12 admin deletion, explicitly enforce no phantom public context via join to existing ttr_reviews and trigger/transaction.

Create sanitized public.ttr_review_context_v1 (review_id PK/FK to native review, competition_id, canonical_contest_id, snapshot date/table/team sides, relevant subject/challenger team mapping, source basis/revision, nullable label fields; FK ON DELETE CASCADE acceptable for *public cache only*, private history retained). Apply member read RLS and no browser mutation; via trusted writer only; verification of scope join. Keep public analysis views security_invoker=true and existing output columns/types/order via explicit select lists. In both live view native branches replace join-derived match date/table/side with sanitized snapshot. In ttr_supplemental_angles_available replace native team_matches date/table with snapshot in dedup predicate including observed_through_date; preserve exact AND/OR grouping and latest snapshot/status logic, caller role/angle/outcome comparisons; no dedup on guessed values. Existing supplementary angle legality and challenge classifications unchanged. Review UI journal/export/dashboard/stats may read app.js current match joins as well; adapt to snapshot for recorded context; current schedule separately labeled. Confirm 130 total, 97 angles, 60/70 source counts and per-observation exact values at captured baseline. Test moving reviewed match across date/table, decline participant changes, crew replacement history; verify unchanged historical projection and no Google Sheets dedup drift. If parity fails, block cutover. Not a change of DEI method/regulation.

### 4.6 M4–M5 — release, rollback and operations

S4 adapter/workbench, S5 individual/multi-competition, then S6 OCR/AI. Staging feature flags default false. Before production: maintenance mode, stop old clients and in-flight jobs, fresh encrypted backup and independently verified retrieval/restore, manifest compare and delta incorporation; auth role/permission validation; coordinated server/client/schema deploy; run smoke and actual user role tests; separate owner go/no-go, no implied authorization. Disable canonical schedule writes if invariant mismatch. Monitor stale-plan errors, denied accesses, importer counts, parity diff, review saves, revision notification, cache/unsaved state and latency. Reopen only after checks. Maintenance and rollback owner operations independently verified.

Rollback matrix:
| point | recovery |
|---|---|
| before schema | no change |
| S2 shadow only | disable feature; preserve evidence, drop only disposable shadow on isolated restore after verified backup and dependencies (no CASCADE in production) |
| before first canonical commit | restore flags/legacy API if legacy projection unchanged; reverse additive public changes only if verified compatibility, otherwise forward fix |
| after canonical commits, no new nonrepresentable data | compensate via validated new revision, replay/prove every post-cutover review and source delta to legacy projection; reverse writer only after exact round-trip check |
| new standalone/nonrepresentable contests or reviews | no lossy rollback to RC12; maintenance and forward fix / compatible previous canonical version; never overwrite database with pre-cutover backup without explicit recovery plan covering every post-cutover write |
| infrastructure disaster | restore verified backup + replay audited subsequent transactions from retained log/WAL/exports per tested RPO/RTO; reconcile keys/receipts; owner accepts recovery boundaries |

Declare backup verification, RPO/RTO, restore time, source retention period and downtime with owner at S2/S7 before production. No blanket CASCADE or destructive down migration after real data. Rollback evidence includes restoration checks, separate rollback rehearsal and proof of repeated forward.

## 5. Import API / contract design

JSON Schema companion defines exact envelope keys and transport assertions, source media/coverage/scope/evidence, rejects unknown top-level and candidate control fields, unknown major, invalid dates and hash structure. FormatChecker needed for uuid/date. Major changes require explicit new adapter compatibility; candidate records are untrusted, server rejects unknown per-entity fields, references resolve only from approved server registry. Identity object is clues not authority; schema deliberately permits typed extension within asserted value/identity, semantic validation mandatory. Null assert invalid; absent = no assertion; explicit CLEAR with reason + allowed field only. Coverage unit = source data block (row or cell group), not candidate count: source block can emit several candidates. Every block disposition counted once; nondata/header explicit ignored; per-section sum equals global; snapshot completeness verified by evidence not asserted counters. Envelope capped by size, source/row limits and depth/token limits; source hash checked against server-stored bytes. Per-candidate asserted evidence mandatory, matches source doc locator and type, no forged canonical IDs. Model fields accepted for adapter proposals, not physical column patch. Proposed typed semantic contract:

| entity_kind | asserted field whitelist (logical, not direct SQL); identity requirement |
|---|---|
| event | code, label, kind, category; issuer+event key or approved mapping |
| stage | event, source_key, label, kind, ordinal; event scope plus key |
| venue | code,label,timezone; competition + venue key |
| resource | venue, code,label,kind,table_number; venue+resource key |
| session | code,label,local_date,venue,starts_at,ends_at; scoped session key |
| entry | event,code,label,kind,team_ref,members; source entry key; member refs not inferred |
| contest | event,stage,kind,status,parent,ordinal,sides,bout_players; external match or supervised identity |
| placement | contest,venue,resource,session,local_date,time_kind,local_time,timezone,offset,window_end,expected_end,predecessor,resource_order,status; established contest/placement identity |
| duty_block | code,duty_kind,date,session,resource,starts_at,ends_at,status; scoped duty key |
| assignment | official,role_code,target,role_slot,bout_from,bout_to,effective_from,effective_to,status,source_role_label,profile; established target + role occurrence |
| rule_profile | event,version,rules; no source auto-publication; explicit reference-admin authorization |

Reference values: raw source clue object (raw_name/association/issuer/external_key) or local candidate reference with explicit kind; only resolver produces canonical UUID/bigint. No accepted raw asserted ID as trusted mapping. Scalar labels and codes nonblank, bounded; integer positive and safe range; dates/local times ISO strict; timezone checked against IANA and validated offset; times UTC only explicit reliable instant; status/enums as DDL; arrays of typed members/sides; participant selectors reference known bracket lineage or explicit unresolved text; clear only nullable, not identity/ownership/confirmed reviewed sides. Profile rules validate per role, explicit exclusive roles and rotation; rule_profile cannot be silently modified by document. Adapter mapping replaces source terms with canonical vocabulary, origin + evidence. Resolve role labels or unknown, never use guesses as assertions. One contract semantic validator factory and typed per-kind schema tests is S2/S3 implementation; no live extractor implemented here.

Proposed endpoint request/response contract (names not deployed, HTTPS/authenticated). Private service invokes one transaction. Use 409 conflict/stale, 422 validation blockers, 403 unauthorized, 404 scoped nonexistence, 429 limits, 500 failure redacted. Clients not allowed to set actor/modifier role. No raw source contents in error logs.

| Endpoint | Client input | Server output |
|---|---|---|
| POST /v1/schedule/batches | competition, scope, coverage mode, uploads/descriptor | batch_id, server docs/digests/status |
| POST /batches/{id}/extract | registry profile choice | candidate set with evidence, issues, coverage |
| POST /batches/{id}/resolve | candidate choice + reason | resolution IDs, unresolved/blocker counts |
| POST /batches/{id}/preview | base_revision | plan_id/digest, expiry, ops counts, issues, field diffs |
| POST /plans/{id}/approve | digest, acknowledged_issue_ids | approval_id, expiry, actor-bound |
| POST /plans/{id}/commit | digest, approval_id, idempotency_key UUID | receipt, status, revision_no string or null, per-op totals |
| GET /batches/{id}, /receipts/{key}, /revisions?cursor= | scope, opaque cursor | authorized results, no private other scope |
| POST /revisions/{n}/reverse-preview | selected ops + reason | new validated plan, not rollback SQL |

Server plan payload: immutable canonical version, competition/base revision, batch_id, adapter/rules/normalizer/authority versions, sorted entity operations with IDs and expected before/after, sorted evidence/resolution IDs, issue list/severity, coverage and source SHA references. Hash canonical representation (UTF-8 deterministic key sorting, exact bigint/numeric string encoding, no timestamps from serialization unless semantically relevant; specify algorithm with cross-language vectors at S2). Approval expires with plan, default suggested 30 minutes reviewed at S3, repeated preview new digest. Batch and plan status transitions server-only. Canonical write endpoint accepts no arbitrary field JSON patch, only stored plan reference. Idempotency request hash binds approval, plan, scope and actor; after success authorized replay returns prior answer without new commit. Semantic validation and access check still required for replay receipt disclosure. Exact transport schema and 17 tests available; operation-level OpenAPI/response schemas and typed test vectors are S3 deliverable, not currently deployed.

## 6. Tests, fixture manifest and acceptance

| Gate | Required measurable evidence |
|---|---|
| S1-D1 | S0 traceability (15 gaps mapped), SQL draft covers logical entities, no production statements executed, root-only docs commit |
| S1-D2 | JSON schema meta-validation + 17 synthetic envelope cases pass; invalid fields/IDs/evidence/counts rejection |
| S2-F1 | isolated PG17 apply/restore, catalog FK/check/index/RLS/role inspection, migration idempotency method, no public API impact |
| S2-F2 | backfill 63 map pairs/60 contexts (baseline), no invented bout/status/location/crew; exact row-level reconstruction/manifest, rerun unchanged |
| S2-F3 | 16 FB unresolved or evidence-resolved with no fake time instant, 47 NB lower bounds, dates/qualifiers exactly reconstructed |
| S2-F4 | protected TTR source bytes/rows/metadata unchanged, 130/97/60+70 views exact; backups/rollback rehearsal |
| S3-T1 | C14–22/C28, import/import and import/review fault injection separate connections, no partial rows, receipt replay safe |
| S3-T2 | C20 authorization/ direct API bypass tests, check RLS/profile revocation/other scope/expired approval, advisor review |
| S3-T3 | review context/canonical projections; reschedule test preserves all historical values/dedup counts; actual correction path works; legacy client denied safely |
| S4-A | C01–06/C10–16/C23/C27; independent annotated real corpus, matrix/rows/multipage/assignment-only/duty |
| S5-M | C07/C25–26 plus real RC12 exports/journal/dashboard/identity/caches, individual and scoped member tests |
| S7 | restored backup and rollback, current snapshot parity, performance baseline, owner smoke/go-no-go |

Fixture inventory (not claimed acquired/hashed): original Chengdu Day 1/2/6/7/8 umpire PDFs; 2026_XTWC_Schedule_final_neutral_1.1-1.pdf; source reports + approved supplemental reconciliation; synthetic non-Chengdu XLSX/CSV/JSON, two-session and >2-table, scanned/unknown; eventually real non-Chengdu team and individual formats where permission available. On S2 acquisition store manifest {fixture_id, source_file_name, sha256, size_bytes, rights/sensitivity, adapter version, expected independently annotated rows/evidence, expected issues, test IDs}; hash actual bytes, not file names. Keep sensitive fixture originals out of Git; synthetic data in repo, locally stored private sanitized manifests/fixtures for real cases. Freeze exact expected rows/ids from independent annotation, not adapter self-test. No fixtures reprocessed in S1. S0 acceptance matrix C01–C28 applies; S1 test results only transport checks, not migration correctness.

## 7. Owner decisions / milestone close criteria

Recommended decisions made for design: private csdm namespace, UUID crosswalk strategy, no automatic actor impersonation, explicit unknown legacy status/placeholder venue, preserve RC12 review/analytics context from baseline rather than reconstruct unsourced past, scope PATCH default, canonical source of truth only after coordinated cutover, dedicated database role and sanitized RLS projection, per-competition shared row lock, write receipts. These are reviewable design choices, not existing implementation. Real fixture corpus/retention, exact role profile definitions, auth membership model, public projection physical DDL and cutover trigger implementation, per-kind JSON validation and API response schemas, lock/load tests, full SQL execution and backup/recovery evidence require S2/S3/S5 approvals and implementation. S0 parent spec retains proposed status; user authorization to proceed S1 treated as architecture direction, not permission to deploy.

S1 produces a controlled design package only. Static package checks passed: 35 proposed table names match the physical dictionary, internal FK targets exist in the draft, RLS/revoke statements present, no legacy DML/DDL in draft; all 17 transport cases pass. The SELECT body of the read-only manifest ran successfully against RC12 (10 datasets, every key distinct; 155 players and competition entries, 19 officials, 20 teams; no raw rows returned). The full snapshot/restore session wrapper and parity comparison remain S2 tests. No PostgreSQL runtime or Supabase CLI present in selected workspace; therefore no executable migration or SQL syntax/runtime PASS claimed. Static DDL review only (declarative keys/checks and table-to-document coverage); schema-plus-transport validation cannot establish SQL compilation, transactional protection, privileges, or migration correctness. Generate actual migrations using target CLI on isolated restore in S2; feature remains off. Production RLS/SQL/records/site and main branches untouched. Consulted current Supabase changelog and documentation on RLS/private schema/view behavior; check exact runtime configuration again during implementation:
- https://supabase.com/changelog.md
- https://supabase.com/docs/guides/database/tables
- https://supabase.com/docs/guides/database/postgres/row-level-security
- https://supabase.com/docs/guides/database/functions
- https://www.postgresql.org/docs/17/ddl-constraints.html

**Next gate:** owner review of S1; if approved, S2 — Database Foundation (isolated local restore, executable additive migration/backfill, manifest parity, regression). Do not proceed directly to production or S3.
