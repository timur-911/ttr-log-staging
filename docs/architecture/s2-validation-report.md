# S2 — Database Foundation: isolated CI validation report

Date: 2026-12-18 (Asia/Almaty)
Status: **SYNTHETIC CI ACCEPTED; REAL RC12 RESTORE GATE CLOSED (owner restore, 18 December 2026). S2 accepted. Not a production release.**

Implementation branch: `design/csdm-v1`. Accepted tested code: [b557f3bdeedae65642b163011795aed6f7f99fd7](https://github.com/timur-911/ttr-log-staging/commit/b557f3bdeedae65642b163011795aed6f7f99fd7). [S2 package](../../db/csdm/s2/README.md). Parent [S1](s1/database-schema-migration-plan-v1.0.md).

## Actual CI history
| Run | Outcome | Finding / disposition |
|---|---|---|
| [#1](https://github.com/timur-911/ttr-log-staging/actions/runs/50231147792) | FAIL | DDL compiled; PL/pgSQL ambiguous m.id when capturing review contexts. Transaction stopped; corrected legacy-match alias. |
| [#2](https://github.com/timur-911/ttr-log-staging/actions/runs/50231463043) | FAIL | Both synthetic competitions backfilled within transaction; final orphan-check alias c.id ambiguous. Transaction stopped. Renamed all loop records and table alias, no silent fallback. |
| [#3](https://github.com/timur-911/ttr-log-staging/actions/runs/50231753832) | PASS | All job steps successful incl. isolated stack cleanup, generated migration artifact and RBAC. |

Run #3 job 154923188604. Pinned CLI 2.79.0, isolated Supabase PostgreSQL 17, existing sanitized schema baseline and reviewed RC12 SQL rehearsal. No production rows or credentials in CI. Owner's original data is not part of this run. Git log and job logs inspected, not merely inferred PASS from status.

| Gate | Result / log marker |
|---|---|
| Restore/schema/fixture | PASS — SYNTHETIC DATASET PASS 4/4; FULL SCHEMA REHEARSAL PASS |
| F01 | PASS — public content and views exact after forward |
| F02 | PASS — both competitions NO_CHANGE; identical complete private rows, UUID/revisions/evidence/receipt |
| F03 | PASS — source drift refused, no partial canonical state |
| F04 | PASS — private drift refused, no silent overwrite |
| F05 | PASS — real SQL role denials and scoped FK |
| F06 | PASS — disposable rollback and repeated forward; public parity (new UUIDs only after deliberate shadow drop) |
| Existing authorization regression | PASS — REAL API RBAC PASS 117 cases |
| Artifact / cleanup | PASS — ID 17197597258, csdm-s2-isolated-migrations; disposable stack stopped |

The test uses 2 synthetic competitions, 4 matches, 8 native reviews, 10 Combined observations, 6 angle observations; NB/FB/NULL qualifier examples. Existing ten-dataset manifest compared exact hashes on forward, rerun, rollback and reforward as specified in scripts. 35 tables with RLS and no browser grant; no reverse FKs to legacy public tables during shadow phase. Generated CLI files (isolated only):
- 20261218052422_csdm_foundation.sql SHA-256 8b6125345b17c7139c3bb853a386a90c483b1e6a44aa3bb0b0ba9bbd23bf4c5b
- 20261218052423_csdm_shadow_backfill.sql SHA-256 df39d956ee49a24d3b02226f2e41a650da0e656d094ac4ca0b352b3fd0a44a0f

[Artifact](https://github.com/timur-911/ttr-log-staging/actions/runs/50231753832/artifacts/17197597258), expires according to repository retention. Tested SQL executed through psql, not linked Supabase CLI migration history. GitHub main, staging main and production DB untouched.

## Remaining S2 acceptance gate
Real RC12 final backup on owner machine not available in current executor. Owner should verify selected encrypted final backup checksum and restore into fresh local isolated Docker database (not original live or hosted project). Share only exact container name and redacted terminal result, no credentials or dump. Run owner-mode [runner](../../db/csdm/s2/run-isolated.sh) in checked-out design branch after confirming database and container identity; do not enable S2_SYNTHETIC_CI, do not reuse a changed shadow. Confirm actual baseline 63 match mappings, 60 review contexts, 130 Combined, 97 angles if using final captured dataset, or manifest of the actual restored snapshot; exact hashes on forward and rerun; owner backup/restore evidence and local DB advisors/catalog check. On failure stop, do not force drop or overwrite. S1 S2-F1–F4 require owner restore evidence; S2 remains open. S3 future transactional canonical writer, cross-row mutation guards, compatibility view switches and full concurrency protection explicitly not delivered or enabled.

Design adjustments: no reverse FK from private shadow to public until guarded cutover; separate raw legacy time for UNKNOWN qualifier; historical review projection basis legacy_baseline, no claim original event-time metadata. Per-field canonical proof is derived from legacy source hash/locator and frozen backup, not a fabricated PDF. No runtime general write access to csdm.

## Owner real restore acceptance — 18 December 2026

Status: **S2 CLOSED.** The remaining acceptance gate recorded above — real RC12 restore on the owner machine — was executed and passed. No production action was taken: Production Supabase, `timur-911/ttr-log`, staging `main` and frozen RC12 `91b403c` are unchanged, and the run required no production URL, password or token.

Executed by the owner on a local macOS machine; the assistant prepared the procedure and verified the archive checksums directly, but did not execute the restore or the runner. Terminal results below are operator-reported, consistent with the independently verified inputs.

### Input

Frozen final backup taken under the pre-cutover freeze: `TTR-RC12-Final-20261218-003509-81880.dmg`. The assistant verified SHA-256 of all five retained archive images against their recorded checksums — five of five matched, and the local and off-device copies of each image were byte-identical. The attached image carried 11 files; `shasum -a 256 -c SHA256SUMS` returned `OK` for all of them, both on the read-only mount and on the working copy.

### Target

Fresh disposable local Supabase stack, container `supabase_db_restore-sandbox`. The three Docker volumes retained from the December RBAC-11 rehearsal were deleted before start, so no earlier migrated state could be reused. Pre-restore state confirmed:

| Check | Result |
|---|---|
| `server_version_num / 10000` | 17 |
| `to_regnamespace('csdm') is null` | t |
| `count(*) from auth.users` | 0 |
| `to_regclass('public.profiles') is null` | t |

### Restore

Single transaction with `ON_ERROR_STOP`, in the order established by the RBAC-11G runbook: `roles.sql`, default-privilege preparation, `schema.sql`, `SET session_replication_role = replica`, `data.sql`. The reviewed preflight was confirmed by blob hash `d924203d7d875f49eca5e8b843f7e91e3cc9955e` before use, and its output on the restored copy compared byte-identical to the `preflight.txt` carried inside the backup. This reproduces the December restore-v2 equivalence, including the ACL correction that the earlier first attempt failed.

### Run and results

`bash db/csdm/s2/run-isolated.sh supabase_db_restore-sandbox`, with `S2_SYNTHETIC_CI` unset, so the destructive F03–F06 block was intentionally not executed on the real restored dataset.

```
PASS F01 public content and views exact after forward
PASS F02 rerun identical complete private rows (UUIDs, revisions, evidence, receipts)
S2 ISOLATED FOUNDATION PASS
NOTICE:  PASS S2: catalog, RLS/grants, counts, exact legacy reconstruction, time semantics, review context, evidence, shadow-only
```

Baseline counts on the restored copy:

| Dataset | Count | Expected |
|---|---:|---:|
| `csdm.legacy_match_map` | 63 | 63 |
| `csdm.review_context` | 60 | 60 |
| `public.ttr_analytics_observations` | 130 | 130 |
| `public.ttr_analytics_angle_observations` | 97 | 97 |
| `public.ttr_reviews` | 60 | 60 |

S1 gates S2-F1–F4, which required actual restore evidence, are satisfied: the backup was verified and restored independently, the public manifest was unchanged by the forward run, the private rerun was exact, and `verify.sql` passed on real data rather than on the sanitized fixture.

### Boundaries

F03–F06 remain evidenced only by synthetic CI run #3; drift rejection, role denial, scoped FK and rollback parity were not re-exercised against the real restored dataset, by design. The restored copy is disposable and is to be destroyed with its volumes after this record; it is not a second production environment. S3 — the transactional canonical writer, cross-row mutation guards, compatibility view switches and concurrency protection — is unchanged and remains undelivered. Nothing here authorizes a production migration, a publish, or any change to RC12.

