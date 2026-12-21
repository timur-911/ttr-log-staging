# S3 — Transactional engine, first cut: §6.1, Receive and Resolve (isolated sandbox)

2026-12-20 | Spec: [S3 v1.0](../../../docs/architecture/s3/transactional-engine-spec-v1.0.md). Parent: [S2](../s2/README.md).
**No production deployment.** Runs only on a disposable restore that already passed S2, and every S3 entry point refuses to run without the `csdm.s3_isolated=on` session marker. No grants to `anon`, `authenticated` or `service_role`.

## Package / order
1. `01-duty-block-time.sql` — §6.1, owner decision of 20 December: `duty_block` gains `local_time` and `timezone`. A timed duty block carries clock, zone and instant together or none of them; the instant must equal `timezone(zone, date + clock)`; an unknown zone is refused as `V06_INVALID_TIME`. Additive, no new table, S2's 35-table count unchanged.
2. `02-batch-document-local-id.sql` — owner decision of 21 December: `batch_document` gains `local_id` (`NOT NULL`, unique per batch), so plan and evidence can turn an envelope locator such as `doc1` into the stored document without reading the audit trail. Refuses to run if `batch_document` already has rows, because their local ids cannot be reconstructed.
3. `03-receive.sql` — `csdm.receive_batch(envelope, documents)`. Checks the envelope against the S1 transport contract and its semantic checks, takes the actor from `auth.uid()` and requires `schedule.manage` (RC12 admin), matches every source digest against the server's upload record, then writes `source_document`, `import_batch`, `batch_document`, one `candidate` per candidate with the assertion unaltered, and `import_issue` with the §5 severities. Ends in `NORMALIZED`. A refusal returns `{status:'REJECTED', code, message}` and writes only its audit event.
4. `04-resolve.sql` — Resolve and Decide (§1, §2.1, §6.2, §6.3). Adds `csdm.duty_label_map` (§6.2 owner decision) and one open alias per printed key. Functions:
   - `resolve_batch(batch)` recomputes the queue from candidates, approved aliases, remembered classifications and per-batch decisions, and moves the batch to `WAITING_RESOLUTION` or `VALIDATING`. It never records a decision itself.
   - `approve_aliases(competition, [{raw_key, official_id, reason}])` — the bulk path of §6.3: one alias and one reason per reference, all or nothing. An official is reached **only** through an approved alias; a printed name that matches an official exactly is offered as a suggestion, never applied.
   - `alias_proposals(batch)` — the reviewed list: each unresolved reference with the names printed beside it, its suggestions and how many cells wait on it.
   - `decide_duty_column(batch, heading, duty_kind | NULL, reason)` — §6.2's two answers. A kind classifies every cell under that heading and remembers the meaning for this competition **and issuer**; NULL leaves the column out of this batch and remembers nothing.
   - `record_resolution(batch, candidate, choice, reason)` — `exclude`, or `classify` for a cell in an unclassified column.
   - `close_adapter_blocker(issue, excluded[], reason)` — an adapter blocker (double-booked table, roster conflict) closes only after a person has excluded the lines it is about. It is never acknowledged away.
5. `test-receive.sql`, `test-resolve.sql` + `run-isolated.sh` — the tests below, the RC12 public manifest before/after, and S2 `verify.sql` afterwards (run with 36 tables expected instead of 35, because of `duty_label_map`; nothing else in it changes).

```bash
bash db/csdm/s2/run-isolated.sh supabase_db_ttr-isolated-supabase   # S2 first, as before
bash db/csdm/s3/run-isolated.sh supabase_db_ttr-isolated-supabase
```

## Decisions made in the mechanism (reported, not policy)
- **Batch id is the server's.** The adapter's `batch_id` is kept in the audit event only.
- **Same reading, same draft.** An envelope whose digest (without the adapter's `batch_id`) matches an open batch returns that batch instead of queuing a duplicate. The same bytes reuse the stored `source_document`; a contradicting copy under the same digest is refused.
- **Issuer is an authority fact.** The server's upload record wins; an envelope that contradicts it is refused as `V14_SOURCE_CONFLICT`, because §6.2 keys classifications by issuer.
- **Unmapped adapter codes are blockers**, marked `severity_mapped:false`, so a new code in a reader forces a decision in §5 rather than passing quietly. The readers currently emit two codes §5 does not list: `ROLE_NOT_RECOGNISED`, `ROSTER_GAPS`.
- **Extraction ran in the adapter**, so the batch goes `RECEIVED → NORMALIZED`; both changes are audited.

## Resolve: what it decides and what it leaves to people
- **Queue by reference, not by cell.** One issue per printed reference, listing every cell that uses it. Approving one alias closes it everywhere in the competition (acceptance 2).
- **Printed name vs alias.** Where the document prints a name beside an aliased number and it is not that official, the result is `V14_SOURCE_CONFLICT`. Two different printed people under one number in a batch is `ROSTER_REF_CONFLICT`.
- **Date.** A candidate with no date of its own takes the declared date only if exactly one was declared; otherwise `V06_INVALID_TIME`, not a guess.
- **Roles** translate the adapter's codes (`RES` → `RESERVE`) and follow from the duty kind (`call_area` → `CALL_AREA`, `reserve_shift` → `RESERVE`, `video_review` → `TTR`). Anything else is `V05_REF_MISSING`.

## Open questions for the owner (before Plan)
1. **Racket control has no role.** `role_definition` has U, AU, CALL_AREA, RESERVE, TTR. Officials in a racket-control column therefore stay blocked (`role:none:racket_control`). Proposal: add `RACKET_CONTROL` (scope `duty`).
2. **U/AU are `contest`-scoped, but §2.2 records a table crew against a duty block.** Either the scope becomes `both`, or table crews need a different target. This decides what Plan writes.

## Test evidence (local isolated Supabase PG 17.6, CLI 2.79.0, sanitized RC12 fixture)
S2 F01–F06 PASS reproduced first. Then: §6.1 probes T61a–e; 16 refusals (V12 ×2, V01 ×4, V03, V14 ×2, V02, V04, contract ×5), each leaving csdm state byte-identical except its audit event; five synthetic envelopes from the fixture page models through the real readers received with every candidate unaltered and each document's local id recorded (acceptance item 1 on synthetic input); §5 severities; duplicate-draft reuse; no canonical row, plan or revision written; no role grants; isolation marker enforced; RC12 public manifest identical; S2 `verify.sql` PASS. Resolve (`test-resolve.sql`): admin-only (D); first import is a queue of 6 references for 2 cells (Q1); rerun keeps the same rows (Q2); one alias closes its reference in every batch (A2); reviewed-list approval empties the queue (A3); unclassified heading, its classification, its per-issuer memory and its exclusion (C1, C2); suggestion vs alias and printed-name conflict (N1, N2); double-booking closes only after exclusion (B1); multi-date scope (T1); nothing canonical written (N3). 48 PASS lines in all. A real corpus envelope (acceptance 1 proper) needs the PDFs, which stay on the owner machine.
