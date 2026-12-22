# CSDM S7 — Shadow release plan v1.0

**Status:** proposed, 23 December 2026. The owner chose the launch mode on 22 December 2026: **shadow first**. The engine goes to production switched off; when switched on, the admin imports schedules into `csdm` only. `public` (the current app's tables) is never written, `write_mode` stays `legacy` for every competition, and nothing in the app reads `csdm`. The bridge into the app and the cutover (M3) are later, separate decisions.
**Nothing here has been run against production.** Every production step below needs the owner's explicit go-ahead at the time.

## 1. What is released

| Piece | Where | Production effect |
|---|---|---|
| Schema `csdm` (S2 foundation + backfill from `public`, S3 engine) | `db/csdm/s2/*.sql`, `db/csdm/s3/01`–`11` | New schema; reads `public` once during backfill, never writes it |
| Schema `csdm_api` (SECURITY DEFINER wrappers) | `09-api.sql`, `10-retention.sql`, `11-workbench.sql` | Must be added to the API's exposed schemas |
| Private bucket `csdm-sources` (PDF, 15 MB, no policies) | `09-api.sql` | New bucket |
| Edge function `csdm-upload` | `server/csdm-upload/` | New function, admin JWT required |
| Edge function `csdm-retention` | `server/csdm-retention/` | New function, service key required; daily schedule |
| Workbench page | `workbench.html`, `csdm/workbench.mjs`, `csdm/workbench-config.js` | New page in the site repo, admin only |
| Switch `csdm.engine_gate` | `03-receive.sql`, `db/csdm/release/gate.sql` | Off at install; every engine entry refuses `ENGINE_DISABLED` until switched on with a reason (audited) |

The sandbox guards (`csdm.s2_isolated`, `csdm.s3_isolated`) are unchanged; the migrations also accept the release marker `csdm.release=csdm-v1`, set only by the release runner for its own session.

## 2. Tools

`db/csdm/release/release.sh preflight|apply|verify|rollback` with `CSDM_DB_URL` (production) or `CSDM_CONTAINER` (rehearsal). `apply` and `rollback` refuse unless `CSDM_CONFIRM` repeats the target host.

- `preflight.sql`: read-only. Postgres 17, required `public` tables, `csdm` absent, `csdm_api` absent or empty, bucket absent, every competition time zone valid; reports counts and whether `pg_cron`/`pg_net` are available.
- `apply`: preflight, then the 13 files in order, then S2's own verification (exact reconstruction of legacy data, counts, RLS) and `verify-release.sql` (switch off, all `legacy`, bucket private without policies, no API role reaches `csdm`, `anon` executes nothing in `csdm_api`, service_role-only set exactly {record_upload, retention_plan, retention_notified, retention_deleted}, every function SECURITY DEFINER where callable and with a pinned `search_path`).
- `gate.sql -v on=true|false -v reason='…'`: the switch, with an audit event.
- `rollback`: refuses while switched on, if any `write_mode` moved, if `public` depends on `csdm`, or if imports exist and `CSDM_DISCARD_SHADOW=yes` is not given; all refusals happen before any file is deleted. Then empties and removes the bucket (Storage API), drops the `csdm_api` functions and `csdm`.

## 3. Evidence so far (sandbox, RC12 fixture)

- Full S2+S3 suite: 100 checks pass, including the new X (switched off ⇒ `ENGINE_DISABLED`).
- `rehearse.sh` (S7-1…S7-5): from RC12 alone, preflight → apply → verify → upload refused while off → switch on → the workbench end to end in a real browser (W1–W6) → switch off → rollback refused without `discard_shadow` and nothing deleted → rollback → RC12 manifest of `public` byte-identical → apply again → rollback again → identical.

Not yet shown: the backfill against **real** production data. It can stop on data the fixture lacks (for example a competition without a valid time zone). That is what step 4.1 is for.

## 4. Steps

Each step: who, and what proves it worked. Owner = Timur.

1. **Rehearsal on a copy of production** (owner provides a Supabase branch or a restored copy; nothing on production). Run `release.sh apply` against it, then `rehearse`-style checks by hand: switch on, one real PDF through the workbench on a past competition, switch off, `rollback`. Fix any backfill stop found here before going further. *Go/no-go 1.*
2. **Backup**: confirm a fresh point-in-time/daily backup of production exists, note its time.
3. **Expose `csdm_api`**: add it to the API exposed schemas (Dashboard → API settings) *before* step 4's `09-api.sql` is needed by the API; the schema is created empty first if needed (`CREATE SCHEMA csdm_api; REVOKE ALL ON SCHEMA csdm_api FROM PUBLIC`).
4. **Apply**: `CSDM_DB_URL=… CSDM_CONFIRM=<host> release.sh apply`. Must end `APPLY PASS`. *Go/no-go 2*: the S2 verification shows exact reconstruction for every competition.
5. **Edge functions**: deploy `csdm-upload` and `csdm-retention`; secrets `ALLOWED_ORIGINS` (the site origin), `SMTP_HOST`, `SMTP_PORT=465`, `SMTP_USER`, `SMTP_PASSWORD`, `MAIL_FROM`, `SITE_URL`.
6. **Retention schedule**: enable `pg_cron` and `pg_net`; store the service key in Vault; one daily job calling `csdm-retention`. A failed letter keeps the file (by design), so a broken mailbox cannot delete anything early.
7. **Workbench page** in the site repo (`timur-911/ttr-log`): add the three files, fill `workbench-config.js` with the project URL and publishable key (no service key), deploy. While switched off it shows the page and every action answers "schedule import is switched off".
8. **Switch on**: `gate.sql -v on=true -v reason='shadow trial'`. First import on a finished competition, then on the next real one. *Go/no-go 3*: preview matches the PDF, commit and undo work, the retention letter arrives the day before deletion.

## 5. Rollback matrix

| Situation | Action | Data loss |
|---|---|---|
| Something looks wrong, investigate | `gate.sql on=false` | none |
| Before any import | `release.sh rollback` | none |
| After imports (shadow) | switch off, `CSDM_DISCARD_SHADOW=yes release.sh rollback` | the shadow import history and stored PDFs; the app is unaffected |
| Edge function misbehaves | undeploy it; the switch can stay off | none |
| Workbench page | remove the page from the site | none |
| `public` damaged | not reachable by this release (nothing writes it, checked by `verify-release.sql` and the manifest); restore from step 2's backup | per backup |

After rollback, remove `csdm_api` from the exposed schemas, then drop the empty schema.

## 6. What the owner needs to do or give

- Attach `timur-911/ttr-log` to this work (step 7).
- A Supabase branch or a restored copy for step 1.
- SMTP credentials (entered as function secrets by the owner, not passed through chat).
- Explicit approval for each of steps 3–8 on production.
