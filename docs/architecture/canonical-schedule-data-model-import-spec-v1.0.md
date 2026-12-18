# TTR Log — Canonical Schedule Data Model & Import Specification

**Version:** 1.0 (proposed specification, for owner approval)  
**Date:** 2026-12-18  
**Baseline:** RC12 — Final Production Release  
**Language:** Russian, normative identifiers in English  
**Status:** DESIGN ONLY — no authorization to migrate or deploy

## 0. Decision summary

Цель: принимать расписания соревнований и работы tournament officials независимо от конкретного вида документа, не изменяя ядро TTR Log при появлении очередного шаблона. Расписание матчей и график работы арбитров — связанные, но самостоятельные источники. Импорт допустим и когда документ содержит только назначения, а не участников матчей.

1. Постоянная идентичность матча отделена от его места и времени; назначение — отдельная сущность.
2. Единый канонический контракт (CSDM) отделён от физических таблиц, пользовательского UI и форматов документов.
3. Импорт всегда проходит extraction → normalization → resolution → validation → preview → explicit approval → atomic commit. Неизвестный формат не означает автоматическое принятие неизвестных данных.
4. Production RC12 и существующие TTR, Combined dataset, RBAC и отчётность сохраняются. Ни один импорт не меняет TTR-события.
5. Версионность, доказуемое происхождение поля и обратимый журнал изменений обязательны; OCR и ИИ — инструменты извлечения, а не принятия решений.
6. Сначала технический design review, затем Database Schema & Migration Plan в отдельном цикле разработки. Ниже логическая модель, **не исполняемый DDL**.

Термины: MUST — обязательное требование; SHOULD — предпочтительное; MAY — опциональное. В документе «матч» = contest; «командная встреча» = team tie; «индивидуальная игра» = singles/doubles bout (не game/set). «Competition» в CSDM — конкретный выпуск турнира; «event» — его дисциплина/категория; «session» — операционный интервал, не идентификатор матча. «Assignment» — назначение официального лица, не подтверждение фактической работы.

## 1. Baseline, evidence and scope

### 1.1 Проверенная база RC12

- Production [47b3c8b6db2c4c1e671ef667ad1706b71c835387](https://github.com/timur-911/ttr-log/commit/47b3c8b6db2c4c1e671ef667ad1706b71c835387), branch main; release record [Final Go/No-Go](https://github.com/timur-911/ttr-log-staging/blob/901412a4b5d5a89e5bb398183220e2d662e8a31b/db/rbac-11/final-go-no-go-report.md) confirms GO/CLOSED and owner-reported 10/10 smoke. Frozen RC12 staging: 91b403c985e6e824dbf56f13d04a501cbdae64d3; staging documentation head inspected: 3507bb3d38f8ec8de361bb326a360b0cbdfd399b.
- Original architecture audit baseline: bb3ffec253c1f5e91138523b218d8a4cb4967bd6. Comparison to RC12: importer changed only 2 lines added + 2 deleted; frontend underwent larger page/RBAC changes.
- [schedule-import.js](https://github.com/timur-911/ttr-log/blob/47b3c8b6db2c4c1e671ef667ad1706b71c835387/schedule-import.js#L3-L125): three Chengdu branches; fixed dates, geometry, T1/T2; one-day constraint; name + association lookup; slot-based match lookup; one exception for Day 7 creation; cumulative multipage count bug; preview in memory; repeated individual writes with partial-success message.
- [app.js](https://github.com/timur-911/ttr-log/blob/47b3c8b6db2c4c1e671ef667ad1706b71c835387/app.js#L298-L317): team context and parity-based crew rotation; competition constant line 6; timezone logic lines 430, 508; manual schedule update line 489. RBAC/cache resources must remain compatible.
- [permissions.js](https://github.com/timur-911/ttr-log/blob/47b3c8b6db2c4c1e671ef667ad1706b71c835387/permissions.js): schedule.manage/import admin-only; observer and match_official read; UI not authorization boundary.
- Live Supabase TTR Log public metadata queried read-only on 2026-12-18: team_matches bigint PK, unique (competition_id, match_date, scheduled_time, table_number), ttr_reviews composite FK (match_id, competition_id) to team_matches; no user-defined trigger on team_matches. Review triggers ttr_00_guard_review_identity and ttr_validate protect identity fields and validate current team membership/decision; no schedule transaction protection. Existing team_matches policies admin ALL and member SELECT. profiles has global role, not competition membership; project-wide isolation per competition is future design, not a currently delivered feature.
- Snapshot counts: 1 competition, 63 team_matches, 60 native ttr_reviews in 23 matches, 198 physical supplemental rows across stored history/statuses, 130 rows in ttr_analytics_observations and 97 ttr_analytics_angle_observations. **198 ≠ count of active additional challenges.** Prior reconciliation: 130 = 60 native + 70 supplemental, including 11 incomplete source records; schedule migration must not deduce missing dates, tables, players or angle interpretations. The approved 36.42° FENG Yi-Hsin (TPE), KOH Shaun record remains unchanged.

### 1.2 Scope / non-goals

V1 contract covers team ties, standalone singles/doubles and child bouts; multiple days, sessions, sites/tables; fixed/not-before/followed-by/unknown time; partial match schedules, assignments-only sheets, duty blocks, TBD slots, revisions and manual corrections. Publication can be by selected competition scope.

Not in this phase: implementation, production DDL, redesign of TTR rules/DEI/Wilson, changing official recorded at review time, automated roster creation based on guesses, public login changes, actual UMPIR.ES integration, or unrestricted support of arbitrary PDF. No claim that all formats already work. First release of new engine may be narrower than model; unsupported cases must fail closed or go to workbench.

## 2. Canonical logical model (CSDM 1.0)

All logical IDs are opaque stable identifiers; UUID for new entities recommended, legacy bigint IDs carried as explicit mappings. Existing competition IDs remain text. Transport serializes bigint reference IDs as strings (no JS precision loss). FK scoped by competition for dependent entities; reference persons may be globally shared. Dates ISO 8601 local competition/venue context; timestamps UTC instants where known. Required means for **committed entity**, not raw extraction. Missing facts stay null/unknown; no invented defaults.

| Entity | Required logical attributes | Optional attributes / cardinality |
|---|---|---|
| Competition | competition_id, name, start_date, end_date, default_timezone (IANA), regulation_version | organizer, external key; 1:N events, venues, sessions |
| Event | event_id, competition_id, code, name, event_kind (team/singles/doubles), category | governing format, sex/category incl. mixed or open; 1:N stages/contests |
| Stage | stage_id, event_id, label, kind (group/knockout/placement/other) | group_key, round_key, sequence; unknown stage allowed on draft |
| Venue | venue_id, competition_id, name | timezone override, hall/zone; 1:N resources |
| Resource | resource_id, venue_id, kind (table/call_area/reserve_area/other), label | sort_order; table_number only if genuinely numeric |
| Session | session_id, competition_id, label, local_date | venue scope, external number, start/end; no fabricated duration |
| PersonRef | person_id, kind (player/official), display_name | verified association and provider IDs; individual existing players/officials reused rather than automatic merge |
| CompetitionEntry | entry_id, event_id, entry_kind (team/player/pair), label | external key; team/player refs as applicable |
| EntryMember | entry_id, person_id | role/order; pair exactly two distinct players; team roster may be many |
| Contest | contest_id, competition_id, event_id, kind (team_tie/singles/doubles), status | stage_id, parent_contest_id, ordinal within parent, stable external match number |
| ContestSide | contest_id, side (A/B), resolution_state | entry_id OR unresolved participant selector (winner of X, qualifier, TBD); exactly two side slots, no self-match |
| SchedulePlacement | placement_id, contest_id, local_date, time_kind, status | venue/table/session, local_time, scheduled_instant, predecessor_contest_id, order_in_resource, expected_end if explicitly provided |
| DutyBlock | duty_block_id, competition_id, duty_kind, local_date | session, resource, start/end, sequence; no contest required |
| RoleDefinition | role_code, label, scope/policy | source aliases, exclusive/parallel roles, cardinality rules |
| Assignment | assignment_id, competition_id, official_id, role_code, target_type, target_id, status | effective interval, bout ordinal/range, assignment_group, source label; exactly one target contest or duty block |
| ScheduleRevision | revision_id, competition_id, revision_number, parent_revision_id, committed_at, actor_id | batch_id, reason, source policy version, content digest |
| EntityRevision | revision_id, entity_kind, entity_id, operation, before_state, after_state | field-level evidence reference, tombstone; append-only |
| ExternalIdentity | provider_namespace, entity_kind, entity_id, external_key | competition/event/issuer scope; uniqueness within declared namespace, historical aliases |
| ImportBatch / SourceDocument / Evidence / Resolution / ImportIssue | see §5–8 | separate import history from canonical state |

For venue-less/source-only material, allow draft records with unresolved placement/target. To commit an actual match assignment, contest and official must resolve; to commit a non-match duty, duty block and official must resolve. Event unknown from document can be supplied by operator, provenance recorded. A known contest may exist unscheduled. Contests, entries, assignments and placements may not link across competitions; parent/child same competition, parent team_tie only, child singles/doubles, ordinal unique under parent and no cycles. Event compatibility of child and sides must be verified (child belongs to parent teams/roster, not necessarily the same event kind). Team and player entries are scoped; no global team abbreviation as identity. Pair member order may matter for display only; pair identity stable notwithstanding order.

### 2.1 Relationships

```mermaid
erDiagram
 COMPETITION ||--o{ EVENT : contains
 COMPETITION ||--o{ VENUE : hosts
 VENUE ||--o{ RESOURCE : contains
 COMPETITION ||--o{ SESSION : defines
 EVENT ||--o{ STAGE : organizes
 EVENT ||--o{ ENTRY : registers
 ENTRY ||--o{ ENTRY_MEMBER : includes
 EVENT ||--o{ CONTEST : contains
 CONTEST o|--o{ CONTEST : parent_tie
 CONTEST ||--|{ CONTEST_SIDE : has
 ENTRY o|--o{ CONTEST_SIDE : resolves
 CONTEST ||--o{ PLACEMENT : history
 CONTEST o|--o{ ASSIGNMENT : target
 DUTY_BLOCK o|--o{ ASSIGNMENT : target
 OFFICIAL ||--o{ ASSIGNMENT : assigned
 COMPETITION ||--o{ REVISION : publishes
 REVISION ||--o{ ENTITY_REVISION : changes
 SOURCE_DOCUMENT ||--o{ EVIDENCE : supports
 IMPORT_BATCH ||--o{ SOURCE_DOCUMENT : receives
 IMPORT_BATCH o|--o| REVISION : commits
```

Logical diagram simplified: assignment XOR target and exactly two sides enforced separately. EntityRevision is an append-only history, not a second mutable live copy. At most one active placement per contest; predecessor ordering can denote later play on same table without a fixed hour. Versioning mechanism (event snapshots vs delta records plus projection) physical design decision: recommended current projection + immutable entity deltas, equivalent reconstructable snapshots.

### 2.2 Identity and lifecycle (MUST)

- Contest stable ID generated once; no match ID computed from date/time/table, participant name or position on PDF. Rescheduling, court moves and confirmed TBD participants update the same entity **only after identity is established**.
- External match number unique only in documented namespace (issuer/competition/event/stage as appropriate). Reuse in another tournament or discipline not a match. Legacy id map unique (competition, legacy_team_match_id).
- If authoritative ID absent: candidate identification via event, stage/round/group, known sides, bracket lineage, source number and continuity; exact slot only a hint. A changed slot with otherwise ambiguous pairing requires operator resolution. Opposite A/B orientation must not flip score semantics, challenger roles or historical snapshots.
- Contest statuses planned/confirmed/in_progress/completed/postponed/cancelled; transition policy prohibits automatic demotion of started/completed match or changing participants of a reviewed match. Unknown source status does not imply planned. Cancel retains ID/history; not deletion. Reschedule updates placement and records previous version. New fixture gets new ID only after approved CREATE; unmatched slot is not automatically new.
- TTR review linked to stable contest; for team tie review may also link to a known child bout or retain legacy ordinal without fabricating individual contest. Standalone event links directly to singles/doubles. Verify sides/player eligibility; preserve recorded U/AU and caller role, timestamp, scores, raw measures, provenance and creator. Review correction is independent authorized workflow, never part of schedule import.

### 2.3 Time and sequence model

| time_kind | Semantics / constraints |
|---|---|
| FIXED | local date + time required; exact planned start |
| NOT_BEFORE | lower bound local date + time, not actual start |
| FOLLOWED_BY | predecessor (or verified sequence in resource/session) required; optional displayed estimated time distinctly labeled |
| WINDOW | explicitly specified start/end bounds; no inferred exact slot |
| UNKNOWN | no time asserted, date/session as known |

NB/FB qualifiers mapped with original text retained. A date beyond midnight belongs to its explicitly determined local day; overnight duty can include end date. Validate DST ambiguous/nonexistent local time with offset or human resolution; do not invent UTC instant for FB/UNKNOWN. Time zone sourced from competition or confirmed venue, never user/browser locale. Actual start/end separate factual observations; import planned time cannot overwrite actual start. Schedule conflict detection uses definite time intervals only for hard overlap; lower bound and unknown times yield uncertainty warnings if assignment/sequence might overlap. Unique numeric time/table no longer universal key. Same table successive FB contests at same printed estimate permitted; known identical simultaneous fixed placements not permitted. A cycle in predecessor chain blocks commit.

### 2.4 Roles and rotation

Role catalog initial proposed codes: U (umpire), AU (assistant umpire), R (referee), DR (deputy referee), TTR (video review duty), CALL_AREA, RESERVE, OTHER (requires reviewed mapping). Codes are internal vocabulary, not assertions of official terminology for every organizer. U1/U2 may denote pair order rather than actual U/AU for each bout; adapter captures raw text + semantics. A roster-only official is not an assignment. Physical work block can have multiple nonexclusive duty roles only when source confirms policy; do not collapse CALL_AREA+TTR into just one. Role constraints configured by competition/event type, no blanket claim that every event needs two arbiters; TTR readiness independently requires all facts demanded by the active review workflow.

Assignments have statuses planned/confirmed/replaced/cancelled and optional occurrence time. Revision history records replacements; active uniqueness (target, role slot, ordinal/coverage) per configured cardinality, not globally two roles. Same person twice in exclusive simultaneous roles → blocking issue. Crew rotation rule explicit per event/competition, operator-confirmed; Chengdu RC12 odd/even may be preserved **only for its legacy profile**, and per-bout override takes precedence. No general alternating assumption. Distinguish scheduled assignment from actually observed duty; a later assignment update must not rewrite review official at occurrence.

## 3. Source formats and adapters

A source adapter is a deterministic, versioned transformation from raw source to canonical **candidate** records with evidence, not a DB writer. Registry descriptor: format_id, adapter_version, accepted MIME/signatures, layout fingerprint, supported schema versions, source roles, capabilities, constraints, default mapping/profile version, fixtures. Detect by bytes/structure, not filename alone; high-confidence structural recognition routes to adapter, tie/unknown → workbench. A label or confidence is not evidence of completeness.

| Input family | Typical structures | Proposed delivery |
|---|---|---|
| PDF text | table-column matrix, row-per-match, session grid, separate crew roster, portrait finals | first: legacy three variants, independently tested multipage; then general templates |
| Spreadsheet | XLSX/CSV row schedule, assignments by person/table, cross-tab, merged headers/multisheet | v1 controlled templates + explicit mapping; no formula execution |
| JSON / API | contest list, assignments list, incremental revisions / external IDs | v1 documented canonical/mapped JSON; API integrations later |
| Scanned PDF / image | OCR tables, mixed text/raster banner | assisted extraction later, approval required |
| Unknown format | arbitrary columns/role labels/combined sources | mapping UI, assisted extraction later; never write silently |

Data scopes: GENERAL_SCHEDULE (placements/sides), OFFICIAL_ASSIGNMENTS (crew/duties), COMBINED_SCHEDULE (both), DUTY_ROSTER, CORRECTION; independent documents may be merged only by validated matching. Scope includes competition, event(s), dates, venue/resource filters and entity types. Coverage mode PATCH by default; authoritative SNAPSHOT only after operator declares complete scope and source ownership. Omitted rows in patch mean unchanged; missing in snapshot → proposed cancellation/removal (explicit approval), never implicit deletion. Source adapters may provide confidence but never enforce source authority by layout or upload order.

Source mapping handles repeated headers, multi-page continuation, merged cells, differing time columns, arbitrary table labels, split sessions, multiple dates, alternate date/decimal/name conventions, different role labels, group/placement/bracket placeholders. Each observed data block accounted for: emitted candidate, explicit ignored non-data, duplicate header, or issue; track expected vs observed counts **per page/sheet/section** and whole batch. Unknown row not silently discarded. XLSX values as data; escape formulas on output and disallow macros/active content; PDF/OCR isolated, limit file size/page/row/time and decompression; no remote links executed. Initial limits proposed 15 MiB/document (RC12), 100 pages, 50,000 candidates per batch, limits adjustable with load testing; never partial apply on exceeded limits.

## 4. Canonical import contract (CSDM interchange v1.0)

Required envelope: schema_version, competition_id (resolved target), batch_id (server-generated), adapter {id,version}, source_documents (identified by digest, media type, source type, issuer, version/as-issued date if known), declared_scope, coverage_mode, base_revision, candidates, issues/coverage ledger. Source is immutable, candidate references local IDs unique within batch, resolved canonical IDs separately. Unknown schema major rejects; explicit converter for supported minor versions. Meta extensions namespaced; unknown required fields block, optional unknown retained, never silently mapped.

Candidate: candidate_id, entity_kind, proposed_action (UPSERT/ASSERT/CANCEL), identity clues, field assertions, field evidence, explicit source scope. Field tri-state:
- absent = NO_ASSERTION; leave existing unchanged;
- ASSERT(value) = known value, including explicit TBD as state rather than empty text;
- CLEAR(reason) = explicit withdrawal of assertion where nullable, reviewed, no destructive default.
Conflicting assertions can coexist in draft but not as two active canonical values. Original casing/text preserved separately. Numeric identifiers as strings, date normalized YYYY-MM-DD, local_time HH:MM[:SS], confidence optional 0..1 and never sufficient for matching.

Synthetic example (not imported, target IDs illustrative; hash abbreviated only here):

```json
{
  "schema_version": "1.0",
  "competition_id": "demo-2027",
  "batch_id": "batch-demo-001",
  "adapter": {"id": "xlsx.row_assignments", "version": "1.0.0"},
  "source_documents": [
    {"local_id": "doc1", "media_type": "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
     "sha256": "<64 lowercase hex digits>", "source_type": "OFFICIAL_ASSIGNMENTS"}
  ],
  "declared_scope": {"dates": ["2027-06-10"], "entity_kinds": ["assignment"]},
  "coverage_mode": "PATCH",
  "base_revision": 12,
  "candidates": [
    {"candidate_id": "a1", "entity_kind": "assignment", "proposed_action": "UPSERT",
     "identity": {"target_external_key": "MS-QF-01", "issuer": "demo-organizer", "event_code": "MS", "role_code": "U"},
     "fields": {"official": {"op": "ASSERT", "value": {"raw_name": "Example Official", "association": "AAA"}}},
     "evidence": {"official": [{"document": "doc1", "sheet": "Assignments", "range": "D8:E8"}],
       "identity": [{"document": "doc1", "sheet": "Assignments", "range": "A8:C8"}]}}
  ],
  "coverage": {"observed": 1, "emitted": 1, "ignored": 0, "unresolved": 0}
}
```

Actual runtime validates SHA-256 syntax and per-kind contract; example placeholders do not constitute production schema or actual mapping. Adapter output MUST NOT contain trusted actor IDs, database write SQL or approval tokens. Resolver adds candidate-to-entity decisions and normalized fields, workbench records approved plan digest. API contract to implement as versioned JSON Schema + semantic validators in next phase; this document defines logical envelope, not generated interfaces.

## 5. Identity resolution, provenance and precedence

Resolution order (same for manual and assisted): (1) verified provider external ID in namespace, (2) persisted approved mapping with appropriate scope, (3) unique exact normalized official name + association or unique entrant/external match number, with context checks, (4) structural candidates from stage/sides/session/time and similarity, (5) human decision. Exact name can still be homonym; conflicting strong evidence always blocks. Fuzzy transliteration, accents, reordered surnames, SIN/SGP association aliases (time/provider-scoped) and initials produce suggestions, not auto-create or merge. Retain diacritics and source association; verified alias table with provenance, valid scope and reversal. TTR person and UMPIR.ES person mapping separate namespace, no equality assumed. Ambiguous/unknown official, match, role, side, table → resolution queue; approved new reference uses reference.manage and separate explicit plan, not parser side effect.

Field precedence policy (proposed): official organizer revision for match schedule; referee/authorized umpire schedule revision for assignments; explicit admin override with reason and preservation flag; manual workbench mappings; lower-quality OCR/AI not authority. Compare effective issue version, not upload timestamp. Conflicts of equal/unknown authority require manual review. General schedule can assert teams/time but cannot erase crew; assignment-only file cannot replace sides. A manual override may be superseded only by explicit approval. Older document after newer → stale warning or conflict, no implicit rollback. Actual TTR observations override nothing in schedule and are never overwritten by schedule.

Provenance: source_document immutable bytes in private storage or controlled retained reference + SHA-256, original name/media, byte count, issuer/source type, date received/issued, declared coverage. Evidence has document ID, page + coordinates/text or sheet/cell range / JSON pointer / CSV row-column, raw value, normalized value, adapter/normalizer version. Manual evidence records operator, reason and previous value. Each committed asserted field links evidence (inherit evidence of unchanged fields); provenance survives source reimport. Avoid exporting personal account IDs or internal raw artifacts to public viewers.

## 6. Import lifecycle and transaction contract

Batch statuses: RECEIVED → EXTRACTING → NORMALIZED → RESOLVING → VALIDATING → PREVIEW_READY → APPROVED → COMMITTING → COMMITTED. WAITING_RESOLUTION can cycle to VALIDATING; REJECTED/FAILED/CANCELLED terminal except explicit new attempt. STALE requires regenerate plan/approval. Status changes audited. No partial canonical writes on extract/resolve/preview. Commit transaction atomically writes all approved current rows and revision/deltas/evidence links + committed receipt; failure leaves current schedule and revision unchanged, failure diagnostic persisted separately. Empty diff returns NO_CHANGE and receipt, no new schedule revision. Preview must show field-level before/after, candidate origin, row counts, unresolved issues, effects on reviewed matches, CREATE/UPDATE/REPLACE/CANCEL/NO_CHANGE groups. No apply with unresolved blockers. Warnings acknowledged explicitly if material. Preview persisted, recoverable after page reload.

Proposed service interface (logical RPC/HTTP names, not deployed):

| Operation | Input | Output |
|---|---|---|
| create_batch | competition, document(s), declared scope | batch_id, source digest, status |
| extract_and_normalize | batch_id, adapter/profile | candidates, coverage, issues |
| resolve | batch_id, candidate choices, reasons | persisted resolutions |
| validate_and_preview | batch_id, base_revision | immutable plan_id, plan_digest, counts/issues, expiry |
| approve | plan_id, digest, acknowledgement | actor-bound approval, expiry |
| commit | plan_id, digest, idempotency_key | revision or NO_CHANGE, receipt, conflict code |
| get_batch / list_history | scope + cursor | status, history, issues, evidence per permissions |
| propose_reversal | prior revision / selected changes | a NEW plan, validated like any other |

One authorized server commit path for importer AND manual editing. Server reconstructs/validates plan; cannot trust client patch, approval, role, base revision, or arbitrary row IDs. Current revision compare + transaction lock per competition (consistent lock order); after lock reread target entities, authorization, source plan, reference constraints and TTR links. Review insertion/update affecting match uses same lock domain and deterministic order (or equivalent proven serializable method including retries); prevents check-then-write race. Different competition writes independent. Locks held only during short commit, not extraction/UI. Deny direct canonical DML by browser roles after cutover; existing RC12 direct writes remain until coordinated compatible cutover on staging. Server validates relevant roster and identity even for manual editor. On network timeout query receipt by idempotency_key before retry; same key+same immutable request returns same receipt; same key different request → conflict. Same document digest + same scope/adapter/mapping/base → reuse draft or clear NO_CHANGE if already applied; new mapping or source revision produces new plan but not duplicate identities. Document digest alone insufficient across different competitions/versions.

Every commit produces revision_number incrementing per competition, parent, commit timestamp, actor, plan digest, operations and counts. Reversal appends compensating revision only after revalidation against later edits/reviews; not raw rollback to old snapshot, not deletion of history. Audit log includes failed/denied actions without leaking secrets. Retention/source storage/quota policy must be approved before enabling real ingestion.

## 7. Validation and conflict codes

| Code | Severity / example | Required behavior |
|---|---|---|
| V01_BAD_SCOPE | blocker: cross-competition or unknown event | reject before write |
| V02_UNKNOWN_FORMAT | blocker: unmatched registry | mapping/assisted route |
| V03_COVERAGE_MISMATCH | blocker: silent row loss, page count mismatch | reconcile ledger |
| V04_ID_AMBIGUOUS | blocker: repeated fixture or homonym | explicit identity choice |
| V05_REF_MISSING | blocker: unknown official/entry/resource/role required for commit | resolve/create authorized |
| V06_INVALID_TIME | blocker: invalid date/time/DST, predecessor cycle | correct or explicitly unknown if contract permits |
| V07_SLOT_CONFLICT | blocker: certain simultaneous exclusive table occupation | resolve; uncertain timing warning V13 |
| V08_DUTY_CONFLICT | blocker: same official in certain exclusive duties | resolve/reassign; uncertainty V13 |
| V09_SIDE_INVALID | blocker: identical sides, invalid roster/parent | correct |
| V10_REVIEW_PROTECTED | blocker: delete/re-ID/reassign sides of reviewed contest | separate governed correction; no import bypass |
| V11_STALE_PLAN | blocker: base revision/expected state changed | rebuild + approve |
| V12_AUTH_DENIED | blocker: role revoked/forged scope | reject server-side |
| V13_TIME_UNCERTAIN | warning: NB/FB or unknown intervals | acknowledge risk, no fabricated duration |
| V14_SOURCE_CONFLICT | blocker: contradictory equally authoritative assertions | resolve with evidence |
| V15_TBD | warning: legitimate planned unidentified sides | commit only if match identity known; no TTR readiness |
| V16_EXPLICIT_CANCELLATION | material warning/approval or blocker if reviewed/in-progress | retain history |
| V17_OLDER_SOURCE | warning/blocker if overwrite newer authority | retain newer unless explicit decision |
| V18_LIMIT_OR_UNSAFE | blocker: resource/format safety checks | abort ingestion |
| V19_ROLE_CARDINALITY | blocker: role rule or duplicate assignment violates profile | resolve |
| V20_INCOMPLETE_REVIEW_CONTEXT | separate readiness blocker | keep valid planned schedule; disable new review until context valid |

Readiness vs schedule validity: planned TBD, unnamed tables, omitted umpire may be legitimate schedule facts; do not infer identities or fake assignments. Blocking only when required by action/entity; TTR entry additionally needs confirmed participants, valid roster and actual required crew per rules. Roles, field rules and completeness profile are versioned, not hardcoded tournament values.

## 8. RBAC, UI, cache and security

RC12 matrix preserved: admin schedule.manage/import; match_official/observer schedule.read only; match_official can create/update own review; admin update any/delete; audit.read separately entitled. Proposed import evidence/history read admin-only initially (not equated with login audit entitlement); schedule summaries available to members under current permissions. Future per-competition grants need explicit approval and deny-by-default scoped membership RLS; no assumed tenant isolation from current global profile. Actor from authenticated server context, rechecked at preview/approval/commit, not user_metadata or caller-supplied role. Database privilege least access, RLS on exposed tables/views, invoker where viable; any necessary privileged helper narrowly scoped/unexposed, controlled execution and explicit authorization checks; no service key in browser. Storage private, evidence URL short-lived, access scoped. Prevent path traversal, spreadsheet formula injection, XSS (escaped raw text), prompt injection in docs and oversized file denial-of-service. AI outputs validated as untrusted candidate data, no privileged tool access; personal data minimization and processing/retention approval.

Workbench on separate page/module (maintain RC12 performance): select competition/scope → upload → parse status → coverage summary → field evidence and identity review → diff → explicit confirm → receipt/history. Filters blocking/warnings/actions, drilldown source locator, keyboard-readable table and export plan/issue report, no sensitive IDs in public export. Show old/new assignment, schedule source and time qualifiers distinctly; no automatic selection of fuzzy matches. Preserve plan across auth refresh but require reauthorization to continue. Realtime emits committed revision only; reload refs and reviews coherently, invalidate affected cache by competition and revision, never show partial batch or clobber unsaved review; stale context blocks submit or prompts refresh. Keep lazy resources/page-specific loads. RC12 legacy export headers/semantics maintained until explicitly versioned; new canonical export separate version.

## 9. Migration and backward compatibility (design, not executable)

| RC12 | Canonical transition |
|---|---|
| competitions | retain IDs and regulation_version/timezone |
| team_matches.id | explicit 1:1 canonical contest map for each existing match; do not regenerate legacy id |
| team_a/team_b | team entries/contest sides; existing roster mapped with source evidence |
| date/time/table/session/stage | placement, resources, sessions, stages; preserve timezone and qualifiers; unknown FB predecessor not fabricated — flag unresolved historical sequence |
| umpire_id/assistant_umpire_id | two legacy scheduled crew assertions; no false inference of actual duties for each bout |
| players, officials | reuse existing identifiers, verified crosswalk only |
| ttr_reviews.match_id + competition_id | retain existing FK during compatibility phase; add canonical reference via mapping and parity checks |
| individual_match_number | preserve ordinal; link child contest only where evidence sufficient |
| supplemental records/views | unchanged; no forced canonical link or inferred player/date from schedule |
| current views, exports and UI | compatibility projection or dual-read verification, exact field/meaning parity for existing competition |

M0 baseline backup + independent restore on isolated staging; freeze fixture manifest including stable IDs, row/content checksums, existing review identities/values, Combined view rows, angle distribution, RBAC/CI results. M1 additive model + private draft tables; backfill idempotent from legacy, preserve raw source values, mark inferred associations separately, no new TTR records. M2 compare legacy/current projections and views (all rows and relevant fields, not just counts); check historical review context using legacy snapshot; backfill gaps logged, no fabricated data. M3 stage transactional engine and manual editor; review validation extended to canonical contest including non-team; ensure synchronized lock path. Before cutover old write-path remains authority; do not leave dual writes unsynchronized. During controlled maintenance switch to single canonical writer, legacy compatibility projection (or transactional synchronized bridge where essential); ensure old clients fail safely/forced refresh. M4 adapter regression + multi-competition UI, individual events and canonical export; production deployment only after independent go/no-go decision. M5 remove legacy write paths after agreed deprecation window and observed rollback readiness; physical schema cleanup separate release.

Baseline acceptance: 63 one-to-one mapped matches / 60 native reviews / 23 reviewed matches / 198 physical supplemental rows / 130 combined / 97 angle as snapshot, not forever fixed after real new reviews. Exact immutable IDs and TTR numbers including agreed incomplete records and corrected angle; preserve per-source counts and no analytics drift induced by migration. Compare row-level review values and established classifications/DEI; check access controls, exports, journal/dashboard/stats, actual user workflows. New analytics across competitions must respect regulation versions, definitions and missingness; no silent denominator change. Rollback rehearsal: before cutover disable feature flags; after canonical writes, validate lossless projection/reverse migration or forward fix; never discard post-cutover reviews by blindly restoring backup. Production backups/security unchanged until separate owner approval.

## 10. Acceptance / regression contract

Must run against isolated staging with synthetic and historical fixtures; no mutations to production during tests. Matrix covers unit, contract, integration, concurrency, RBAC, browser, performance and migration.

| Test | Scenario | Pass criterion |
|---|---|---|
| C01 | Chengdu matrix legacy days 1/2/6 | exact independently annotated T1/T2 records, no regressions |
| C02 | Day 7 split times, 14:00 new slot, TBD | explicit create, preserved confirmed sides; no hardcoded event exception in engine |
| C03 | Day 8 portrait final, NB/FB | exact known rows; raster date evidence/confirmed user context |
| C04 | multipage repeated headers + multiple days | per-page accounting, correct aggregate, no duplicate |
| C05 | >2 play tables, multiple halls, nonnumeric label | all valid resources captured; no truncation |
| C06 | CSV/XLSX rows, matrix, merged header, assignments only | equivalent canonical facts; patch does not erase omitted fields |
| C07 | standalone singles and doubles; team child bouts | correct roster and event identity, review readiness |
| C08 | move same match date/time/table | stable ID and linked TTR; prior placement retained |
| C09 | two meetings with same teams; reused external number | correct namespace or blocked ambiguity |
| C10 | TBD → confirmed, explicit clear vs absent | valid state change; no silent erase |
| C11 | homonyms/transliteration/aliases, unknown refs | evidence-based resolution; no silent merge |
| C12 | duty only, reserves/CALL_AREA+TTR, rotation override | correct target and role multiplicity, no invented crew |
| C13 | overlap vs NB/FB uncertainty; DST; predecessor cycle | codes V06–V08/V13 as applicable |
| C14 | same digest reimport and same commit idempotency key | no duplicates or new revision for no-change |
| C15 | older document and snapshot omission | no unapproved rollback/cancel |
| C16 | malformed/OCR/unknown template or truncated source | no canonical writes; explain coverage issues |
| C17 | injected fault after first planned write | all-or-nothing — no committed change/revision |
| C18 | two admins approve same base concurrently | at most one conflicting commit; stale plan requires preview |
| C19 | review insert vs schedule mutation concurrently | no orphan/misidentified/invalid historical TTR |
| C20 | unauthorized RPC, forged competition, admin role revoked mid-flow | deny; no data leak or canonical mutation |
| C21 | reviewed match team change/delete; crew replacement | first blocked; approved replacement preserves recorded officials and history |
| C22 | rollback proposal subsequent review/change | compensated only when safe; otherwise blocked |
| C23 | reconnect/reload/Realtime during import and unsaved review | no partial projection; preserved draft; consistent refresh |
| C24 | backfill twice, row-level comparison and restore | stable crosswalk, zero lost records, exact analytics parity |
| C25 | full RC12 auth/RBAC/exports/navigation/performance regression | all existing acceptance suite gates pass; no new unauthorized actions |
| C26 | multi-competition/timezone scope and read isolation | correct context/cache, no cross-scope link/write; future tenant gate when enabled |
| C27 | missing/altered document evidence, digest mismatch, malicious cells | reject or escape safely; no code execution |
| C28 | manual editor vs import same invariant rules | identical server safeguards and revision logging |

Fixture corpus includes prior attached Chengdu daily PDFs Day 1/2/6/7/8 and general competition schedule; Day 3–5 and independent non-Chengdu real schedules acquisition/annotation outstanding. Synthetic formats supplement, not substitute for real diversity. These are test **requirements**, not test results. Performance proposed acceptance: preview for typical ≤1,000 candidates P95 ≤10 seconds excluding OCR/upload; commit P95 ≤3 seconds for 100 changed records on documented staging baseline; no >10% regression in comparable RC12 median page timings, with cold/warm separate and adequate repeated runs; adjust only by recorded approval once measured. Larger import capped/queued with no UI blocking and atomic scope; no untested chunk-by-chunk publish.

## 11. Traceability to initial audit

| GAP | Design requirement | Acceptance |
|---|---|---|
| 01 identity vs slot | §2.2 | C08–09 |
| 02 separate assignments | §2.4 | C12, C21 |
| 03 non-atomic import | §6 | C17–19 |
| 04 protect review-linked matches | §2.2, §6, §7 | C19, C21, C28 |
| 05 Chengdu-specific parser | §3–4 | C01–06, C16 |
| 06 hardcoded competition | §2, §8–9 | C26 |
| 07 individual competitions | §2, §9 | C07 |
| 08 no revisions | §2, §6 | C08, C15, C22 |
| 09 provenance | §5–6 | C03, C27 |
| 10 workbench | §6–8 | C10–11, C23 |
| 11 cumulative page count | §3 | C04 |
| 12 identity resolution | §5 | C09–11 |
| 13 format registry | §3 | C01–06, C16 |
| 14 assisted unknown format | §3, §8, §12 | C16, C27 |
| 15 fixture corpus | §10 | C01–28 |

## 12. Delivery roadmap and owner decisions

| Phase | Output | Gate |
|---|---|---|
| S0 | this CSDM & Import Spec v1.0 | owner approval; no schema changes |
| S1 | physical ERD, SQL migration/rollback design, permissions matrix, schema JSON contracts | design review, backup & fixture manifest |
| S2 | additive schema + idempotent backfill + compatibility tests | C24/RC12 parity |
| S3 | transactional engine + manual path unified | C14–22/C28 |
| S4 | registry, Chengdu adapter refactor, XLSX/CSV/JSON mapping, workbench | C01–06/C10–16/C23/C27 |
| S5 | multi-competition + individual event UI, scoped grants as approved | C07/C25–26 |
| S6 | broader templates, OCR/AI assisted extraction, external UMPIR.ES identity bridge | new real fixtures and separate privacy/security review |
| S7 | production readiness / independent migration and rollback rehearsal | full applicable tests PASS, explicit go/no-go |

Open decisions for owner (recommended defaults in **bold**, not yet approved):
1. Identity: **opaque new UUID + legacy bigint crosswalk** (keep legacy IDs); external provider identity namespaced.
2. Publication: **patch by default, snapshot explicit scope**, no implicit deletion.
3. Scope: **support schedule-only and assignment-only independently from outset**; non-match duties in model even if initial UI limited.
4. Review-linked match: **block participant change and deletion in importer**, allow verified reschedule/crew replacement with event context retained and material warning/approval.
5. Release strategy: **stage deterministic adapters first, then assisted OCR/AI**; no autonomous commit.
6. Security: **preserve RC12 role behavior**, do not assume user access across competitions; approve membership model before opening multi-competition production.
7. **Explicitly define competition role/rotation rules, source authority profiles and evidence retention** before production; exact retention period, quotas, official aliases and organizer role catalog remain to decide.
8. **Separate docs/design branch**, no changes to frozen RC12 or deployment workflow until approved.

Approval of this document is approval of architecture direction only; next deliverable Database Schema & Migration Plan must specify actual tables/indexes/checks/FKs/RLS, controlled API contracts, concurrency mechanism, migration/rollback scripts, fixture hashes and a staged test plan. No production deployment authorized.

## 13. Verification and limitations

Performed: read-only Git comparison and retrieval of RC12 source; release report verification; SELECT-only public schema, constraints, policies, trigger definitions and counts in TTR Log. No raw personal TTR records exported. Original audit used as context; no fresh comprehensive audit of RC12 browser/CI/concurrency, no real new schedule parsed, no UMPIR.ES schema examined, no PDF corpus reannotated. Numeric thresholds, ID type, role catalog, branch strategy and proposed API names are design recommendations; exact physical implementation and provider-specific behavior must be reviewed at S1. Source filename year mismatch (2027 report vs Chengdu 2026) is not resolved by file name; rely on verified competition metadata. No files, records, schema, code or deployed site changed as part of baseline inspection.
