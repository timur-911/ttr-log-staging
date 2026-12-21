# S3 — Transactional engine, first cut: §6.1 and Receive (isolated sandbox)

2026-12-20 | Spec: [S3 v1.0](../../../docs/architecture/s3/transactional-engine-spec-v1.0.md). Parent: [S2](../s2/README.md).
**No production deployment.** Runs only on a disposable restore that already passed S2, and every S3 entry point refuses to run without the `csdm.s3_isolated=on` session marker. No grants to `anon`, `authenticated` or `service_role`.

## Package / order
1. `01-duty-block-time.sql` — §6.1, owner decision of 20 December: `duty_block` gains `local_time` and `timezone`. A timed duty block carries clock, zone and instant together or none of them; the instant must equal `timezone(zone, date + clock)`; an unknown zone is refused as `V06_INVALID_TIME`. Additive, no new table, S2's 35-table count unchanged.
2. `02-receive.sql` — `csdm.receive_batch(envelope, documents)`. Checks the envelope against the S1 transport contract and its semantic checks, takes the actor from `auth.uid()` and requires `schedule.manage` (RC12 admin), matches every source digest against the server's upload record, then writes `source_document`, `import_batch`, `batch_document`, one `candidate` per candidate with the assertion unaltered, and `import_issue` with the §5 severities. Ends in `NORMALIZED`. A refusal returns `{status:'REJECTED', code, message}` and writes only its audit event.
3. `test-receive.sql` + `run-isolated.sh` — the tests below, the RC12 public manifest before/after, and S2 `verify.sql` afterwards.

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

## Gap found (needs a decision before Plan)
`batch_document` has no `local_id`, so the mapping from the envelope's `doc1` to the stored document lives only in the `S3_BATCH_RECEIVED` audit event. Plan needs it to turn locators into `evidence` rows. Proposal: add `batch_document.local_id text NOT NULL`, unique per batch — additive, same nature as §6.1.

## Test evidence (local isolated Supabase PG 17.6, CLI 2.79.0, sanitized RC12 fixture)
S2 F01–F06 PASS reproduced first. Then: §6.1 probes T61a–e; 16 refusals (V12 ×2, V01 ×4, V03, V14 ×2, V02, V04, contract ×5), each leaving csdm state byte-identical except its audit event; five synthetic envelopes from the fixture page models through the real readers received with every candidate unaltered (acceptance item 1 on synthetic input); §5 severities; duplicate-draft reuse; no canonical row, plan or revision written; no role grants; isolation marker enforced; RC12 public manifest identical; S2 `verify.sql` PASS. A real corpus envelope (acceptance 1 proper) needs the PDFs, which stay on the owner machine.
